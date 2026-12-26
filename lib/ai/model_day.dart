/// A day as Kapy AI is told it, the way people say it: its weekday and its
/// date, "Friday 25 December 2026", so a model never works the weekday out
/// itself and never echoes a machine's date back.
String modelDay(DateTime day) =>
    '${_weekdays[day.weekday - 1]} ${day.day} ${_months[day.month - 1]} '
    '${day.year}';

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];
