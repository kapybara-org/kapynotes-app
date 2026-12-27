import 'dart:math' as math;

import '../data/note_days.dart';
import '../data/task_repeat.dart';

// How each task app's repeats become Kapy Notes' own, for every import: a
// rule Kapy Notes can follow becomes a [TaskRepeat]; anything else is null
// here, and the import keeps the app's words after the task.

int _daysIn(int year, int month) => DateTime(year, month + 1, 0).day;

bool _interval(int n) => n >= 1 && n <= TaskRepeat.maxInterval;

int? _int(Object? n) =>
    n is int ? n : (n is num && n == n.roundToDouble() ? n.toInt() : null);

/// The first date on or after [from] that falls in [month] on [day], the
/// month's last day where it has fewer.
DateTime _yearDate(int month, int day, DateTime from) {
  DateTime on(int year) =>
      DateTime(year, month, math.min(day, _daysIn(year, month)));
  final first = on(from.year);
  return first.isBefore(dateOnlyOf(from)) ? on(from.year + 1) : first;
}

/// The [nth] weekday of [month] in [year]: week 1 to 4, or -1 for the last.
DateTime _nthDate(int year, int month, MonthWeekday nth) {
  if (nth.week == -1) {
    final last = DateTime(year, month, _daysIn(year, month));
    return DateTime(year, month, last.day - (last.weekday - nth.weekday) % 7);
  }
  final first = DateTime(year, month);
  return DateTime(
    year,
    month,
    1 + (nth.weekday - first.weekday) % 7 + 7 * (nth.week - 1),
  );
}

/// A yearly rule on the nth weekday of [month], which Kapy Notes counts in
/// months: every 12 × [interval] months from its first date on or after
/// [from].
TaskRepeat? _yearlyNth(
  int interval,
  int month,
  MonthWeekday nth,
  DateTime from,
) {
  if (!_interval(12 * interval) || month < 1 || month > 12) return null;
  var start = _nthDate(from.year, month, nth);
  if (start.isBefore(dateOnlyOf(from))) {
    start = _nthDate(from.year + 1, month, nth);
  }
  return TaskRepeat(
    every: RepeatEvery.month,
    interval: 12 * interval,
    nth: nth,
    start: start,
  );
}

/// [rule] with its end: on [on], or after [count] dates. A count past what
/// Kapy Notes keeps reads as never ending, which it nearly is.
TaskRepeat _ending(TaskRepeat rule, {DateTime? on, int? count}) {
  if (on != null && !dateOnlyOf(on).isBefore(rule.start)) {
    return rule.copyWith(endsOn: dateOnlyOf(on), clearEnds: true);
  }
  if (count != null && count >= 1 && count <= TaskRepeat.maxAfter) {
    return rule.copyWith(endsAfter: count, clearEnds: true);
  }
  return rule;
}

const _weekdayNames = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

String _dayNames(List<int> days) {
  final names = [for (final d in days) _weekdayNames[d - 1]];
  return names.length == 1
      ? names.single
      : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';
}

// ---------------------------------------------------------------------------
// Microsoft To Do: Graph's patternedRecurrence.

const _graphDays = {
  'monday': 1,
  'tuesday': 2,
  'wednesday': 3,
  'thursday': 4,
  'friday': 5,
  'saturday': 6,
  'sunday': 7,
};

const _graphIndex = {
  'first': 1,
  'second': 2,
  'third': 3,
  'fourth': 4,
  'last': -1,
};

List<int>? _graphWeekdays(Object? raw) {
  if (raw is! List || raw.isEmpty) return null;
  final days = <int>[];
  for (final name in raw) {
    final day = name is String ? _graphDays[name.toLowerCase()] : null;
    if (day == null) return null;
    days.add(day);
  }
  return days;
}

