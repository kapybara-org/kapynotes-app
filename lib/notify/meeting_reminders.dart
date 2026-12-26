import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'reminder.dart';

/// A meeting as the meeting reminder needs it: an id unique to this
/// occurrence, its title as the calendar has it, and when it starts.
typedef UpcomingMeeting = ({String id, String title, DateTime start});

/// The person's calendars, read for the meeting reminder. The caller
/// supplies it, and it reads only the window it is asked for, the next 24
/// hours, never the wider span a calendar view keeps. Nothing here reads a
/// calendar itself.
abstract interface class UpcomingMeetings {
  /// The meetings starting from [from] up to [to], read fresh for that window
  /// alone. Throws when the calendars can't be read; the last read then
  /// stands.
  Future<List<UpcomingMeeting>> between(DateTime from, DateTime to);
}

/// When the calendars were last read for meeting reminders, how early they
/// reminded then, and the system's ids ([Reminder.id]) of the meetings that
/// read handed over: numbers that name nothing of a meeting.
typedef MeetingsRead = ({DateTime at, Duration lead, Set<int> reminded});

/// "Remind me to take notes": one reminder per meeting starting in the next
/// [ahead], [lead] before it starts, for the scheduler to hand over with the
/// rest.
///
/// The calendars are read only while [isOn] says the switch is on: when it
/// starts, every [every] while the app runs, on [refresh] (the system's
/// background refresh, where there is one), and as the switch turns on.
/// Each read asks [source], which the caller supplies, for the next [ahead]
/// alone (24 hours), so the source must read only that window.
/// What a read finds is kept in memory and replaces the read before it;
/// turning the switch off drops it. The app writes none of it down, syncs
/// it or sends it, and none of it asks for permission. The system's
/// notification store holds each reminder handed to it, title included,
/// until it goes off or is taken back; Android's backups and device
/// transfers leave that store out.
///
/// A meeting found after its reminder was due, but before it starts, reminds
/// at once, saying how long is really left, and only once: a reminder that
/// went off stays gone when [lead] changes. One already under way never
/// reminds, but for a minute's grace at the start. What an earlier run of
/// the app handed over isn't handed again: [lastRead] says when it last read,
/// with what lead and which meetings, and each read is kept with [onRead],
/// only that time, the lead and the system's ids of the meetings.
class MeetingReminders extends ChangeNotifier {
  MeetingReminders({
    required this.source,
    required bool Function() isOn,
    Duration Function()? lead,
    Listenable? switchChanges,
    MeetingsRead? Function()? lastRead,
    void Function(MeetingsRead read)? onRead,
    DateTime Function()? now,
    this.every = const Duration(minutes: 5),
    this.ahead = const Duration(hours: 24),
  }) : _isOn = isOn,
       _lead = lead ?? (() => Duration.zero),
       _switchChanges = switchChanges,
       _lastRead = lastRead,
       _onRead = onRead,
       _now = now ?? (() => clock.now());

  final UpcomingMeetings source;
  final bool Function() _isOn;
  final Duration Function() _lead;
  final Listenable? _switchChanges;
  final MeetingsRead? Function()? _lastRead;
  final void Function(MeetingsRead read)? _onRead;
  final DateTime Function() _now;
  final Duration every;
  final Duration ahead;

  /// How long after its time a reminder still reminds: a pass a moment late
  /// still shows it; one long past never does.
  static const Duration _grace = Duration(minutes: 1);

  List<UpcomingMeeting> _meetings = const [];
  Map<String, _Planned> _planned = const {};
  Timer? _timer;
  bool _started = false;
  bool _on = false;
  Duration? _leadSeen;
  bool _heldBySystem = true;
  MeetingsRead? _before;
  bool _disposed = false;
  int _reads = 0;

  /// The reminders still ahead, or due a moment ago.
  List<Reminder> get reminders {
    final now = _now();
    return [
      for (final planned in _planned.values)
        if (planned.reminder case final reminder?
            when !now.isAfter(planned.until))
          reminder,
    ];
  }

  /// Reads now if the switch is on, then keeps reading while the app runs.
  /// [heldBySystem] says whether reminders handed over go off with the app
  /// closed, which decides what an earlier run already reminded of.
  Future<void> start({bool heldBySystem = true}) async {
    if (_started || _disposed) return;
    _started = true;
    _heldBySystem = heldBySystem;
    _on = _isOn();
    _leadSeen = _lead();
    if (_on) _before = _lastRead?.call();
    _switchChanges?.addListener(_switched);
    await _follow();
  }

  /// A read now, if the switch is on: what the system's background refresh
  /// runs.
  Future<void> refresh() => _isOn() ? _read() : Future.value();

