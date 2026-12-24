/// A day as Kapy AI is told it: its weekday and its date, "Friday
/// 2026-12-25", so a model never has to work the weekday out itself.
String modelDay(DateTime day) =>
    '${_weekdays[day.weekday - 1]} ${day.year}-${_two(day.month)}-${_two(day.day)}';

String _two(int value) => value.toString().padLeft(2, '0');

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];