/// A To Do task's repeat, from Graph's patternedRecurrence, for a task due
/// on [due]; null when Kapy Notes can't follow it.
TaskRepeat? repeatOfGraph(Object? recurrence, DateTime due) {
  if (recurrence is! Map) return null;
  final pattern = recurrence['pattern'];
  if (pattern is! Map) return null;
  final range = recurrence['range'] is Map
      ? recurrence['range'] as Map
      : const {};
  final interval = _int(pattern['interval']) ?? 1;
  if (!_interval(interval)) return null;
  final day = dateOnlyOf(due);
  final from = range['startDate'] is String
      ? dayOfKey(range['startDate'] as String)
      : null;
  // Where the count starts: the range's first day, as To Do counts weeks
  // and times from it, unless that comes after the task's own date.
  final start = from != null && !from.isAfter(day) ? from : day;
  final firstDay = pattern['firstDayOfWeek'];
  final weekStart =
      (firstDay is String ? _graphDays[firstDay.toLowerCase()] : null) ??
      DateTime.sunday;
  final days = _graphWeekdays(pattern['daysOfWeek']);
  final rawIndex = pattern['index'];
  final index =
      (rawIndex is String ? _graphIndex[rawIndex.toLowerCase()] : null) ?? 1;
  final dayOfMonth = _int(pattern['dayOfMonth']);
  final month = _int(pattern['month']);
  final monthDay = dayOfMonth != null && dayOfMonth >= 1 && dayOfMonth <= 31
      ? dayOfMonth
      : null;
  final inYear = month != null && month >= 1 && month <= 12 ? month : null;
  final TaskRepeat? rule = switch (pattern['type']) {
    'daily' => TaskRepeat(
      every: RepeatEvery.day,
      interval: interval,
      start: start,
    ),
    'weekly' when days != null => TaskRepeat(
      every: RepeatEvery.week,
      interval: interval,
      days: days,
      start: start,
      weekStart: weekStart,
    ),
    'absoluteMonthly' when monthDay != null => TaskRepeat(
      every: RepeatEvery.month,
      interval: interval,
      monthDay: monthDay,
      start: start,
    ),
    'relativeMonthly' when days != null && days.length == 1 => TaskRepeat(
      every: RepeatEvery.month,
      interval: interval,
      nth: MonthWeekday(index, days.single),
      start: start,
    ),
    'absoluteYearly' when inYear != null && monthDay != null => TaskRepeat(
      every: RepeatEvery.year,
      interval: interval,
      start: _yearDate(inYear, monthDay, start),
    ),
    'relativeYearly' when inYear != null && days != null && days.length == 1 =>
      _yearlyNth(interval, inYear, MonthWeekday(index, days.single), start),
    _ => null,
  };
  if (rule == null) return null;
  return switch (range['type']) {
    'endDate' => _ending(
      rule,
      on: range['endDate'] is String
          ? dayOfKey(range['endDate'] as String)
          : null,
    ),
    'numbered' => _ending(rule, count: _int(range['numberOfOccurrences'])),
    _ => rule,
  };
}

