import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import 'calendar_model.dart';
import 'calendar_region.dart';

/// The meeting beside Kapy's icon, as the menu bar or tray shows it: its
/// [name], or null when [count] meetings start in the same minute or the
/// person asked for only the time; [when] it starts as a countdown, "in 19h",
/// "in 2h 10m", "in 12m" or "now", for beside the icon; and [at], the
/// same where there's room for the exact time, "tomorrow 9:30", "12:30",
/// "in 12 min" or "now", for the tooltip and VoiceOver.
typedef MeetingCountdown = ({
  String? name,
  int count,
  String when,
  String at,
  bool now,
});

/// [countdown] naming [name] instead.
MeetingCountdown countdownNaming(MeetingCountdown countdown, String? name) => (
  name: name,
  count: countdown.count,
  when: countdown.when,
  at: countdown.at,
  now: countdown.now,
);

/// The meetings on now and in the next 24 hours, for the menu bar panel, the
/// tray's menu and the countdown beside the icon.
///
/// The calendars are read only while [isOn] says so: as it turns on, every
/// [every] while it stays on, and on [refresh] (the Mac waking, its clock or
/// time zone changing). Each read asks [read], which the caller supplies,
/// for what's on now and the next 24 hours alone. What a read finds is kept
/// in memory and replaces the read before it; turning it off drops it. The
/// app writes none of it down, syncs it or sends it.
///
/// Between reads it looks at the clock every [tick], and tells its listeners
/// only when what it shows has changed: at most once a minute while a
/// meeting counts down, once a read finds something new. A clock that moved
/// by more than a minute between two looks (the computer slept, or its time
/// was set) reads again.
class NextMeetings extends ChangeNotifier {
  NextMeetings({
    required this.read,
    required bool Function() isOn,
    Listenable? switchChanges,
    Listenable? readAgain,
    CalendarRegion Function()? region,
    DateTime Function()? now,
    this.every = const Duration(minutes: 5),
    this.tick = const Duration(seconds: 15),
  }) : _isOn = isOn,
       _switchChanges = switchChanges,
       _readAgain = readAgain,
       _region =
           region ??
           (() => const CalendarRegion(firstWeekday: 1, use24Hour: true)),
       _now = now ?? (() => clock.now());

  /// Reads the meetings starting from the first time up to the second.
  /// Throws when the calendars can't be read; the last read then stands.
  final Future<List<CalendarEvent>> Function(DateTime from, DateTime to) read;
  final bool Function() _isOn;
  final Listenable? _switchChanges;

  /// Tells when what is read may have changed, such as which calendars are
  /// shown: it reads again a moment later.
  final Listenable? _readAgain;
  final CalendarRegion Function() _region;
  final DateTime Function() _now;
  final Duration every;
  final Duration tick;

  /// How far ahead it reads, and how far back, for a meeting that is on now.
  static const Duration ahead = Duration(hours: 24);
  static const Duration back = Duration(hours: 1);

  /// How long a meeting stands beside the icon as on now: the time people
  /// join late. Then the next one counts down, or the icon stands alone.
  static const Duration nowFor = Duration(minutes: 10);

  /// From how long before it starts a meeting counts down in the tooltip,
  /// the tray menu and VoiceOver; earlier, they give the time it starts.
  static const Duration countdownFrom = Duration(hours: 1);

  List<CalendarEvent> _read = const [];
  List<CalendarEvent> _meetings = const [];
  MeetingCountdown? _countdown;
  Timer? _reads;
  Timer? _ticks;
  Timer? _settle;
  DateTime? _lastLook;
  bool _started = false;
  bool _on = false;
  bool _disposed = false;
  int _readings = 0;

  /// The meetings that haven't ended and start in the next 24 hours, soonest
  /// first, as of the last look at the clock. Empty while it is off.
  List<CalendarEvent> get meetings => _meetings;

  /// What stands beside the icon, or null for the icon alone.
  MeetingCountdown? get countdown => _countdown;

  /// When the clock was last looked at, which [meetings] and [countdown]
  /// are as of.
  DateTime get now => _lastLook ?? _now();

  bool get isOn => _on;

