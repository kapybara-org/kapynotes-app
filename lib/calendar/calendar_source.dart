import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../core/keyring.dart';
import '../core/permissions.dart';
import '../core/system_questions.dart';
import '../data/local_store.dart';
import '../sync/key_store.dart';
import 'calendar_copies.dart';
import 'calendar_http.dart';
import 'calendar_model.dart';
import 'calendar_oauth.dart';
import 'calendar_prefs.dart';
import 'calendar_tokens.dart';
import 'calendar_writer.dart';
import 'change_events_in_build.dart';
import 'device_calendar.dart';
import 'google_calendar.dart';
import 'outlook_calendar.dart';

/// The person's calendars on this device, read while something shows them.
///
/// Nothing happens at launch. The first [open] reads the connected accounts
/// from the keychain, then the calendars, and, when the opener shows events,
/// the events of the shown calendars. While anything is open they're read
/// again every [refreshEvery], and whenever the device's own calendars say
/// something changed. When the last opener closes, the timer and those
/// change notices stop. Events are held in memory only.
class CalendarSource extends ChangeNotifier {
  CalendarSource({
    required this.prefs,
    required CalendarTokenStore tokens,
    this.device,
    CalendarSignIn? signIn,
    List<CalendarProvider>? providers,
    RemoteCalendarReader Function(CalendarAccount account)? readerFor,
    CalendarWriter? Function(CalendarAccount account)? writerFor,
    http.Client? client,
    Permissions permissions = const Permissions(),
    DateTime Function()? now,
    this.refreshEvery = const Duration(minutes: 5),
    CalendarPause? pause,
    Future<void> Function()? probeKeyring,
  }) : _tokens = tokens,
       _client = client,
       _signInGiven = signIn,
       _providersGiven = providers,
       _readerFor = readerFor,
       _writerFor = writerFor,
       _moves = CalendarMoves(now: now),
       _permissions = permissions,
       _now = now ?? DateTime.now,
       _pause = pause,
       _probeKeyring = probeKeyring ?? KeyringStatus.probe {
    prefs.addListener(notifyListeners);
  }

  /// What the app uses: the device's keychain, the device's own calendars
  /// where it has them, and the providers this build has client ids for.
  factory CalendarSource.forThisDevice(LocalStore store) => CalendarSource(
    prefs: CalendarPrefs(store),
    tokens: CalendarTokenStore(defaultSecureStore()),
    device: DeviceCalendar.forThisDevice(),
  );

  final CalendarPrefs prefs;

  /// The device's own calendars; null on Windows and Linux.
  final DeviceCalendar? device;
  final Duration refreshEvery;

  final CalendarTokenStore _tokens;
  final CalendarSignIn? _signInGiven;
  final List<CalendarProvider>? _providersGiven;
  final RemoteCalendarReader Function(CalendarAccount account)? _readerFor;
  final CalendarWriter? Function(CalendarAccount account)? _writerFor;
  final CalendarMoves _moves;
  final Permissions _permissions;
  final DateTime Function() _now;
  final CalendarPause? _pause;
  final Future<void> Function() _probeKeyring;
  http.Client? _client;

  late final CalendarSignIn _signIn =
      _signInGiven ?? CalendarSignIn(client: _http);
  http.Client get _http => _client ??= http.Client();

  /// The providers a person can connect here, in the order Settings offers
  /// them. Empty in a build with no client ids.
  late final List<CalendarProvider> providers =
      _providersGiven ?? CalendarProvider.available;

  final Map<String, RemoteCalendarReader> _readers = {};
  final Map<String, List<CalendarInfo>> _calendars = {};
  final Map<String, List<CalendarEvent>> _events = {};
  final Map<String, CalendarReadProblem> _problems = {};
  final List<(DateTime, DateTime)> _ranges = [];

  List<CalendarAccount> _accounts = const [];
  bool _loaded = false;
  bool _eventsRead = false;
  Future<void>? _loading;
  PermissionState? _deviceAccess;
  CalendarKind? _connecting;
  CalendarAuthProblem? _connectProblem;
  String? _allowing;

  int _opens = 0;
  int _eventOpens = 0;
  Timer? _timer;
  Timer? _deviceSettle;
  Future<void>? _refreshing;
  bool _again = false;
  bool _disposed = false;

  String get _deviceKey => '${device?.kind.name}:$deviceAccountId';

