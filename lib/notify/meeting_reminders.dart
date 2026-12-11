import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'reminder.dart';

/// A meeting as the meeting-start reminder needs it: an id unique to this
/// occurrence, its title as the calendar has it, and when it starts.
typedef UpcomingMeeting = ({String id, String title, DateTime start});

/// The person's calendars, read for the meeting-start reminder. The caller
/// supplies it, and it reads only the window it is asked for, the next 24
/// hours, never the wider span a calendar view keeps. Nothing here reads a
/// calendar itself.
abstract interface class UpcomingMeetings {
  /// The meetings starting from [from] up to [to], read fresh for that window
  /// alone. Throws when the calendars can't be read; the last read then
  /// stands.
  Future<List<UpcomingMeeting>> between(DateTime from, DateTime to);
}

/// "Remind me to take notes when a meeting starts": one reminder per meeting
/// starting in the next [ahead], for the scheduler to hand over with the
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
class MeetingReminders extends ChangeNotifier {
  MeetingReminders({
    required this.source,
    required bool Function() isOn,
    Listenable? switchChanges,
    DateTime Function()? now,
    this.every = const Duration(minutes: 5),
    this.ahead = const Duration(hours: 24),
  }) : _isOn = isOn,
       _switchChanges = switchChanges,
       _now = now ?? (() => clock.now());

  final UpcomingMeetings source;
  final bool Function() _isOn;
  final Listenable? _switchChanges;
  final DateTime Function() _now;
  final Duration every;
  final Duration ahead;

  /// How long after its start a meeting still reminds: a pass a moment late
  /// still shows it; one long past never does.
  static const Duration _grace = Duration(minutes: 1);

  List<Reminder> _reminders = const [];
  Timer? _timer;
  bool _started = false;
  bool _on = false;
  bool _disposed = false;
  int _reads = 0;

  /// The reminders the last read found, still ahead or just starting.
  List<Reminder> get reminders {
    final from = _now().subtract(_grace);
    return [
      for (final reminder in _reminders)
        if (!reminder.wallClock.isBefore(from)) reminder,
    ];
  }

  /// Reads now if the switch is on, then keeps reading while the app runs.
  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    _on = _isOn();
    _switchChanges?.addListener(_switched);
    await _follow();
  }

  /// A read now, if the switch is on: what the system's background refresh
  /// runs.
  Future<void> refresh() => _isOn() ? _read() : Future.value();

  /// Follows the switch as it turns, and nothing else [switchChanges] tells.
  void _switched() {
    final on = _isOn();
    if (on == _on) return;
    _on = on;
    unawaited(_follow());
  }

  Future<void> _follow() async {
    _timer?.cancel();
    if (_disposed) return;
    if (!_isOn()) {
      _reads++;
      _replace(const []);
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
    _replace([
      for (final meeting in meetings)
        if (meeting.id.isNotEmpty) _reminderOf(meeting),
    ]);
  }

  static Reminder _reminderOf(UpcomingMeeting meeting) {
    final start = meeting.start.toLocal();
    final title = meeting.title
        .replaceAll(RegExp(r'[\x00-\x1F\x7F]'), ' ')
        .trim();
    return Reminder(
      kind: ReminderKind.meeting,
      recordId: meeting.id,
      noteId: '',
      day: DateTime(start.year, start.month, start.day),
      minute: start.hour * 60 + start.minute,
      title: String.fromCharCodes(title.runes.take(80)),
      body: 'Starting now',
    );
  }

  void _replace(List<Reminder> next) {
    if (listEquals(next, _reminders)) return;
    _reminders = next;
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