  /// Reads now if it's on, then follows [isOn] as [switchChanges] tells.
  Future<void> start() async {
    if (_started || _disposed) return;
    _started = true;
    _switchChanges?.addListener(_switched);
    _readAgain?.addListener(_changed);
    await _follow();
  }

  /// Reads again now, if it's on: the computer woke, or its clock or time
  /// zone changed.
  Future<void> refresh() async {
    if (!_on) return;
    _show(_now());
    await _readNow();
  }

  /// Looks at the clock again without reading: the way times are written
  /// changed.
  void redraw() {
    if (_on) _show(_now());
  }

  void _changed() {
    if (!_on) return;
    _settle?.cancel();
    _settle = Timer(const Duration(seconds: 1), () => unawaited(_readNow()));
  }

  void _switched() {
    if (_isOn() == _on) return;
    unawaited(_follow());
  }

  Future<void> _follow() async {
    _reads?.cancel();
    _ticks?.cancel();
    if (_disposed) return;
    _on = _isOn();
    if (!_on) {
      _readings++;
      _read = const [];
      _lastLook = null;
      _show(_now());
      return;
    }
    _reads = Timer.periodic(every, (_) => unawaited(_readNow()));
    _ticks = Timer.periodic(tick, (_) => _look());
    await _readNow();
  }

  void _look() {
    final now = _now();
    final last = _lastLook;
    if (last != null &&
        (now.difference(last) - tick).abs() > const Duration(minutes: 1)) {
      unawaited(_readNow());
    }
    _show(now);
  }

  Future<void> _readNow() async {
    if (_disposed || !_on) return;
    final reading = ++_readings;
    final now = _now();
    List<CalendarEvent> meetings;
    try {
      meetings = await read(now.subtract(back), now.add(ahead));
    } catch (error) {
      debugPrint(
        'KapyNotes: the menu bar could not read the calendars: '
        '${error.runtimeType}',
      );
      return;
    }
    if (_disposed || reading != _readings || !_on) return;
    _read = meetings;
    _show(_now());
  }

  void _show(DateTime now) {
    _lastLook = _on ? now : null;
    final end = now.add(ahead);
    final meetings = [
      for (final event in _read)
        if (!event.allDay &&
            event.end.isAfter(now) &&
            event.start.isBefore(end))
          event,
    ]..sort((a, b) => a.start.compareTo(b.start));
    final countdown = meetingCountdown(meetings, now, _region());
    if (countdown == _countdown && _sameMeetings(meetings, _meetings)) return;
    _meetings = meetings;
    _countdown = countdown;
    notifyListeners();
  }

  static bool _sameMeetings(List<CalendarEvent> a, List<CalendarEvent> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final x = a[i];
      final y = b[i];
      if (x.key != y.key ||
          x.title != y.title ||
          x.start != y.start ||
          x.end != y.end ||
          x.location != y.location ||
          x.videoLink != y.videoLink) {
        return false;
      }
    }
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    _reads?.cancel();
    _ticks?.cancel();
    _settle?.cancel();
    _switchChanges?.removeListener(_switched);
    _readAgain?.removeListener(_changed);
    super.dispose();
  }
}

/// What stands beside the icon at [now], from [meetings] soonest first: a
/// meeting in its first [NextMeetings.nowFor], else the next one to start,
/// else nothing. Meetings starting in the same minute stand together.
MeetingCountdown? meetingCountdown(
  List<CalendarEvent> meetings,
  DateTime now,
  CalendarRegion region,
) {
  CalendarEvent? onNow;
  CalendarEvent? next;
  for (final event in meetings) {
    if (event.allDay || !event.end.isAfter(now)) continue;
    if (!event.start.isAfter(now)) {
      if (now.difference(event.start) < NextMeetings.nowFor) onNow = event;
    } else {
      next ??= event;
    }
  }
  final shown = onNow ?? next;
  if (shown == null) return null;
  final minute = _minuteOf(shown.start);
  final together = [
    for (final event in meetings)
      if (!event.allDay &&
          event.end.isAfter(now) &&
          _minuteOf(event.start) == minute)
        event,
  ];
  return (
    name: together.length > 1 ? null : meetingTitle(shown),
    count: together.length,
    when: meetingCountdownWhen(shown, now),
    at: meetingWhen(shown, now, region),
    now: onNow != null,
  );
}