  /// Whether the accounts have been read from the keychain yet.
  bool get loaded => _loaded;

  /// Whether events have been read from every account since the accounts
  /// were: until then [eventsBetween] may be empty for want of reading, not
  /// because nothing is on.
  bool get eventsRead => _eventsRead;
  bool get isOpen => _opens > 0;
  List<CalendarAccount> get accounts => _accounts;

  /// The connected accounts, read from the keychain first if nothing has
  /// read them yet: for Add to calendar, which may come before any calendar
  /// opens.
  Future<List<CalendarAccount>> connectedAccounts() async {
    await _load();
    return _accounts;
  }

  /// Whether any calendar is connected: an account, or the device's own
  /// calendars turned on and allowed. For which calls in a browser count.
  Future<bool> anyConnected() async {
    await _load();
    if (_accounts.isNotEmpty) return true;
    final device = this.device;
    return device != null &&
        prefs.deviceCalendarsOn &&
        await device.status() == PermissionState.allowed;
  }

  /// Where access to the device's own calendars stands, once asked; null
  /// where there are none.
  PermissionState? get deviceAccess => _deviceAccess;

  /// The device's own calendars, when they're on and allowed.
  List<CalendarInfo> get deviceCalendars => _calendars[_deviceKey] ?? const [];

  List<CalendarInfo> calendarsOf(CalendarAccount account) =>
      _calendars[account.key] ?? const [];

  /// Why [account] couldn't be read last time, or null.
  CalendarReadProblem? problemOf(CalendarAccount account) =>
      account.needsReconnecting
      ? CalendarReadProblem.needsReconnecting
      : _problems[account.key];

  /// The provider whose sign-in is waiting on the browser.
  CalendarKind? get connecting => _connecting;

  /// Why the last connect didn't finish, until the next one starts.
  CalendarAuthProblem? get connectProblem => _connectProblem;

  /// Whether connections are lost on quit: Linux without a keyring.
  bool get keyringMissing => !KeyringStatus.instance.available;

  /// Starts showing calendars. [events] is false for Settings, which lists
  /// calendars but no events.
  void open({bool events = true}) {
    _opens++;
    if (events) _eventOpens++;
    if (_opens == 1) {
      _timer = Timer.periodic(refreshEvery, (_) => unawaited(refresh()));
      unawaited(device?.watch(_deviceChanged));
    }
    unawaited(refresh());
  }

  void close({bool events = true}) {
    if (_opens == 0) return;
    _opens--;
    if (events && _eventOpens > 0) _eventOpens--;
    if (_opens > 0) return;
    _timer?.cancel();
    _timer = null;
    _deviceSettle?.cancel();
    _deviceSettle = null;
    unawaited(device?.unwatch());
  }

  /// Calendar changed something: read again once it has settled.
  void _deviceChanged() {
    if (_opens == 0) return;
    _deviceSettle?.cancel();
    _deviceSettle = Timer(
      const Duration(milliseconds: 500),
      () => unawaited(refresh()),
    );
  }

  /// The span events are read for: a week back to six weeks ahead, widened
  /// to cover every range being watched.
  CalendarWindow get window {
    final now = _now();
    final today = DateTime(now.year, now.month, now.day);
    var window = CalendarWindow(
      DateTime(today.year, today.month, today.day - 7),
      DateTime(today.year, today.month, today.day + 42),
    );
    for (final (from, to) in _ranges) {
      window = window.union(CalendarWindow(from, to));
    }
    return window;
  }

  /// The events between [from] and [to] that the person shows, soonest
  /// first: on shown calendars, not cancelled, and leaving out all-day
  /// events and declined meetings when Show says so. An event in more than
  /// one of them is there once ([oneOfEach]). One whose change waits shows
  /// where it's being changed to ([startChanging]).
  List<CalendarEvent> eventsBetween(DateTime from, DateTime to) {
    final shown = <String>{
      for (final calendars in _calendars.entries)
        if (calendars.key != _deviceKey || prefs.deviceCalendarsOn)
          for (final calendar in calendars.value)
            if (prefs.isShown(calendar)) calendar.key,
    };
    bool near(CalendarEvent event) => switch (_waiting[event.key]?.to) {
      final change? => _changed(event, change, null).overlaps(from, to),
      null => event.overlaps(from, to),
    };
    final events = [
      for (final event in oneOfEach(
        sameOutlook: _sameOutlook(deviceCalendars),
        moves: _moves,
        [
          for (final MapEntry(:key, :value) in _events.entries)
            if (shown.contains(key))
              for (final event in value)
                if (!event.cancelled &&
                    !_held.contains(event.key) &&
                    (prefs.allDayEvents || !event.allDay) &&
                    (prefs.declinedMeetings ||
                        event.response != CalendarResponse.declined) &&
                    near(event))
                  event,
        ],
      ))
        if (_waitingOf(event)?.to case final change?)
          _marked(
            _changed(event, change, null).withCopies(event.copies),
            CalendarLook.waiting,
          )
        else
          event,
    ];
    DateTime startOf(CalendarEvent event) => event.allDay
        ? DateTime(event.start.year, event.start.month, event.start.day)
        : event.start;
    events.sort((a, b) => startOf(a).compareTo(startOf(b)));
    return events;
  }