  /// Follows the switch as it turns and the lead as it changes, and nothing
  /// else [switchChanges] tells.
  void _switched() {
    final on = _isOn();
    final lead = _lead();
    if (on != _on) {
      _on = on;
      _leadSeen = lead;
      _before = null;
      unawaited(_follow());
      return;
    }
    if (lead == _leadSeen) return;
    _leadSeen = lead;
    if (on) _plan(_now());
  }

  Future<void> _follow() async {
    _timer?.cancel();
    if (_disposed) return;
    if (!_isOn()) {
      _reads++;
      _meetings = const [];
      _replace(const {});
      return;
    }
    _timer = Timer.periodic(every, (_) => unawaited(_read()));
    await _read();
  }

  Future<void> _read() async {
    if (_disposed || !_isOn()) return;
    final read = ++_reads;
    final now = _now();
    List<UpcomingMeeting> meetings;
    try {
      meetings = await source.between(now.subtract(_grace), now.add(ahead));
    } catch (error) {
      debugPrint(
        'KapyNotes: meeting reminders could not read the calendars: '
        '${error.runtimeType}',
      );
      return;
    }
    if (_disposed || read != _reads || !_isOn()) return;
    _meetings = meetings;
    _plan(now);
    _before = null;
    _onRead?.call((
      at: now,
      lead: _lead(),
      reminded: {
        for (final id in _planned.keys) reminderId(ReminderKind.meeting, id),
      },
    ));
  }

  /// Plans each meeting's reminder at [now] from the last read.
  void _plan(DateTime now) {
    final lead = _lead();
    final next = <String, _Planned>{};
    for (final meeting in _meetings) {
      if (meeting.id.isEmpty || next.containsKey(meeting.id)) continue;
      final held = _planned[meeting.id];
      if (held != null && !held.at.isAfter(now)) {
        next[meeting.id] = held;
        continue;
      }
      final start = meeting.start;
      final due = start.subtract(lead);
      if (due.isAfter(now)) {
        next[meeting.id] = (
          at: due,
          until: due.add(_grace),
          reminder: _reminderOf(meeting, due, lead),
        );
      } else if (start.isAfter(now)) {
        next[meeting.id] = _remindedBefore(meeting.id, start, due, lead)
            ? (at: due, until: due, reminder: null)
            : (
                at: now,
                until: now.add(_grace),
                reminder: _reminderOf(
                  meeting,
                  now,
                  start.difference(now),
                  immediate: true,
                ),
              );
      } else if (lead == Duration.zero &&
          !start.isBefore(now.subtract(_grace))) {
        next[meeting.id] = (
          at: start,
          until: start.add(_grace),
          reminder: _reminderOf(meeting, start, Duration.zero),
        );
      }
    }
    _replace(next);
  }

  /// Whether an earlier run of the app already reminded of meeting [id] at
  /// [start] whose reminder was due at [due]: its last read, with the same
  /// [lead], found the meeting and handed it over, and either the system
  /// held the reminder from then on, or that run read again after it was
  /// due.
  bool _remindedBefore(String id, DateTime start, DateTime due, Duration lead) {
    final before = _before;
    if (before == null || before.lead != lead) return false;
    if (!before.reminded.contains(reminderId(ReminderKind.meeting, id))) {
      return false;
    }
    if (start.isAfter(before.at.add(ahead))) return false;
    return _heldBySystem || !before.at.isBefore(due);
  }

  static Reminder _reminderOf(
    UpcomingMeeting meeting,
    DateTime at,
    Duration left, {
    bool immediate = false,
  }) {
    final local = at.toLocal();
    final title = meeting.title
        .replaceAll(RegExp(r'[\x00-\x1F\x7F]'), ' ')
        .trim();
    return Reminder(
      kind: ReminderKind.meeting,
      recordId: meeting.id,
      noteId: '',
      day: DateTime(local.year, local.month, local.day),
      minute: local.hour * 60 + local.minute,
      title: String.fromCharCodes(title.runes.take(80)),
      body: meetingStartsIn(left),
      immediate: immediate,
    );
  }

  void _replace(Map<String, _Planned> next) {
    final before = _planned;
    _planned = next;
    if (mapEquals(next, before)) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _switchChanges?.removeListener(_switched);
    super.dispose();
  }
}

/// A meeting's reminder: when it is due, how long it still shows after that,
/// and what it says. No reminder for one an earlier run already gave.
typedef _Planned = ({DateTime at, DateTime until, Reminder? reminder});

/// What a meeting's reminder says, [left] before it starts: "Starting now",
/// "Starts in 3 minutes", "Starts in 1 hour". Part of a minute counts as a
/// minute.
String meetingStartsIn(Duration left) {
  final minutes = (left.inSeconds + 59) ~/ 60;
  if (minutes <= 0) return 'Starting now';
  if (minutes % 60 == 0) {
    final hours = minutes ~/ 60;
    return 'Starts in $hours ${hours == 1 ? 'hour' : 'hours'}';
  }
  return 'Starts in $minutes ${minutes == 1 ? 'minute' : 'minutes'}';
}
