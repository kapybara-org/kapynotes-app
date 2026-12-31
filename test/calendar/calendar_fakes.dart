import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:kapy_notes/calendar/device_calendar.dart';
import 'package:kapy_notes/calendar/calendar_http.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_oauth.dart';
import 'package:kapy_notes/calendar/calendar_prefs.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/calendar/calendar_times.dart';
import 'package:kapy_notes/calendar/calendar_tokens.dart';
import 'package:kapy_notes/calendar/calendar_writer.dart';
import 'package:kapy_notes/core/oauth/oauth_random.dart';
import 'package:kapy_notes/core/permissions.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/task_board.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_repeat.dart';
import 'package:kapy_notes/sync/key_store.dart';

/// A keychain in memory, counting what it's asked.
class MemorySecureStore implements SecureStore {
  final Map<String, String> entries = {};
  int reads = 0;
  int writes = 0;
  bool failWrites = false;

  @override
  Future<String?> read(String key) async {
    reads++;
    return entries[key];
  }

  @override
  Future<void> write(String key, String value) async {
    writes++;
    if (failWrites) throw StateError('no keyring');
    entries[key] = value;
  }

  @override
  Future<void> delete(String key) async => entries.remove(key);
}

/// Preferences in memory, never on disk.
class MemoryLocalStore extends LocalStore {
  MemoryLocalStore() : super(fileName: 'calendar-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;

  @override
  void putNow(String key, Object? value) => data[key] = value;
}

/// A provider with a made-up client, for a test that connects.
CalendarProvider testProvider(
  CalendarKind kind, {
  List<String> wantedScopes = const [],
  String secret = '',
}) {
  final real = CalendarProvider.forKind(kind);
  return CalendarProvider(
    kind: kind,
    clientId: 'client-${kind.name}',
    clientSecret: secret,
    authorizeUrl: real.authorizeUrl,
    tokenUrl: real.tokenUrl,
    revokeUrl: real.revokeUrl,
    scopes: real.scopes,
    wantedScopes: wantedScopes,
    loopbackHost: real.loopbackHost,
    extraParameters: real.extraParameters,
  );
}

/// An unsigned ID token naming [sub] and [email].
String idToken({String sub = 'person-1', String? email, String? username}) {
  String part(Map<String, Object?> json) =>
      base64Url.encode(utf8.encode(jsonEncode(json))).replaceAll('=', '');
  return '${part({'alg': 'none'})}.${part({'sub': sub, 'email': ?email, 'preferred_username': ?username})}.';
}

const Color work = Color(0xFF6D88BE);
const Color team = Color(0xFF9C77B4);
const Color workColor = work;
const Color teamColor = team;

CalendarAccount googleAccount({bool needsReconnecting = false}) =>
    CalendarAccount(
      kind: CalendarKind.google,
      id: 'g-1',
      label: 'sam@rivera.studio',
      needsReconnecting: needsReconnecting,
    );

const CalendarAccount outlookAccount = CalendarAccount(
  kind: CalendarKind.outlook,
  id: 'o-1',
  label: 'sam@acme.com',
);

CalendarInfo calendar(
  CalendarAccount account,
  String id,
  String name, {
  Color? color,
  bool shownByDefault = true,
}) => CalendarInfo(
  kind: account.kind,
  accountId: account.id,
  id: id,
  name: name,
  color: color,
  shownByDefault: shownByDefault,
);

CalendarEvent event(
  CalendarInfo calendar,
  String id,
  DateTime start, {
  Duration length = const Duration(minutes: 30),
  bool allDay = false,
  CalendarResponse response = CalendarResponse.accepted,
  bool cancelled = false,
}) => CalendarEvent(
  kind: calendar.kind,
  accountId: calendar.accountId,
  calendarId: calendar.id,
  eventId: id,
  title: 'Event $id',
  start: start,
  end: start.add(length),
  allDay: allDay,
  response: response,
  cancelled: cancelled,
);

/// One account's calendars and events, counting the reads.
class FakeReader implements RemoteCalendarReader {
  FakeReader(this.list, [Map<String, List<CalendarEvent>>? events])
    : byCalendar = events ?? {};

  List<CalendarInfo> list;
  final Map<String, List<CalendarEvent>> byCalendar;
  int calendarReads = 0;
  int eventReads = 0;
  CalendarReadException? fail;
  final List<CalendarWindow> windows = [];

  @override
  Future<List<CalendarInfo>> calendars() async {
    calendarReads++;
    final failure = fail;
    if (failure != null) throw failure;
    return list;
  }