  /// [eventsBetween] for [from] to [to], kept current. Watching a range also
  /// makes sure it's read. Dispose the view when done with it.
  CalendarRangeView watchRange(DateTime from, DateTime to) {
    final range = (from, to);
    _ranges.add(range);
    return CalendarRangeView._(this, range);
  }

  void _unwatch((DateTime, DateTime) range) => _ranges.remove(range);

  /// The timed meetings starting from [from] up to [to] on the calendars the
  /// person shows, read fresh for the meeting reminder, soonest first: none
  /// cancelled or declined, and one that's in more than one calendar once
  /// ([oneOfEach]). Nothing it reads is kept, and nothing the views show
  /// changes. A calendar that can't be read is left out.
  ///
  /// With [running], one that started before [from] and hasn't ended by
  /// then counts too. With [only], just the shown calendars it accepts are
  /// read.
  Future<List<CalendarEvent>> readMeetings(
    DateTime from,
    DateTime to, {
    bool running = false,
    bool Function(CalendarInfo calendar)? only,
  }) async {
    bool reads(CalendarInfo calendar) =>
        prefs.isShown(calendar) && (only?.call(calendar) ?? true);
    await _load();
    final window = CalendarWindow(from, to);
    final read = <CalendarEvent>[];
    final device = this.device;
    var onDevice = const <CalendarInfo>[];
    if (device != null &&
        prefs.deviceCalendarsOn &&
        await device.status() == PermissionState.allowed) {
      try {
        onDevice = await device.calendars();
        final shown = [
          for (final calendar in onDevice)
            if (reads(calendar)) calendar.id,
        ];
        if (shown.isNotEmpty) read.addAll(await device.events(shown, window));
      } catch (error) {
        debugPrint('KapyNotes: calendar not read: ${error.runtimeType}');
      }
    }
    for (final account in _accounts) {
      if (account.needsReconnecting) continue;
      final reader = _reader(account);
      try {
        final calendars = _calendars[account.key] ?? await reader.calendars();
        for (final calendar in calendars) {
          if (!reads(calendar)) continue;
          read.addAll(await reader.events(calendar, window));
        }
      } catch (error) {
        debugPrint('KapyNotes: calendar not read: ${error.runtimeType}');
      }
    }
    final meetings =
        oneOfEach(sameOutlook: _sameOutlook(onDevice), moves: _moves, [
          for (final event in read)
            if (!event.cancelled &&
                !event.allDay &&
                event.response != CalendarResponse.declined &&
                (running
                    ? event.end.isAfter(window.start)
                    : !event.start.isBefore(window.start)) &&
                event.start.isBefore(window.end))
              event,
        ])..sort((a, b) => a.start.compareTo(b.start));
    return meetings;
  }

  /// Whether an event in one of [onDevice] and one from a connected Outlook
  /// account come from the same account, for [oneOfEach]: the device's
  /// calendar is an Exchange or Outlook account's, and where the device
  /// names that account's address, it's the connected account's.
  bool Function(CalendarEvent, CalendarEvent) _sameOutlook(
    List<CalendarInfo> onDevice,
  ) {
    final exchange = {
      for (final calendar in onDevice)
        if (calendar.exchange) calendar.id: calendar,
    };
    return (event, outlook) {
      final calendar = exchange[event.calendarId];
      if (calendar == null) return false;
      final account = _accounts
          .where(
            (a) => a.kind == CalendarKind.outlook && a.id == outlook.accountId,
          )
          .firstOrNull;
      if (account == null) return false;
      final named = calendar.group?.trim().toLowerCase() ?? '';
      return !named.contains('@') ||
          named == account.label.trim().toLowerCase();
    };
  }

