import '../../core/region_time.dart';
import '../sidebar_timestamp.dart';

/// The four quick times every reminder picker offers, in minutes after
/// midnight: 9:00, 12:00, 15:00 and 18:00.
const List<int> reminderPresets = [9 * 60, 12 * 60, 15 * 60, 18 * 60];

/// Midnight of [instant]'s day.
DateTime dateOnly(DateTime instant) =>
    DateTime(instant.year, instant.month, instant.day);

/// The moment [minute] names on [day], on this device's clock.
DateTime atMinute(DateTime day, int minute) =>
    DateTime(day.year, day.month, day.day, minute ~/ 60, minute % 60);

/// [minute] as the device's clock writes it: "15:00" or "3:00 PM".
String minuteTime(int minute) => clockTime(atMinute(DateTime(2000), minute));

/// A time on a chip: [minuteTime], with a 12-hour clock's whole hours as
/// briefly as "3 PM".
String chipTime(int minute) {
  final time = minuteTime(minute);
  return RegionTime.clock24 ? time : time.replaceFirst(':00 ', ' ');
}

/// A day as the pickers name it: "Today", "Tomorrow", the weekday and the
/// date within the coming week ("Fri 21"), else the date ("Mon 4 Jan").
/// [midSentence] writes today and tomorrow in lower case.
String reminderDay(
  DateTime day, {
  required DateTime today,
  bool midSentence = false,
}) {
  final days = DateTime.utc(
    day.year,
    day.month,
    day.day,
  ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  final word = switch (days) {
    0 => 'Today',
    1 => 'Tomorrow',
    > 1 && < 7 => SidebarTimestamp.weekdayAndDay(day),
    _ => SidebarTimestamp.shortDay(day, now: today),
  };
  return midSentence && (days == 0 || days == 1) ? word.toLowerCase() : word;
}

/// A day and a time joined by "at": "Today at 15:00", or mid-sentence
/// "tomorrow at 9:00".
String reminderWhen(
  DateTime day,
  int minute, {
  required DateTime today,
  bool midSentence = false,
}) =>
    '${reminderDay(day, today: today, midSentence: midSentence)} at '
    '${minuteTime(minute)}';

/// A time as a list shows it: "10:00" on [today], "Fri 10:00" within a week
/// of it, else "4 Jan 10:00".
String listWhen(DateTime day, int minute, {required DateTime today}) {
  final days = DateTime.utc(
    day.year,
    day.month,
    day.day,
  ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  final time = minuteTime(minute);
  if (days == 0) return time;
  if (days.abs() < 7) return '${SidebarTimestamp.shortWeekday(day)} $time';
  return '${day.day} ${SidebarTimestamp.shortMonth(day)} $time';
}

/// What the hint in a desktop picker's time field says can be typed.
String typedTimeHint() =>
    RegionTime.clock24 ? 'Type 9 or 19:30' : 'Type 9 or 7:30 pm';

final RegExp _digits = RegExp(
  r'^(\d{1,2})(\d{2})\s*(?:([ap])\.?\s*(?:m\.?)?)?$',
);

final RegExp _separated = RegExp(
  r'^(\d{1,2})(?:[:.h](\d{2}))?\s*(?:([ap])\.?\s*(?:m\.?)?)?$',
);

/// The minute after midnight a typed time names, or null when it names
/// none: "9", "930", "19:30", "7:30 pm", "7pm" and "12 am" all read. Without
/// am or pm an hour is on the 24-hour clock, whichever clock the device
/// shows.
int? parseTypedTime(String text) {
  final typed = text.trim().toLowerCase();
  final match = _digits.firstMatch(typed) ?? _separated.firstMatch(typed);
  if (match == null) return null;
  var hour = int.parse(match.group(1)!);
  final minute = int.parse(match.group(2) ?? '0');
  final half = match.group(3);
  if (minute > 59) return null;
  if (half != null) {
    if (hour < 1 || hour > 12) return null;
    hour = hour % 12 + (half == 'p' ? 12 : 0);
  } else if (hour > 23) {
    return null;
  }
  return hour * 60 + minute;
}
