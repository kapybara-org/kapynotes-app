import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../core/system_questions.dart';
import '../data/local_store.dart';
import 'reminder.dart';
import 'reminder_host.dart';

/// [day] at [minute] on this device's clock as it is set now: the instant a
/// person's own time names in the zone they are in.
DateTime localInstant(DateTime day, int minute) =>
    DateTime(day.year, day.month, day.day, minute ~/ 60, minute % 60);

/// The device's zone as it stands, to notice it change.
String localZone() {
  final now = DateTime.now();
  return '${now.timeZoneName}${now.timeZoneOffset}';
}

/// The one scheduler, the same on every platform: it reads the reminders the
/// synced data holds and makes what the system holds match.
///
/// On every pass (an edit, a sync, start, resume, a time-zone or clock
/// change, a wake) it works out the next [reminderWindow] reminders still
/// ahead, turns each person's own time into an instant in the device's zone
/// as it is now, and, where the system keeps the schedule, cancels what is
/// gone and hands over what is new or changed. Ids come from the record, so a
/// pass replaces what an earlier one handed over.
///
/// Where the system keeps no schedule (Linux, and Windows until its own
/// scheduled toasts are shown to work for the Inno Setup install), the app
/// keeps it: a timer for the next reminder, looked at again each minute so a
/// sleep or a clock change cannot leave it late, showing each one once. One
/// due in the last [lateReminderReach] that never showed, because the app was
/// not running, shows at the next start, saying when it was due.
class ReminderScheduler {
  ReminderScheduler({
    required this.host,
    required List<Reminder> Function() read,
    required LocalStore store,
    Future<void> Function()? ready,
    Listenable? changes,
    DateTime Function()? now,
    DateTime Function(DateTime day, int minute)? instantOf,
    String Function()? zone,
    this.settle = const Duration(seconds: 2),
  }) : _read = read,
       _store = store,
       _ready = ready,
       _changes = changes,
       _now = now ?? (() => clock.now()),
       _instantOf = instantOf ?? localInstant,
       _zone = zone ?? localZone;

  final ReminderHost host;
  final List<Reminder> Function() _read;
  final LocalStore _store;
  final Future<void> Function()? _ready;
  final Listenable? _changes;
  final DateTime Function() _now;
  final DateTime Function(DateTime day, int minute) _instantOf;
  final String Function() _zone;

  /// How long a run of changes waits before one pass takes them all: notes
  /// change on every keystroke.
  final Duration settle;

  /// Taps on reminders, for the app to open.
  final ReminderTaps taps = ReminderTaps();

  /// Whether reminders may come late on this device: Android without alarm
  /// access. For the "Reminders may come late on this phone." line.
  final ValueNotifier<bool> mayComeLate = ValueNotifier(false);

  /// Whether the system shows this app's notifications, as last read: on
  /// each pass and after asking. For the crossed-out bell and the
  /// can't-remind line.
  final ValueNotifier<bool> canNotify = ValueNotifier(true);

  /// [mayComeLate] and [canNotify] together, for what shows either.
  late final Listenable deviceState = Listenable.merge([
    mayComeLate,
    canNotify,
  ]);

  static const String _shownKey = 'shown';
  static const String _askedKey = 'asked';
  static const String _planKey = 'plan';

  /// A reminder shown more than this after its time says when it was due.
  static const Duration _lateAfter = Duration(minutes: 1);

  /// How often the clock is looked at: a timer counts time the device is
  /// awake, so after a sleep it would go off late.
  static const Duration _look = Duration(minutes: 1);

  final Completer<ReminderTap?> _launched = Completer();
  Timer? _settleTimer;
  Timer? _clockTimer;
  Future<void>? _running;
  bool _again = false;
  bool _started = false;
  bool _disposed = false;

  /// Every reminder from [lateReminderReach] ago on, with its instant, where
  /// the app keeps the schedule.
  List<({Reminder reminder, DateTime at})> _kept = const [];

  /// The meeting reminders this run showed itself, on time or found late:
  /// kept in memory, as the meetings are, and never written with
  /// [_shownKey].
  final Set<String> _meetingsShown = {};

  String? _zoneSeen;
  DateTime? _wallSeen;
  Stopwatch _awake = clock.stopwatch();

  /// The tap that started the app, once the system has said; null when none
  /// did.
  Future<ReminderTap?> get launched => _launched.future;