  /// Reads everything again now. A call while a read is running asks for
  /// one more read after it.
  Future<void> refresh() {
    final running = _refreshing;
    if (running != null) {
      _again = true;
      return running;
    }
    final next = _refreshing = _refreshAll().whenComplete(() {
      _refreshing = null;
      if (_again && !_disposed && _opens > 0) {
        _again = false;
        unawaited(refresh());
      }
      _again = false;
    });
    return next;
  }

  Future<void> _load() => _loading ??= () async {
    await _probeKeyring();
    final stored = await _tokens.read();
    _accounts = [for (final entry in stored) entry.account];
    _loaded = true;
  }();

  Future<void> _refreshAll() async {
    try {
      await _load();
      if (_disposed) return;
      notifyListeners();
      final window = this.window;
      final withEvents = _eventOpens > 0 || _ranges.isNotEmpty;
      await Future.wait([
        _refreshDevice(window, withEvents: withEvents),
        for (final account in _accounts)
          if (!account.needsReconnecting)
            _refreshAccount(account, window, withEvents: withEvents),
      ]);
      // Read only once every account gave its events: one that failed or
      // waits to be reconnected has an unknown day, never an empty one. A
      // failure after a good read keeps the events read then.
      if (withEvents &&
          _problems.isEmpty &&
          !_accounts.any((account) => account.needsReconnecting)) {
        _eventsRead = true;
        _moves.settle([for (final events in _events.values) ...events]);
      }
    } catch (error) {
      debugPrint('KapyNotes: calendars not read: ${error.runtimeType}');
    }
    if (!_disposed) notifyListeners();
  }

  Future<void> _refreshDevice(
    CalendarWindow window, {
    required bool withEvents,
  }) async {
    final device = this.device;
    if (device == null) return;
    final access = _deviceAccess = await device.status();
    if (!prefs.deviceCalendarsOn || access != PermissionState.allowed) {
      _forget(_deviceKey);
      return;
    }
    final calendars = await device.calendars();
    _calendars[_deviceKey] = calendars;
    if (!withEvents) return;
    final shown = [
      for (final calendar in calendars)
        if (prefs.isShown(calendar)) calendar,
    ];
    final events = await device.events([for (final c in shown) c.id], window);
    _events.removeWhere((key, _) => key.startsWith('$_deviceKey:'));
    for (final calendar in shown) {
      _events[calendar.key] = [
        for (final event in events)
          if (event.calendarId == calendar.id) event,
      ];
    }
  }

  RemoteCalendarReader _reader(CalendarAccount account) =>
      _readers[account.key] ??=
          _readerFor?.call(account) ?? _defaultReader(account);

  CalendarHttp _httpOf(CalendarAccount account) => CalendarHttp(
    provider: CalendarProvider.forKind(account.kind),
    accountKey: account.key,
    tokens: _tokens,
    signIn: _signIn,
    client: _http,
    pause: _pause ?? (delay) => Future<void>.delayed(delay),
    now: _now,
  );

  RemoteCalendarReader _defaultReader(CalendarAccount account) {
    final client = _httpOf(account);
    return account.kind == CalendarKind.google
        ? GoogleCalendarReader(client, accountId: account.id)
        : OutlookCalendarReader(client, accountId: account.id);
  }

  Future<void> _refreshAccount(
    CalendarAccount account,
    CalendarWindow window, {
    required bool withEvents,
  }) async {
    final reader = _reader(account);
    try {
      final calendars = await reader.calendars();
      if (!_has(account)) return;
      _calendars[account.key] = calendars;
      _problems.remove(account.key);
      if (!withEvents) return;
      final ids = {for (final calendar in calendars) calendar.key};
      _events.removeWhere(
        (key, _) => key.startsWith('${account.key}:') && !ids.contains(key),
      );
      for (final calendar in calendars) {
        if (!prefs.isShown(calendar)) continue;
        final events = await reader.events(calendar, window);
        if (!_has(account)) return;
        _events[calendar.key] = events;
      }
    } on CalendarReadException catch (e) {
      if (!_has(account)) return;
      _problems[account.key] = e.problem;
      if (e.problem == CalendarReadProblem.needsReconnecting) {
        _replace(account.copyWith(needsReconnecting: true));
        _readers.remove(account.key);
      }
    }
  }