/// A To Do repeat Kapy Notes can't follow, in words for after the task:
/// "Every month on the first Monday and Friday".
String? graphRepeatWords(Object? recurrence) {
  if (recurrence is! Map || recurrence['pattern'] is! Map) return null;
  final pattern = recurrence['pattern'] as Map;
  final n = _int(pattern['interval']) ?? 1;
  final days = _graphWeekdays(pattern['daysOfWeek']);
  final rawIndex = pattern['index'];
  final index = rawIndex is String && _graphIndex.containsKey(rawIndex)
      ? rawIndex
      : 'first';
  String every(String unit) => n == 1 ? 'Every $unit' : 'Every $n ${unit}s';
  const months = [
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
  final month = _int(pattern['month']);
  final ofMonth = month != null && month >= 1 && month <= 12
      ? ' of ${months[month - 1]}'
      : '';
  return switch (pattern['type']) {
    'daily' => every('day'),
    'weekly' when days != null => '${every('week')} on ${_dayNames(days)}',
    'weekly' => every('week'),
    'relativeMonthly' when days != null =>
      '${every('month')} on the $index ${_dayNames(days)}',
    'absoluteMonthly' || 'relativeMonthly' => every('month'),
    'relativeYearly' when days != null =>
      '${every('year')} on the $index ${_dayNames(days)}$ofMonth',
    'absoluteYearly' || 'relativeYearly' => every('year'),
    _ => 'Repeats',
  };
}

// ---------------------------------------------------------------------------
// TickTick: iCalendar's RRULE.

const _icalDays = {
  'MO': 1,
  'TU': 2,
  'WE': 3,
  'TH': 4,
  'FR': 5,
  'SA': 6,
  'SU': 7,
};

const _rruleKeys = {
  'FREQ',
  'INTERVAL',
  'BYDAY',
  'BYMONTHDAY',
  'BYMONTH',
  'COUNT',
  'UNTIL',
  'WKST',
  'BYSETPOS',
};

final RegExp _icalDay = RegExp(r'^([+-]?\d)?(MO|TU|WE|TH|FR|SA|SU)$');

bool _place(int n) => (n >= 1 && n <= 4) || n == -1;

/// A repeat written as an iCalendar RRULE ("RRULE:FREQ=WEEKLY;BYDAY=MO,TH"),
/// for a task due on [due]; null for one Kapy Notes can't follow, and for
/// anything that isn't an RRULE.
TaskRepeat? repeatOfRrule(String text, DateTime due) {
  var rule = text.trim();
  if (rule.toUpperCase().startsWith('RRULE:')) rule = rule.substring(6);
  if (rule.isEmpty || rule.contains('\n')) return null;
  final parts = <String, String>{};
  for (final part in rule.split(';')) {
    if (part.trim().isEmpty) continue;
    final eq = part.indexOf('=');
    if (eq <= 0) return null;
    final key = part.substring(0, eq).trim().toUpperCase();
    if (!_rruleKeys.contains(key)) return null;
    parts[key] = part.substring(eq + 1).trim().toUpperCase();
  }
  final interval = parts['INTERVAL'] == null
      ? 1
      : int.tryParse(parts['INTERVAL']!);
  if (interval == null || !_interval(interval)) return null;
  final day = dateOnlyOf(due);
  final weekStart = _icalDays[parts['WKST']] ?? DateTime.monday;

  // BYDAY: plain days ("MO,TH"), or one with its place in the month ("2TU",
  // "-1FR").
  final plain = <int>[];
  MonthWeekday? nth;
  if (parts['BYDAY'] case final byDay?) {
    for (final token in byDay.split(',')) {
      final match = _icalDay.firstMatch(token.trim());
      if (match == null) return null;
      final weekday = _icalDays[match.group(2)]!;
      final place = match.group(1) == null ? null : int.parse(match.group(1)!);
      if (place == null) {
        plain.add(weekday);
      } else if (nth == null && _place(place)) {
        nth = MonthWeekday(place, weekday);
      } else {
        return null;
      }
    }
    if (nth != null && plain.isNotEmpty) return null;
  }
  if (parts['BYSETPOS'] case final byPos?) {
    final place = int.tryParse(byPos);
    if (place == null || nth != null || plain.length != 1 || !_place(place)) {
      return null;
    }
    nth = MonthWeekday(place, plain.single);
    plain.clear();
  }
  int? monthDay;
  if (parts['BYMONTHDAY'] case final byMonthDay?) {
    final n = int.tryParse(byMonthDay);
    if (n == null || n == 0 || n > 31 || n < -1) return null;
    monthDay = n == -1 ? 31 : n;
  }
  int? month;
  if (parts['BYMONTH'] case final byMonth?) {
    month = int.tryParse(byMonth);
    if (month == null || month < 1 || month > 12) return null;
  }

  final TaskRepeat? base = switch (parts['FREQ']) {
    'DAILY' when nth == null && monthDay == null && month == null =>
      plain.isEmpty
          ? TaskRepeat(every: RepeatEvery.day, interval: interval, start: day)
          : interval == 1
          ? TaskRepeat(
              every: RepeatEvery.week,
              days: plain,
              start: day,
              weekStart: weekStart,
            )
          : null,
    'WEEKLY' when nth == null && monthDay == null && month == null =>
      TaskRepeat(
        every: RepeatEvery.week,
        interval: interval,
        days: plain.isEmpty ? [day.weekday] : plain,
        start: day,
        weekStart: weekStart,
      ),
    'MONTHLY' when month == null && plain.isEmpty && nth == null => TaskRepeat(
      every: RepeatEvery.month,
      interval: interval,
      monthDay: monthDay ?? day.day,
      start: day,
    ),
    'MONTHLY' when month == null && monthDay == null && nth != null =>
      TaskRepeat(
        every: RepeatEvery.month,
        interval: interval,
        nth: nth,
        start: day,
      ),
    'YEARLY' when plain.isEmpty && monthDay == null && nth != null =>
      _yearlyNth(interval, month ?? day.month, nth, day),
    'YEARLY' when plain.isEmpty && nth == null => TaskRepeat(
      every: RepeatEvery.year,
      interval: interval,
      start: _yearDate(month ?? day.month, monthDay ?? day.day, day),
    ),
    _ => null,
  };
  if (base == null) return null;
  if (parts['UNTIL'] case final until?) {
    final m = RegExp(r'^(\d{4})(\d{2})(\d{2})').firstMatch(until);
    final on = m == null
        ? null
        : dayOfKey('${m.group(1)}-${m.group(2)}-${m.group(3)}');
    if (on == null) return null;
    return _ending(base, on: on);
  }
  if (parts['COUNT'] case final count?) {
    final n = int.tryParse(count);
    if (n == null || n < 1) return null;
    return _ending(base, count: n);
  }
  return base;
}

// ---------------------------------------------------------------------------
// Reminders: EventKit's EKRecurrenceRule, as AppleImport.swift sends it.

int _isoOfApple(int day) => day == 1 ? 7 : day - 1;

/// A reminder's repeat, from EventKit's rule as the Apple channel gives it:
/// frequency, interval, weekdays (1 for Sunday) with their week numbers,
/// days of the month, months, set positions, the first weekday and its end.
/// Null for one Kapy Notes can't follow.
TaskRepeat? repeatOfEventKit(Map<String, Object?> rule, DateTime due) {
  final interval = _int(rule['interval']) ?? 1;
  if (!_interval(interval)) return null;
  final day = dateOnlyOf(due);
  List<int> ints(Object? raw) => [
    for (final n in (raw is List ? raw : const [])) ?_int(n),
  ];
  final weekdays = ints(rule['weekdays']);
  final weeks = ints(rule['weekNumbers']);
  final monthDays = ints(rule['monthDays']);
  final months = ints(rule['months']);
  final positions = ints(rule['setPositions']);
  if (weekdays.any((d) => d < 1 || d > 7)) return null;
  final firstWeekday = _int(rule['firstWeekday']) ?? 0;
  final weekStart = firstWeekday >= 1 && firstWeekday <= 7
      ? _isoOfApple(firstWeekday)
      : DateTime.monday;
  final days = [for (final d in weekdays) _isoOfApple(d)];

  MonthWeekday? nth;
  if (days.length == 1 && weeks.length <= 1) {
    final week = weeks.isEmpty ? 0 : weeks.single;
    final place = week != 0
        ? week
        : (positions.length == 1 ? positions.single : 0);
    if (_place(place)) nth = MonthWeekday(place, days.single);
  }
  int? monthDay;
  if (monthDays.length == 1) {
    final n = monthDays.single;
    if (n >= 1 && n <= 31) monthDay = n;
    if (n == -1) monthDay = 31;
  }
  final month = months.length == 1 && months.single >= 1 && months.single <= 12
      ? months.single
      : null;
  final dayOk = monthDays.isEmpty || monthDay != null;
  final monthOk = months.isEmpty || month != null;
  final plainWeeks = weeks.every((n) => n == 0) && positions.isEmpty;

  final TaskRepeat? base = switch (rule['frequency']) {
    'daily' when weekdays.isEmpty && monthDays.isEmpty && months.isEmpty =>
      TaskRepeat(every: RepeatEvery.day, interval: interval, start: day),
    'weekly' when plainWeeks && monthDays.isEmpty && months.isEmpty =>
      TaskRepeat(
        every: RepeatEvery.week,
        interval: interval,
        days: days.isEmpty ? [day.weekday] : days,
        start: day,
        weekStart: weekStart,
      ),
    'monthly'
        when months.isEmpty && weekdays.isEmpty && positions.isEmpty && dayOk =>
      TaskRepeat(
        every: RepeatEvery.month,
        interval: interval,
        monthDay: monthDay ?? day.day,
        start: day,
      ),
    'monthly' when months.isEmpty && monthDays.isEmpty && nth != null =>
      TaskRepeat(
        every: RepeatEvery.month,
        interval: interval,
        nth: nth,
        start: day,
      ),
    'yearly' when weekdays.isEmpty && positions.isEmpty && dayOk && monthOk =>
      TaskRepeat(
        every: RepeatEvery.year,
        interval: interval,
        start: _yearDate(month ?? day.month, monthDay ?? day.day, day),
      ),
    'yearly' when monthDays.isEmpty && month != null && nth != null =>
      _yearlyNth(interval, month, nth, day),
    _ => null,
  };
  if (base == null) return null;
  final end = rule['end'];
  if (end is Map) {
    final on = end['date'] is String
        ? DateTime.tryParse(end['date'] as String)?.toLocal()
        : null;
    if (on != null) return _ending(base, on: on);
    final count = _int(end['count']);
    if (count != null) return _ending(base, count: count);
  }
  return base;
}

// ---------------------------------------------------------------------------
// Todoist: the words of a task's date, such as "every monday".

const _wordDays = {
  'mon': 1,
  'monday': 1,
  'mondays': 1,
  'tue': 2,
  'tues': 2,
  'tuesday': 2,
  'tuesdays': 2,
  'wed': 3,
  'weds': 3,
  'wednesday': 3,
  'wednesdays': 3,
  'thu': 4,
  'thur': 4,
  'thurs': 4,
  'thursday': 4,
  'thursdays': 4,
  'fri': 5,
  'friday': 5,
  'fridays': 5,
  'sat': 6,
  'saturday': 6,
  'saturdays': 6,
  'sun': 7,
  'sunday': 7,
  'sundays': 7,
};

const _wordPlaces = {
  'first': 1,
  '1st': 1,
  'second': 2,
  '2nd': 2,
  'third': 3,
  '3rd': 3,
  'fourth': 4,
  '4th': 4,
  'last': -1,
};

const _wordMonths = [
  'january',
  'february',
  'march',
  'april',
  'may',
  'june',
  'july',
  'august',
  'september',
  'october',
  'november',
  'december',
];

int? _wordMonth(String word) {
  if (word.length < 3) return null;
  final i = _wordMonths.indexWhere((m) => m.startsWith(word));
  return i < 0 ? null : i + 1;
}

final RegExp _counted = RegExp(r'^(\d{1,2}) (day|week|month|year)s?$');
final RegExp _ordinalDay = RegExp(
  r'^(?:month on the )?(\d{1,2})(?:st|nd|rd|th)(?: day)?(?: of the month)?$',
);
final RegExp _placeDay = RegExp(
  r'^(first|second|third|fourth|last|1st|2nd|3rd|4th) ([a-z]+)$',
);
final RegExp _monthThenDay = RegExp(
  r'^([a-z]{3,9})\.? (\d{1,2})(?:st|nd|rd|th)?$',
);
final RegExp _dayThenMonth = RegExp(
  r'^(\d{1,2})(?:st|nd|rd|th)? (?:of )?([a-z]{3,9})\.?$',
);

/// A repeat said in English, as Todoist keeps it in a task's date ("every
/// monday", "every 2 weeks", "every 15th", "every last friday", "every jan
/// 1", "daily"), with any time already taken off, and its first date on or
/// after [today]. Null for anything else: "every!" (counted from when it was
/// done), hours, starts and ends.
({TaskRepeat rule, DateTime first})? repeatOfWords(
  String text,
  DateTime today,
) {
  final from = dateOnlyOf(today);
  var words = text.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  words = switch (words) {
    'daily' => 'every day',
    'weekly' => 'every week',
    'monthly' => 'every month',
    'yearly' || 'annually' => 'every year',
    'weekdays' || 'workdays' => 'every weekday',
    _ => words,
  };
  final lead = RegExp(r'^(?:every|each) ').firstMatch(words);
  if (lead == null) return null;
  var rest = words.substring(lead.end).trim();
  var interval = 1;
  if (rest.startsWith('other ')) {
    interval = 2;
    rest = rest.substring(6);
  }
  final counted = _counted.firstMatch(rest);
  if (counted != null && interval == 1) {
    interval = int.parse(counted.group(1)!);
    rest = counted.group(2)!;
  }
  if (!_interval(interval)) return null;

  TaskRepeat? rule = switch (rest) {
    'day' => TaskRepeat(
      every: RepeatEvery.day,
      interval: interval,
      start: from,
    ),
    'week' => TaskRepeat(
      every: RepeatEvery.week,
      interval: interval,
      days: [from.weekday],
      start: from,
    ),
    'month' => TaskRepeat(
      every: RepeatEvery.month,
      interval: interval,
      monthDay: from.day,
      start: from,
    ),
    'year' => TaskRepeat(
      every: RepeatEvery.year,
      interval: interval,
      start: from,
    ),
    'weekday' || 'workday' || 'work day' when interval == 1 => TaskRepeat(
      every: RepeatEvery.week,
      days: TaskRepeat.workdays,
      start: from,
    ),
    'weekend' || 'weekend day' when interval == 1 => TaskRepeat(
      every: RepeatEvery.week,
      days: const [6, 7],
      start: from,
    ),
    'last day' ||
    'last day of the month' ||
    'month on the last day' => TaskRepeat(
      every: RepeatEvery.month,
      interval: interval,
      monthDay: 31,
      start: from,
    ),
    _ => null,
  };
  if (rule == null) {
    final days = <int>[];
    for (final token in rest.split(RegExp(r'\s*(?:,|&|/| and )\s*'))) {
      final day = _wordDays[token.trim()];
      if (day == null) {
        days.clear();
        break;
      }
      days.add(day);
    }
    if (days.isNotEmpty) {
      rule = TaskRepeat(
        every: RepeatEvery.week,
        interval: interval,
        days: days,
        start: from,
      );
    }
  }
  if (rule == null) {
    final ordinal = _ordinalDay.firstMatch(rest);
    final n = ordinal == null ? null : int.parse(ordinal.group(1)!);
    if (n != null && n >= 1 && n <= 31) {
      rule = TaskRepeat(
        every: RepeatEvery.month,
        interval: interval,
        monthDay: n,
        start: from,
      );
    }
  }
  if (rule == null) {
    final place = _placeDay.firstMatch(rest);
    final week = place == null ? null : _wordPlaces[place.group(1)];
    final day = place == null ? null : _wordDays[place.group(2)];
    if (week != null && day != null) {
      rule = TaskRepeat(
        every: RepeatEvery.month,
        interval: interval,
        nth: MonthWeekday(week, day),
        start: from,
      );
    }
  }
  if (rule == null) {
    final a = _monthThenDay.firstMatch(rest);
    final b = _dayThenMonth.firstMatch(rest);
    final month = _wordMonth(a?.group(1) ?? b?.group(2) ?? '');
    final day = int.tryParse(a?.group(2) ?? b?.group(1) ?? '');
    if (month != null &&
        day != null &&
        day >= 1 &&
        day <= _daysIn(2024, month)) {
      rule = TaskRepeat(
        every: RepeatEvery.year,
        interval: interval,
        start: _yearDate(month, day, from),
      );
    }
  }
  if (rule == null) return null;
  final first = rule.onOrAfter(rule.start);
  if (first == null) return null;
  return (rule: rule.copyWith(start: first), first: first);
}