/// How long until [event] starts, seen from [now], as it stands beside the
/// icon, in the notes list's short form: "now" once it has; "in 12m" in the
/// last hour and "in 2h 10m" up to three hours, part of a minute counting as
/// a minute; then whole hours to the nearest, "in 19h", which change once an
/// hour.
String meetingCountdownWhen(CalendarEvent event, DateTime now) {
  final left = event.start.difference(now);
  if (left <= Duration.zero) return 'now';
  final minutes = (left.inMicroseconds / Duration.microsecondsPerMinute).ceil();
  if (minutes < 60) return 'in ${minutes}m';
  if (minutes < 180) {
    final rest = minutes % 60;
    return 'in ${minutes ~/ 60}h${rest == 0 ? '' : ' ${rest}m'}';
  }
  return 'in ${(left.inSeconds / 3600).round()}h';
}

/// When [event] starts, seen from [now]: "now" once it has, "in 12 min" in
/// the last hour (part of a minute counts as a minute), else the time it
/// starts, "9:30" or "9:30 AM", or "tomorrow 9:30" when that's tomorrow.
String meetingWhen(CalendarEvent event, DateTime now, CalendarRegion region) {
  final left = event.start.difference(now);
  if (left <= Duration.zero) return 'now';
  final minutes = (left.inMicroseconds / Duration.microsecondsPerMinute).ceil();
  if (minutes < NextMeetings.countdownFrom.inMinutes) return 'in $minutes min';
  final start = event.start.toLocal();
  final today = now.toLocal();
  final sameDay =
      start.year == today.year &&
      start.month == today.month &&
      start.day == today.day;
  return sameDay ? region.time(start) : 'tomorrow ${region.time(start)}';
}

/// [when] as a sentence's end: "in 12 min", "now", "at 9:30", "tomorrow at
/// 9:30".
String _at(String when) {
  if (when == 'now' || when.startsWith('in ')) return when;
  const tomorrow = 'tomorrow ';
  if (when.startsWith(tomorrow)) {
    return 'tomorrow at ${when.substring(tomorrow.length)}';
  }
  return 'at $when';
}

/// [countdown] as one line for the tray's tooltip, with the exact time:
/// "Standup in 12 min", "Standup tomorrow at 9:30", "2 meetings now"; with
/// no name, "Meeting in 12 min".
String meetingCountdownSentence(MeetingCountdown countdown) {
  final who =
      countdown.name ??
      (countdown.count > 1 ? '${countdown.count} meetings' : 'Meeting');
  return '$who ${_at(countdown.at)}';
}

/// [countdown] as VoiceOver reads the icon, with the exact time: "Standup,
/// in 12 minutes", "Standup, tomorrow at 9:30".
String meetingCountdownSpoken(MeetingCountdown countdown) {
  final who =
      countdown.name ??
      (countdown.count > 1 ? '${countdown.count} meetings' : 'Next meeting');
  final when = countdown.at;
  final minutes = RegExp(r'^in (\d+) min$').firstMatch(when)?.group(1);
  final spoken = minutes != null
      ? 'in $minutes ${minutes == '1' ? 'minute' : 'minutes'}'
      : _at(when);
  return '$who, $spoken';
}

/// [text] cut to [length] characters, with an ellipsis where it was cut.
String cutName(String text, int length) {
  final characters = text.runes.toList();
  if (characters.length <= length) return text;
  return '${String.fromCharCodes(characters.take(length - 1)).trimRight()}…';
}

/// [event]'s title on one line, as the menu bar and the tray show it.
String meetingTitle(CalendarEvent event) {
  final line = event.title.replaceAll(RegExp(r'[\x00-\x1F\x7F]'), ' ').trim();
  return line.isEmpty ? 'Meeting' : line;
}

int _minuteOf(DateTime at) =>
    at.millisecondsSinceEpoch ~/ Duration.millisecondsPerMinute;