  /// Readies the system's side, takes the tap that started the app, and
  /// makes the first pass once the data is read. From then on every change
  /// makes another.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    String? payload;
    try {
      await _store.load();
      await host.initialize(
        onTap: taps.offer,
        onClockChanged: () => unawaited(refresh()),
      );
      payload = await host.launchPayload();
    } catch (error) {
      debugPrint('KapyNotes: reminders could not start: $error');
    }
    taps.offer(payload);
    _launched.complete(taps.pending);
    await _ready?.call();
    if (_disposed) return;
    _changes?.addListener(_changed);
    await refresh();
  }

  void _changed() {
    _settleTimer?.cancel();
    _settleTimer = Timer(settle, () => unawaited(refresh()));
  }

  /// One pass now, or straight after the one under way.
  Future<void> refresh() {
    if (_disposed) return Future.value();
    final running = _running;
    if (running != null) {
      _again = true;
      return running;
    }
    return _running = _passes();
  }

  Future<void> _passes() async {
    try {
      do {
        _again = false;
        await _pass();
      } while (_again && !_disposed);
    } finally {
      _running = null;
    }
  }

  Future<void> _pass() async {
    _settleTimer?.cancel();
    await _readPermission();
    final now = _now();
    _zoneSeen = _zone();
    _wallSeen = now;
    _awake = clock.stopwatch()..start();
    final all =
        [
          for (final reminder in _read())
            (reminder: reminder, at: _instantOf(reminder.day, reminder.minute)),
        ]..sort((a, b) {
          final byAt = a.at.compareTo(b.at);
          return byAt != 0 ? byAt : a.reminder.id.compareTo(b.reminder.id);
        });
    final ahead = all.where((p) => p.at.isAfter(now)).toList();
    if (host.holdsSchedule) {
      await _showFoundLate(all, now);
      await _hand(ahead.take(reminderWindow).toList());
      _lookEachMinute();
    } else {
      final reach = now.subtract(lateReminderReach);
      _kept = [
        for (final p in all)
          if (p.at.isAfter(reach)) p,
      ];
      await _tick();
    }
  }

  /// Whether this install has asked the system for permission yet.
  bool get hasAsked => _store.data[_askedKey] == true;

  /// Asks the system for permission, once per install, and only from the
  /// person's own action on this device: Save or Add in When with Remind me
  /// on, or When's can't-remind link before the app has ever asked. A
  /// reminder that arrives by sync never asks, and neither does anything at
  /// launch: iOS gives one question per install and a decline is final, so
  /// it is not spent on something the person did on another device. Until
  /// then such a reminder is kept and this device shows it can't remind.
  Future<void> askPermission() async {
    if (hasAsked) return;
    _store.put(_askedKey, true);
    await SystemQuestions.ask(
      () => _quietly('ask for permission', host.askPermission),
    );
    await _readPermission();
  }

  Future<void> _readPermission() async {
    final allowed = await _quietly('read permission', host.allowed);
    if (!_disposed && allowed != null) canNotify.value = allowed;
  }

  /// Makes what the system holds match [wanted].
  Future<void> _hand(List<({Reminder reminder, DateTime at})> wanted) async {
    final exact = await _quietly('read alarm access', host.canBeOnTime) ?? true;
    mayComeLate.value = !exact;
    final held = {
      for (final reminder
          in await _quietly('read the schedule', host.held) ??
              const <HeldReminder>[])
        reminder.id: reminder,
    };
    final ids = {for (final p in wanted) p.reminder.id};
    for (final id in held.keys) {
      if (!ids.contains(id)) await _quietly('cancel', () => host.cancel(id));
    }
    for (final (:reminder, :at) in wanted) {
      final payload = reminder.tap.payload(at: at, exact: exact);
      final holding = held[reminder.id];
      if (holding != null &&
          holding.payload == payload &&
          holding.title == reminder.title &&
          holding.body == reminder.body) {
        continue;
      }
      await _quietly(
        'schedule',
        () => host.schedule(
          id: reminder.id,
          at: at,
          title: reminder.title,
          body: reminder.body,
          payload: payload,
          exact: exact,
        ),
      );
    }
    _store.put(_planKey, [
      for (final p in wanted)
        if (p.reminder.kind != ReminderKind.meeting) p.reminder.toJson(),
    ]);
  }

  /// Where the system keeps the schedule: shows each meeting reminder found
  /// after it was due, once, since the system takes only what's ahead.
  Future<void> _showFoundLate(
    List<({Reminder reminder, DateTime at})> all,
    DateTime now,
  ) async {
    for (final (:reminder, :at) in all) {
      if (!reminder.immediate ||
          at.isAfter(now) ||
          !_meetingsShown.add(reminder.key)) {
        continue;
      }
      final ok = await _quietly('show', () async {
        await host.show(
          id: reminder.id,
          title: reminder.title,
          body: reminder.body,
          payload: reminder.tap.payload(at: at, exact: true),
        );
        return true;
      });
      if (ok != true) _meetingsShown.remove(reminder.key);
    }
  }

  void _lookEachMinute() {
    _clockTimer?.cancel();
    _clockTimer = Timer(_look, () {
      if (!_clockMoved()) _lookEachMinute();
    });
  }

  /// Whether the zone changed or the wall clock moved apart from the time
  /// the device was awake, by a sleep or a clock being set; if so, a pass
  /// starts.
  bool _clockMoved() {
    final seen = _wallSeen;
    final wall = seen == null ? Duration.zero : _now().difference(seen);
    final moved =
        _zone() != _zoneSeen || (wall - _awake.elapsed).abs() > _lateAfter;
    if (moved) unawaited(refresh());
    return moved;
  }

  /// Where the app keeps the schedule: shows what is due and has not shown,
  /// then waits for the next, a minute at a time.
  Future<void> _tick() async {
    _clockTimer?.cancel();
    if (_disposed) return;
    final now = _now();
    final reach = now.subtract(lateReminderReach);
    final shown = _shown();
    final count = shown.length;
    var changed = false;
    for (final (:reminder, :at) in _kept) {
      if (at.isAfter(now)) break;
      final meeting = reminder.kind == ReminderKind.meeting;
      if (!at.isAfter(reach) ||
          shown.containsKey(reminder.key) ||
          (meeting && !_meetingsShown.add(reminder.key))) {
        continue;
      }
      if (!meeting) shown[reminder.key] = at.millisecondsSinceEpoch;
      final late = !meeting && now.difference(at) > _lateAfter;
      final ok = await _quietly('show', () async {
        await host.show(
          id: reminder.id,
          title: reminder.title,
          body: late ? reminder.lateBody : reminder.body,
          payload: reminder.tap.payload(at: at, exact: true),
        );
        return true;
      });
      if (ok == true) {
        changed = !meeting || changed;
      } else {
        shown.remove(reminder.key);
        _meetingsShown.remove(reminder.key);
      }
    }
    final forgotten = reach.subtract(lateReminderReach).millisecondsSinceEpoch;
    shown.removeWhere((_, at) => at < forgotten);
    if (changed || shown.length != count) _store.put(_shownKey, shown);
    if (_disposed) return;
    final next = _kept.where((p) => p.at.isAfter(now)).firstOrNull;
    final wait = next == null ? _look : next.at.difference(now);
    _clockTimer = Timer(wait < _look ? wait : _look, () {
      if (!_clockMoved()) unawaited(_tick());
    });
  }

  Map<String, int> _shown() {
    final raw = _store.data[_shownKey];
    return {
      if (raw is Map)
        for (final MapEntry(:key, :value) in raw.entries)
          if (key is String && value is int) key: value,
    };
  }

  /// Opens Android's page for on-time reminders; the next pass, on coming
  /// back, schedules exactly once access is given.
  Future<void> allowOnTime() => host.allowOnTime();

  /// [what] done, or null with the failure noted: one reminder the system
  /// refused must not stop the rest. Never logs a reminder's words.
  Future<T?> _quietly<T>(String what, Future<T> Function() action) async {
    try {
      return await action();
    } catch (error) {
      debugPrint('KapyNotes: reminders could not $what: ${error.runtimeType}');
      return null;
    }
  }

  void dispose() {
    _disposed = true;
    _changes?.removeListener(_changed);
    _settleTimer?.cancel();
    _clockTimer?.cancel();
    taps.dispose();
    mayComeLate.dispose();
    canNotify.dispose();
  }

  /// The reminders the last pass handed the system, as it saved them: what
  /// Android's time-zone receiver hands over again in the new zone, with the
  /// app not running.
  static List<Reminder> savedPlan(LocalStore store) {
    final raw = store.data[_planKey];
    return [
      if (raw is List)
        for (final item in raw) ?Reminder.fromJson(item),
    ];
  }
}