  bool _has(CalendarAccount account) =>
      _accounts.any((a) => a.key == account.key);

  void _replace(CalendarAccount account) {
    _accounts = [for (final a in _accounts) a.key == account.key ? account : a];
  }

  void _forget(String accountKey) {
    _calendars.remove(accountKey);
    _events.removeWhere((key, _) => key.startsWith('$accountKey:'));
  }

  /// Connects a Google or Outlook account through the browser. Connecting
  /// one already here signs it in again.
  Future<void> connect(CalendarKind kind) async {
    if (_connecting != null) return;
    final provider = providers.where((p) => p.kind == kind).firstOrNull;
    if (provider == null) return;
    _connecting = kind;
    _connectProblem = null;
    notifyListeners();
    try {
      final result = await _signIn.signIn(provider);
      await _load();
      final tokens = result.tokens;
      final account = result.account;
      await _tokens.put(
        StoredCalendarAccount(
          account: account,
          refreshToken: tokens.refreshToken!,
          accessToken: tokens.accessToken,
          expiresAt: tokens.expiresAt,
        ),
      );
      _readers.remove(account.key);
      _writers.remove(account.key);
      _problems.remove(account.key);
      _accounts = _has(account)
          ? [for (final a in _accounts) a.key == account.key ? account : a]
          : [..._accounts, account];
    } on CalendarAuthException catch (e) {
      if (e.problem != CalendarAuthProblem.cancelled) {
        _connectProblem = e.problem;
      }
    } catch (error) {
      debugPrint('KapyNotes: calendar connect failed: ${error.runtimeType}');
      _connectProblem = CalendarAuthProblem.failed;
    } finally {
      _connecting = null;
      if (!_disposed) notifyListeners();
    }
    if (!_disposed && _connectProblem == null) await refresh();
  }

  /// Stops a connect, or a sign-in to change events, waiting on the browser.
  Future<void> cancelConnect() => _signIn.cancel();

  /// The account [event]'s calendar belongs to: a connected one, or the
  /// device's own.
  CalendarAccount? accountOf(CalendarEvent event) {
    if (event.accountId == deviceAccountId) {
      return device?.kind == event.kind
          ? CalendarAccount(
              kind: event.kind,
              id: deviceAccountId,
              label: event.kind.label,
            )
          : null;
    }
    return _accounts
        .where((a) => a.kind == event.kind && a.id == event.accountId)
        .firstOrNull;
  }

  /// Whether this build lets a person change events at all
  /// ([changeEventsInBuild]).
  bool get changesEvents => changeEventsInBuild;

  /// Whether [account]'s events can be changed now, or the first change
  /// has to ask ([allowChanges]): once per account.
  bool canChange(CalendarAccount account) {
    if (!changeEventsInBuild) return false;
    return switch (account.kind) {
      CalendarKind.google ||
      CalendarKind.outlook => _tokens.byKey(account.key)?.canChange ?? false,
      CalendarKind.apple ||
      CalendarKind.android => prefs.changesAllowed(account.key),
    };
  }

  /// The account a sign-in to change events waits on, by key.
  String? get allowing => _allowing;

  /// What the first-change sheet goes on to when the person continues: a
  /// sign-in asking to change events for Google and Outlook, Android's own
  /// question, and for Apple, whose full access already changes events,
  /// nothing more. The read-only sign-in keeps working whatever happens.
  Future<CalendarAllowResult> allowChanges(CalendarAccount account) async {
    if (!changeEventsInBuild) return CalendarAllowResult.stopped;
    if (canChange(account)) return CalendarAllowResult.allowed;
    if (_allowing != null || _connecting != null) {
      return CalendarAllowResult.stopped;
    }
    _allowing = account.key;
    notifyListeners();
    try {
      final result = switch (account.kind) {
        CalendarKind.google ||
        CalendarKind.outlook => await _allowAccount(account),
        CalendarKind.apple || CalendarKind.android => await _allowDevice(),
      };
      if (result == CalendarAllowResult.allowed &&
          account.id == deviceAccountId) {
        prefs.allowChanges(account.key);
      }
      return result;
    } finally {
      _allowing = null;
      if (!_disposed) notifyListeners();
    }
  }