  @override
  Future<List<CalendarEvent>> events(
    CalendarInfo calendar,
    CalendarWindow window,
  ) async {
    eventReads++;
    windows.add(window);
    return byCalendar[calendar.id] ?? const [];
  }
}

class FakeDeviceCalendar implements DeviceCalendar {
  FakeDeviceCalendar({
    this.access = PermissionState.notAsked,
    this.grant = true,
    this.kind = CalendarKind.apple,
  });

  @override
  final CalendarKind kind;

  PermissionState access;
  final bool grant;
  List<CalendarInfo> list = const [];
  List<CalendarEvent> all = const [];
  int requests = 0;
  int eventReads = 0;
  int watches = 0;
  int unwatches = 0;
  VoidCallback? onChange;

  @override
  Future<PermissionState> status() async => access;

  @override
  Future<PermissionState> request() async {
    requests++;
    if (access == PermissionState.notAsked) {
      access = grant ? PermissionState.allowed : PermissionState.denied;
    }
    return access;
  }

  /// Where changing events stands; Apple's full access already changes them.
  PermissionState? writeAccess;
  bool grantWrite = true;
  int writeRequests = 0;

  @override
  Future<PermissionState> writeStatus() async => writeAccess ?? access;

  @override
  Future<PermissionState> requestWrite() async {
    writeRequests++;
    if (writeAccess == null) return request();
    if (writeAccess == PermissionState.notAsked) {
      writeAccess = grantWrite
          ? PermissionState.allowed
          : PermissionState.denied;
    }
    return writeAccess!;
  }

  @override
  Future<List<CalendarInfo>> calendars() async => list;

  @override
  Future<List<CalendarEvent>> events(
    Iterable<String> calendarIds,
    CalendarWindow window,
  ) async {
    eventReads++;
    final ids = calendarIds.toSet();
    return [
      for (final e in all)
        if (ids.contains(e.calendarId)) e,
    ];
  }

  @override
  Future<void> watch(VoidCallback onChange) async {
    watches++;
    this.onChange = onChange;
  }

  @override
  Future<void> unwatch() async {
    unwatches++;
    onChange = null;
  }
}

/// A sign-in that answers straight away, recording what it's asked.
class FakeSignIn extends CalendarSignIn {
  FakeSignIn({this.answer, this.failure}) : super(browser: (_) async => true);

  ({CalendarAccount account, CalendarTokens tokens})? answer;
  CalendarAuthException? failure;
  final List<String> revoked = [];
  Completer<void>? hold;

  @override
  Future<({CalendarAccount account, CalendarTokens tokens})> signIn(
    CalendarProvider provider, {
    Pkce? pkce,
    String? state,
  }) async {
    await hold?.future;
    final failure = this.failure;
    if (failure != null) throw failure;
    return answer!;
  }

  /// What a sign-in to change events answers, and the accounts it was for.
  CalendarTokens? changeAnswer;
  CalendarAuthException? changeFailure;
  final List<CalendarAccount> changeAsked = [];

  @override
  Future<CalendarTokens> signInToChange(
    CalendarProvider provider,
    CalendarAccount account, {
    Pkce? pkce,
    String? state,
  }) async {
    changeAsked.add(account);
    await hold?.future;
    final failure = changeFailure;
    if (failure != null) throw failure;
    return changeAnswer!;
  }

  @override
  Future<void> cancel() async {
    hold?.complete();
    hold = null;
  }

  @override
  Future<void> revoke(CalendarProvider provider, String token) async =>
      revoked.add(token);
}

/// Stores [accounts] in [keychain] as connected.
Future<void> connectAccounts(
  MemorySecureStore keychain,
  List<CalendarAccount> accounts,
) async {
  final tokens = CalendarTokenStore(keychain);
  for (final account in accounts) {
    await tokens.put(
      StoredCalendarAccount(
        account: account,
        refreshToken: 'refresh-${account.id}',
        accessToken: 'access-${account.id}',
        expiresAt: DateTime.utc(2100),
      ),
    );
  }
}

/// A source over fakes.
CalendarSource fakeSource({
  required MemorySecureStore keychain,
  LocalStore? store,
  DeviceCalendar? device,
  Map<String, FakeReader> readers = const {},
  List<CalendarProvider> providers = const [],
  CalendarSignIn? signIn,
  DateTime Function()? now,
  Permissions permissions = const Permissions(),
  Map<String, CalendarWriter> writers = const {},
}) => CalendarSource(
  prefs: CalendarPrefs(store ?? MemoryLocalStore()),
  tokens: CalendarTokenStore(keychain),
  device: device,
  providers: providers,
  signIn: signIn ?? FakeSignIn(),
  readerFor: (account) => readers[account.key] ?? FakeReader(const []),
  writerFor: (account) => writers[account.key],
  now: now,
  permissions: permissions,
  probeKeyring: () async {},
);

/// One source's writes, each answered with [answer].
class FakeWriter implements CalendarWriter {
  CalendarWriteResult answer = const CalendarWriteResult(
    CalendarWriteOutcome.done,
    version: 'v2',
  );

  /// Each write: the event, and what it was changed to, null for a delete.
  final List<(CalendarEvent, CalendarChange?)> writes = [];

  /// Each write's span and whether it told the guests.
  final List<(CalendarSpan, bool)> asked = [];

  /// When set, changes are answered only once it completes, as a slow
  /// calendar answers.
  Completer<CalendarWriteResult>? slow;

  @override
  CalendarGuestNotice get guestNotice => CalendarGuestNotice.asked;

  @override
  Future<CalendarWriteResult> change(
    CalendarEvent event,
    CalendarChange to, {
    CalendarSpan span = CalendarSpan.one,
    bool tellGuests = true,
  }) async {
    writes.add((event, to));
    asked.add((span, tellGuests));
    return slow?.future ?? answer;
  }

  @override
  Future<CalendarWriteResult> delete(
    CalendarEvent event, {
    CalendarSpan span = CalendarSpan.one,
    bool tellGuests = true,
  }) async {
    writes.add((event, null));
    asked.add((span, tellGuests));
    return answer;
  }
}

/// Times for tasks and notes, as their records keep them: tasks
/// found by their words, notes by their ids. Writes are kept and counted.
class FakeCalendarTimes extends ChangeNotifier implements CalendarTimes {
  FakeCalendarTimes({
    Map<String, CalendarTime>? tasks,
    Map<String, CalendarTime>? notes,
    Map<String, DateTime>? days,
    this.keeps = true,
  }) : tasks = tasks ?? {},
       notes = notes ?? {},
       days = days ?? {};

  /// By the task's words.
  final Map<String, CalendarTime> tasks;

  /// The days tasks sit on without an hour, by their words.
  final Map<String, DateTime> days;

  /// By the note's id.
  final Map<String, CalendarTime> notes;

  /// Whether a write is kept, or refused as a full account would.
  bool keeps;

  final List<(String, CalendarTime?)> taskWrites = [];
  final List<(String, DateTime, CalendarTime?)> noteWrites = [];

  @override
  CalendarTime? ofTask(TaskEntry entry) {
    for (final MapEntry(:key, :value) in tasks.entries) {
      if (wordsDigest(key) == entry.words.v) return value;
    }
    return null;
  }

  @override
  DateTime? dayOfTask(TaskEntry entry) {
    for (final MapEntry(:key, :value) in days.entries) {
      if (wordsDigest(key) == entry.words.v) return value;
    }
    return null;
  }

  /// The tasks taken off the calendar, by their words.
  final Set<String> takenOff = {};

  @override
  bool tookOff(TaskEntry entry) =>
      takenOff.any((words) => wordsDigest(words) == entry.words.v);

  @override
  CalendarTime? ofNote(String noteId) => notes[noteId];

  final List<(String, DateTime?)> dayWrites = [];

  @override
  bool setTaskDay(TaskItem task, DateTime? day) {
    dayWrites.add((task.words, day));
    if (!keeps) return false;
    tasks.remove(task.words);
    if (day == null) {
      days.remove(task.words);
      takenOff.add(task.words);
    } else {
      days[task.words] = day;
      takenOff.remove(task.words);
    }
    notifyListeners();
    return true;
  }

  @override
  bool setTask(TaskItem task, CalendarTime? time) {
    taskWrites.add((task.words, time));
    if (!keeps) return false;
    days.remove(task.words);
    if (time == null) {
      tasks.remove(task.words);
      takenOff.add(task.words);
    } else {
      tasks[task.words] = time;
      takenOff.remove(task.words);
    }
    notifyListeners();
    return true;
  }

  final List<(String, TaskRepeat?)> repeatWrites = [];

  @override
  bool setTaskWhen(TaskItem task, CalendarTime? time, TaskRepeat? repeat) {
    repeatWrites.add((task.words, repeat));
    return setTask(task, time);
  }

  @override
  bool setNote(String noteId, DateTime day, CalendarTime? time) {
    noteWrites.add((noteId, day, time));
    if (!keeps) return false;
    if (time == null) {
      notes.remove(noteId);
    } else {
      notes[noteId] = time;
    }
    notifyListeners();
    return true;
  }
}