  Future<CalendarAllowResult> _allowAccount(CalendarAccount account) async {
    final provider = providers.where((p) => p.kind == account.kind).firstOrNull;
    if (provider == null || _tokens.byKey(account.key) == null) {
      return CalendarAllowResult.stopped;
    }
    try {
      final tokens = await _signIn.signInToChange(provider, account);
      if (await _tokens.allowChanges(account.key, tokens) == null) {
        return CalendarAllowResult.stopped;
      }
      _readers.remove(account.key);
      _writers.remove(account.key);
      _problems.remove(account.key);
      _replace(account.copyWith(needsReconnecting: false));
      return CalendarAllowResult.allowed;
    } on CalendarAuthException catch (e) {
      return switch (e.problem) {
        CalendarAuthProblem.needsAdmin => CalendarAllowResult.needsAdmin,
        CalendarAuthProblem.offline => CalendarAllowResult.offline,
        _ => CalendarAllowResult.stopped,
      };
    } catch (error) {
      debugPrint('KapyNotes: calendar allow failed: ${error.runtimeType}');
      return CalendarAllowResult.stopped;
    }
  }

  Future<CalendarAllowResult> _allowDevice() async {
    final device = this.device;
    if (device == null) return CalendarAllowResult.stopped;
    var access = await device.writeStatus();
    if (access != PermissionState.allowed) {
      access = await SystemQuestions.ask(device.requestWrite);
    }
    return access == PermissionState.allowed
        ? CalendarAllowResult.allowed
        : CalendarAllowResult.denied;
  }

  final Map<String, CalendarWriter> _writers = {};

  /// What writes to [account]'s calendars; null in a build that doesn't
  /// change events.
  CalendarWriter? writerOf(CalendarAccount account) {
    if (!changeEventsInBuild) return null;
    final made =
        _writers[account.key] ??
        _writerFor?.call(account) ??
        _defaultWriter(account);
    if (made != null) _writers[account.key] = made;
    return made;
  }

  CalendarWriter? _defaultWriter(CalendarAccount account) {
    final device = this.device;
    if (account.id == deviceAccountId) {
      return device is DeviceCalendarChannel
          ? DeviceCalendarWriter(device)
          : null;
    }
    final client = _httpOf(account);
    return account.kind == CalendarKind.google
        ? GoogleCalendarWriter(client)
        : OutlookCalendarWriter(client);
  }

  /// Changes [event], the very copy to write ([copyToChange]), to [to],
  /// written only over the version it was read at. Done, it shows at once,
  /// and a copy elsewhere still at the old start folds into it until it
  /// catches up. Changed elsewhere, it shows as it is now. Nothing is
  /// queued or tried again.
  Future<CalendarWriteResult> change(
    CalendarEvent event,
    CalendarChange to, {
    CalendarSpan span = CalendarSpan.one,
    bool tellGuests = true,
  }) async {
    final account = accountOf(event);
    final writer = account == null ? null : writerOf(account);
    if (account == null || writer == null || !canChange(account)) {
      return CalendarWriteResult.needsPermission;
    }
    final result = await writer.change(
      event,
      to,
      span: span,
      tellGuests: tellGuests,
    );
    if (_disposed) return result;
    switch (result.outcome) {
      case CalendarWriteOutcome.done:
        final one = spanOf(event, span) == CalendarSpan.one;
        _put(event, _changed(event, to, one ? result.version : null));
        _moves.moved(event, to.start, allDay: to.allDay);
        notifyListeners();
        unawaited(refresh());
      case CalendarWriteOutcome.changedElsewhere:
        if (result.event case final now?) _put(event, now);
        notifyListeners();
      case CalendarWriteOutcome.gone:
        _put(event, null);
        notifyListeners();
      default:
    }
    return result;
  }

  /// Deletes [event], the very copy to write ([copyToChange]), only over
  /// the version it was read at.
  Future<CalendarWriteResult> delete(
    CalendarEvent event, {
    CalendarSpan span = CalendarSpan.one,
    bool tellGuests = true,
  }) async {
    final account = accountOf(event);
    final writer = account == null ? null : writerOf(account);
    if (account == null || writer == null || !canChange(account)) {
      return CalendarWriteResult.needsPermission;
    }
    final result = await writer.delete(
      event,
      span: span,
      tellGuests: tellGuests,
    );
    if (_disposed) return result;
    switch (result.outcome) {
      case CalendarWriteOutcome.done || CalendarWriteOutcome.gone:
        _put(event, null);
        notifyListeners();
        unawaited(refresh());
      case CalendarWriteOutcome.changedElsewhere:
        if (result.event case final now?) _put(event, now);
        notifyListeners();
      default:
    }
    return result;
  }

  final Set<String> _held = {};

  /// Leaves [event] and its copies out of what shows while its delete
  /// waits on Undo; [release] brings it back.
  void hold(CalendarEvent event) {
    _held.addAll(event.keys);
    notifyListeners();
  }

  void release(CalendarEvent event) {
    _held.removeAll(event.keys);
    if (!_disposed) notifyListeners();
  }

  final Map<String, _Waiting> _waiting = {};
  final Expando<CalendarLook> _looks = Expando();

  /// Keeps [shown] from a second change until [stopChanging], and with
  /// [to], shows it there ([CalendarLook.waiting]) while its change waits on
  /// a question or on its calendar: in memory only, nothing written or
  /// queued. False, and nothing kept, when a change to it is already under
  /// way.
  bool startChanging(CalendarEvent shown, CalendarChange? to) {
    if (isChanging(shown)) return false;
    final waiting = _Waiting(shown, to);
    for (final key in shown.keys) {
      _waiting[key] = waiting;
    }
    notifyListeners();
    return true;
  }

  /// Whether a question about [shown]'s change is open, while its old place
  /// shows too ([wasBetween]).
  void askingAbout(CalendarEvent shown, bool asking) {
    final waiting = _waitingOf(shown);
    if (waiting == null || waiting.asking == asking) return;
    waiting.asking = asking;
    if (!_disposed) notifyListeners();
  }

  void stopChanging(CalendarEvent shown) {
    final waiting = _waitingOf(shown);
    _waiting.removeWhere((_, each) => identical(each, waiting));
    if (!_disposed) notifyListeners();
  }

  /// Whether a change to [event] is under way: asked about, or being written.
  bool isChanging(CalendarEvent event) => _waitingOf(event) != null;

  /// How [event], as [eventsBetween] or [wasBetween] gave it, is drawn.
  CalendarLook lookOf(CalendarEvent event) =>
      _looks[event] ?? CalendarLook.asRead;

  /// Where the events whose change waits on an open question were, between
  /// [from] and [to], each [CalendarLook.was].
  List<CalendarEvent> wasBetween(DateTime from, DateTime to) => [
    for (final waiting in _waiting.values.toSet())
      if (waiting.asking &&
          waiting.to != null &&
          waiting.shown.overlaps(from, to))
        _marked(
          waiting.shown.withCopies(waiting.shown.copies),
          CalendarLook.was,
        ),
  ];

  _Waiting? _waitingOf(CalendarEvent event) =>
      event.keys.map((key) => _waiting[key]).nonNulls.firstOrNull;

  CalendarEvent _marked(CalendarEvent event, CalendarLook look) {
    _looks[event] = look;
    return event;
  }

  /// [event] as last read or written here, at its newest version: what an
  /// Undo writes over.
  CalendarEvent? latest(CalendarEvent event) => _events[event.calendarKey]
      ?.where((each) => each.key == event.key)
      .firstOrNull;

  /// The name of [event]'s calendar, as it calls itself.
  String? calendarNameOf(CalendarEvent event) => _calendars.values
      .expand((calendars) => calendars)
      .where(
        (calendar) =>
            calendar.kind == event.kind &&
            calendar.accountId == event.accountId &&
            calendar.id == event.calendarId,
      )
      .firstOrNull
      ?.name;

  /// The copies folded into [shown] still at the old start a while after
  /// it was moved here: the calendars that haven't caught up.
  List<CalendarEvent> behind(CalendarEvent shown) => _moves.behind(shown);

  /// [event] as [to] leaves it, at [version].
  static CalendarEvent _changed(
    CalendarEvent event,
    CalendarChange to,
    String? version,
  ) => CalendarEvent(
    kind: event.kind,
    accountId: event.accountId,
    calendarId: event.calendarId,
    eventId: event.eventId,
    title: to.title,
    start: to.start,
    end: to.end,
    occurrence: event.occurrence,
    allDay: to.allDay,
    location: to.location,
    videoLink: event.videoLink,
    organizer: event.organizer,
    attendees: event.attendees,
    response: event.response,
    cancelled: event.cancelled,
    sharedId: event.sharedId,
    lock: event.lock,
    version: version ?? event.version,
    occurrenceId: event.occurrenceId,
  );

  /// Puts [now] where [before] was in what's been read, or takes [before]
  /// out for null.
  void _put(CalendarEvent before, CalendarEvent? now) {
    final events = _events[before.calendarKey];
    if (events == null) return;
    _events[before.calendarKey] = [
      for (final event in events)
        if (event.key != before.key) event else ?now,
    ];
  }

  /// Removes [account]: its tokens leave the keychain, Google is told to
  /// forget the sign-in, and its calendars and their show choices go.
  Future<void> remove(CalendarAccount account) async {
    await _load();
    final stored = _tokens.byKey(account.key);
    _accounts = [
      for (final a in _accounts)
        if (a.key != account.key) a,
    ];
    _readers.remove(account.key);
    _writers.remove(account.key);
    _problems.remove(account.key);
    _forget(account.key);
    prefs.forgetAccount(account.key);
    notifyListeners();
    await _tokens.remove(account.key);
    if (stored != null && stored.refreshToken.isNotEmpty) {
      await _signIn.revoke(
        CalendarProvider.forKind(account.kind),
        stored.refreshToken,
      );
    }
  }

  /// For a device whose notes were removed, which took the accounts' tokens
  /// from the keychain and this device's calendar choices from the store
  /// with them: the accounts and all that was read through them go, and so
  /// do the device's own calendars, off again as before they were turned on.
  void forgetAccounts() {
    _accounts = const [];
    unawaited(_tokens.forgetAll());
    _readers.clear();
    _writers.clear();
    _problems.clear();
    _calendars.clear();
    _events.clear();
    _eventsRead = false;
    prefs.forgotten();
  }

  /// Turns the device's own calendars on, asking the system the first time,
  /// or off. Turning them off only hides them here; the system keeps its
  /// answer.
  Future<void> setDeviceCalendars(bool on) async {
    final device = this.device;
    if (device == null) return;
    if (!on) {
      prefs.deviceCalendarsOn = false;
      _forget(_deviceKey);
      notifyListeners();
      return;
    }
    var access = await device.status();
    if (access == PermissionState.notAsked) {
      access = await SystemQuestions.ask(device.request);
    }
    _deviceAccess = access;
    prefs.deviceCalendarsOn = access == PermissionState.allowed;
    notifyListeners();
    if (prefs.deviceCalendarsOn) await refresh();
  }

  /// Opens where calendar access is changed: the Calendars page of the Mac's
  /// Privacy & Security settings, or Kapy Notes' own page in a phone's.
  Future<bool> openDeviceSettings() =>
      _permissions.openSettings(AppPermission.calendars);

  void setShown(CalendarInfo calendar, bool shown) {
    prefs.setShown(calendar, shown);
    if (shown && _eventOpens + _ranges.length > 0) unawaited(refresh());
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _deviceSettle?.cancel();
    if (_opens > 0) unawaited(device?.unwatch());
    prefs.removeListener(notifyListeners);
    unawaited(_signIn.cancel());
    _client?.close();
    super.dispose();
  }
}

/// How an event shows while a change to it waits.
enum CalendarLook {
  /// As its calendar has it.
  asRead,

  /// At the place it's being changed to, faded, until its calendar answers.
  waiting,

  /// Where it was, outlined, while a question about its change is open.
  was,
}

class _Waiting {
  _Waiting(this.shown, this.to);

  final CalendarEvent shown;
  final CalendarChange? to;
  bool asking = false;
}

/// Where the sheet before an account's first change leaves it.
enum CalendarAllowResult {
  /// Its events can be changed now.
  allowed,

  /// The sign-in was closed, refused or came back without the access: the
  /// account reads as before.
  stopped,

  /// A work account whose organization has to allow it first.
  needsAdmin,

  /// No connection for the sign-in.
  offline,

  /// The device said no.
  denied,
}

/// The events of one range, kept current while it's watched.
class CalendarRangeView extends ChangeNotifier
    implements ValueListenable<List<CalendarEvent>> {
  CalendarRangeView._(this._source, this._range) {
    _source.addListener(notifyListeners);
  }

  final CalendarSource _source;
  final (DateTime, DateTime) _range;

  @override
  List<CalendarEvent> get value => _source.eventsBetween(_range.$1, _range.$2);

  @override
  void dispose() {
    _source.removeListener(notifyListeners);
    _source._unwatch(_range);
    super.dispose();
  }
}
