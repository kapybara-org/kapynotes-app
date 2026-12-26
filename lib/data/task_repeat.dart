import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'note_days.dart';

/// How often a [TaskRepeat] comes round.
enum RepeatEvery { day, week, month, year }

/// The nth weekday of a month: [week] 1 to 4, or -1 for the last.
@immutable
class MonthWeekday {
  const MonthWeekday(this.week, this.weekday);

  final int week;

  /// ISO weekday, 1 = Monday.
  final int weekday;

  Map<String, Object?> toJson() => {'week': week, 'weekday': weekday};

  @override
  bool operator ==(Object other) =>
      other is MonthWeekday && other.week == week && other.weekday == weekday;

  @override
  int get hashCode => Object.hash(week, weekday);
}

/// How a task repeats: the series, while the task's time is its next date.
/// Dates are calendar days in the person's own time, never instants, so a
/// flight or a clock change never moves one. Mirrors `TaskRepeat` in
/// packages/contract.
@immutable
class TaskRepeat {
  TaskRepeat({
    required this.every,
    this.interval = 1,
    List<int>? days,
    this.monthDay,
    this.nth,
    required DateTime start,
    this.weekStart = DateTime.monday,
    DateTime? endsOn,
    this.endsAfter,
    this.extra = const {},
  }) : days = days == null ? null : (days.toSet().toList()..sort()),
       start = dateOnlyOf(start),
       endsOn = endsOn == null ? null : dateOnlyOf(endsOn);

  final RepeatEvery every;

  /// 1 to [maxInterval].
  final int interval;

  /// ISO weekdays, for [RepeatEvery.week] only.
  final List<int>? days;

  /// A day of the month, 1 to 31, the month's last where it has fewer; or
  /// [nth]. For [RepeatEvery.month] only, one of the two.
  final int? monthDay;
  final MonthWeekday? nth;

  /// The first date, and where the count starts.
  final DateTime start;

  /// The region's first weekday when the rule was made, so every device
  /// counts "every 2 weeks" on the same weeks.
  final int weekStart;

  /// The last day a date may fall on, or how many dates there are, counted
  /// from [start]. Neither: it never ends.
  final DateTime? endsOn;
  final int? endsAfter;

  /// Fields a later build wrote, kept and written back.
  final Map<String, Object?> extra;

  static const int maxInterval = 99;
  static const int maxAfter = 999;

  /// Monday to Friday.
  static const List<int> workdays = [1, 2, 3, 4, 5];

  // -------------------------------------------------------------------------
  // The presets When offers, named after the day picked.

  factory TaskRepeat.daily(DateTime start) =>
      TaskRepeat(every: RepeatEvery.day, start: start);

  factory TaskRepeat.weekdays(DateTime start, {int weekStart = 1}) =>
      TaskRepeat(
        every: RepeatEvery.week,
        days: workdays,
        start: start,
        weekStart: weekStart,
      );

  factory TaskRepeat.weekly(DateTime start, {int weekStart = 1}) => TaskRepeat(
    every: RepeatEvery.week,
    days: [start.weekday],
    start: start,
    weekStart: weekStart,
  );

  factory TaskRepeat.monthly(DateTime start) =>
      TaskRepeat(every: RepeatEvery.month, monthDay: start.day, start: start);

  factory TaskRepeat.yearly(DateTime start) =>
      TaskRepeat(every: RepeatEvery.year, start: start);

  TaskRepeat copyWith({
    RepeatEvery? every,
    int? interval,
    List<int>? days,
    int? monthDay,
    MonthWeekday? nth,
    DateTime? start,
    int? weekStart,
    DateTime? endsOn,
    int? endsAfter,
    bool clearEnds = false,
    bool clearMonth = false,
  }) {
    final kind = every ?? this.every;
    return TaskRepeat(
      every: kind,
      interval: interval ?? this.interval,
      days: kind == RepeatEvery.week ? (days ?? this.days) : null,
      monthDay: kind != RepeatEvery.month
          ? null
          : clearMonth
          ? monthDay
          : (monthDay ?? (nth == null ? this.monthDay : null)),
      nth: kind != RepeatEvery.month
          ? null
          : clearMonth
          ? nth
          : (nth ?? (monthDay == null ? this.nth : null)),
      start: start ?? this.start,
      weekStart: weekStart ?? this.weekStart,
      endsOn: clearEnds
          ? endsOn
          : (endsOn ?? (endsAfter == null ? this.endsOn : null)),
      endsAfter: clearEnds
          ? endsAfter
          : (endsAfter ?? (endsOn == null ? this.endsAfter : null)),
      extra: extra,
    );
  }

  // -------------------------------------------------------------------------
  // Dates

  /// Whether a date falls on [day], before any end.
  bool _matches(DateTime day) {
    if (day.isBefore(start)) return false;
    switch (every) {
      case RepeatEvery.day:
        return _daysBetween(start, day) % interval == 0;
      case RepeatEvery.week:
        if (!days!.contains(day.weekday)) return false;
        final weeks =
            _daysBetween(_weekOf(start), _weekOf(day)) ~/ DateTime.daysPerWeek;
        return weeks % interval == 0;
      case RepeatEvery.month:
        final months = (day.year - start.year) * 12 + (day.month - start.month);
        if (months % interval != 0) return false;
        return _sameDay(_inMonth(day.year, day.month), day);
      case RepeatEvery.year:
        final years = day.year - start.year;
        if (years % interval != 0 || day.month != start.month) return false;
        return day.day == math.min(start.day, _daysIn(day.year, day.month));
    }
  }

  /// The day a monthly rule falls on in [month] of [year].
  DateTime _inMonth(int year, int month) {
    final n = nth;
    if (n == null) {
      return DateTime(year, month, math.min(monthDay!, _daysIn(year, month)));
    }
    if (n.week == -1) {
      final last = DateTime(year, month, _daysIn(year, month));
      return DateTime(year, month, last.day - (last.weekday - n.weekday) % 7);
    }
    final first = DateTime(year, month);
    return DateTime(
      year,
      month,
      1 + (n.weekday - first.weekday) % 7 + 7 * (n.week - 1),
    );
  }

  DateTime _weekOf(DateTime day) =>
      DateTime(day.year, day.month, day.day - (day.weekday - weekStart) % 7);

  /// The first date strictly after [day], ignoring the end; null only when
  /// none comes within the search's reach, which a valid rule never hits.
  DateTime? _nextIgnoringEnd(DateTime day) {
    var from = dateOnlyOf(day).add(const Duration(days: 1));
    from = DateTime(from.year, from.month, from.day);
    if (from.isBefore(start)) from = start;
    switch (every) {
      case RepeatEvery.day:
        final gap = _daysBetween(start, from) % interval;
        return gap == 0 ? from : _plusDays(from, interval - gap);
      case RepeatEvery.week:
        for (var i = 0; i <= 7 * interval; i++) {
          final d = _plusDays(from, i);
          if (_matches(d)) return d;
        }
        return null;
      case RepeatEvery.month:
        for (var i = 0; i <= interval + 1; i++) {
          final m = DateTime(from.year, from.month + i);
          final months = (m.year - start.year) * 12 + (m.month - start.month);
          if (months % interval != 0) continue;
          final d = _inMonth(m.year, m.month);
          if (!d.isBefore(from)) return d;
        }
        return null;
      case RepeatEvery.year:
        for (var i = 0; i <= interval + 1; i++) {
          final year = from.year + i;
          if ((year - start.year) % interval != 0) continue;
          final d = DateTime(
            year,
            start.month,
            math.min(start.day, _daysIn(year, start.month)),
          );
          if (!d.isBefore(from)) return d;
        }
        return null;
    }
  }

  /// The last date there is, for a rule that ends; null for one that never
  /// does.
  late final DateTime? lastDate = () {
    if (endsOn != null) return endsOn;
    final count = endsAfter;
    if (count == null) return null;
    var d = _matches(start) ? start : _nextIgnoringEnd(start);
    for (var i = 1; i < count && d != null; i++) {
      d = _nextIgnoringEnd(d);
    }
    return d;
  }();

  /// The first date strictly after [day], or null once there's none left.
  DateTime? nextAfter(DateTime day) {
    final d = _nextIgnoringEnd(day);
    final last = lastDate;
    if (d == null || (last != null && d.isAfter(last))) return null;
    return d;
  }

  /// The first date on or after [day], or null once there's none left.
  DateTime? onOrAfter(DateTime day) =>
      nextAfter(dateOnlyOf(day).subtract(const Duration(days: 1)));

  /// Whether a date falls on [day].
  bool fallsOn(DateTime day) {
    final d = dateOnlyOf(day);
    final last = lastDate;
    return _matches(d) && (last == null || !d.isAfter(last));
  }

  /// Every date from [from] to [to], both included, at most [limit].
  List<DateTime> between(DateTime from, DateTime to, {int limit = 400}) {
    final out = <DateTime>[];
    var d = onOrAfter(from);
    final end = dateOnlyOf(to);
    while (d != null && !d.isAfter(end) && out.length < limit) {
      out.add(d);
      d = nextAfter(d);
    }
    return out;
  }

  /// How many dates fall before [day], for "after n times" when the count
  /// starts again from a new day.
  int datesBefore(DateTime day) {
    var n = 0;
    var d = onOrAfter(start);
    final end = dateOnlyOf(day);
    while (d != null && d.isBefore(end) && n < maxAfter) {
      n++;
      d = _nextIgnoringEnd(d);
    }
    return n;
  }

  /// The same rule counting from [day] instead: When's day changed, so the
  /// series starts again there. Presets tied to a day follow it; an
  /// "after n times" end keeps only the dates still to come.
  TaskRepeat startingOn(DateTime day, {bool follow = false}) {
    final d = dateOnlyOf(day);
    final after = endsAfter == null
        ? null
        : math.max(1, endsAfter! - datesBefore(d));
    return TaskRepeat(
      every: every,
      interval: interval,
      days: follow && every == RepeatEvery.week && days!.length == 1
          ? [d.weekday]
          : days,
      monthDay: follow && monthDay != null ? d.day : monthDay,
      nth: nth,
      start: d,
      weekStart: weekStart,
      endsOn: endsOn,
      endsAfter: after,
      extra: extra,
    );
  }

  // -------------------------------------------------------------------------
  // Words

  static const _names = [
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
    'Sunday',
  ];

  static const _months = [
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

  /// A weekday's name: "Thursday".
  static String weekdayName(int weekday) => _names[weekday - 1];

  static String _ordinal(int n) {
    final tens = n % 100;
    if (tens >= 11 && tens <= 13) return '${n}th';
    return switch (n % 10) {
      1 => '${n}st',
      2 => '${n}nd',
      3 => '${n}rd',
      _ => '${n}th',
    };
  }

  static String _list(List<String> words) => words.length == 1
      ? words.single
      : '${words.sublist(0, words.length - 1).join(', ')} and ${words.last}';

  static const _nthWords = {
    1: 'first',
    2: 'second',
    3: 'third',
    4: 'fourth',
    -1: 'last',
  };

  /// [days] in the region's week order, from [weekStart].
  List<int> get _orderedDays => [
    for (var i = 0; i < 7; i++)
      if (days!.contains((weekStart - 1 + i) % 7 + 1))
        (weekStart - 1 + i) % 7 + 1,
  ];

  bool get _isWeekdays =>
      every == RepeatEvery.week && interval == 1 && listEquals(days, workdays);

  /// The rule in a few words, as a list or a button shows it: "Every day",
  /// "Every weekday", "Every Thursday", "Every 2 weeks on Monday and
  /// Thursday", "Every month on the 10th", "Every year on 10 December".
  String get short {
    final n = interval;
    switch (every) {
      case RepeatEvery.day:
        return n == 1 ? 'Every day' : 'Every $n days';
      case RepeatEvery.week:
        if (_isWeekdays) return 'Every weekday';
        final names = _list([for (final d in _orderedDays) _names[d - 1]]);
        return n == 1 ? 'Every $names' : 'Every $n weeks on $names';
      case RepeatEvery.month:
        final on = nth != null
            ? 'the ${_nthWords[nth!.week]} ${_names[nth!.weekday - 1]}'
            : 'the ${_ordinal(monthDay!)}';
        return n == 1 ? 'Every month on $on' : 'Every $n months on $on';
      case RepeatEvery.year:
        final on = '${start.day} ${_months[start.month - 1]}';
        return n == 1 ? 'Every year on $on' : 'Every $n years on $on';
    }
  }

  /// [short] with its end: "Every 2 weeks on Monday and Thursday, 6 times",
  /// "Every day, until 31 December".
  String get summary {
    final until = endsOn;
    if (endsAfter != null) {
      return '$short, ${endsAfter == 1 ? 'once' : '$endsAfter times'}';
    }
    if (until != null) {
      return '$short, until ${until.day} ${_months[until.month - 1]}'
          '${until.year != start.year ? ' ${until.year}' : ''}';
    }
    return short;
  }

  /// The words for a phone's button, mid-sentence: "every Thursday", "every
  /// weekday", "every 2 weeks on Monday and Thursday".
  String get midSentence => 'e${short.substring(1)}';

  // -------------------------------------------------------------------------
  // The record

  Map<String, Object?> toJson() => {
    ...extra,
    'every': every.name,
    'interval': interval,
    if (every == RepeatEvery.week) 'days': days,
    if (monthDay != null) 'monthDay': monthDay,
    if (nth != null) 'nth': nth!.toJson(),
    'start': dayKey(start),
    'weekStart': weekStart,
    if (endsOn != null) 'ends': {'on': dayKey(endsOn!)},
    if (endsAfter != null) 'ends': {'after': endsAfter},
  };

  static const _known = {
    'every',
    'interval',
    'days',
    'monthDay',
    'nth',
    'start',
    'weekStart',
    'ends',
  };

  static bool _isDay(Object? n) => n is int && n >= 1 && n <= 7;

  /// Null for anything this build can't read as a rule, so a later build's
  /// kind of repeat reads as none here and is kept as it came.
  static TaskRepeat? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final every = switch (raw['every']) {
      'day' => RepeatEvery.day,
      'week' => RepeatEvery.week,
      'month' => RepeatEvery.month,
      'year' => RepeatEvery.year,
      _ => null,
    };
    final interval = raw['interval'];
    final start = raw['start'] is String
        ? dayOfKey(raw['start'] as String)
        : null;
    final weekStart = raw['weekStart'];
    if (every == null ||
        interval is! int ||
        interval < 1 ||
        interval > maxInterval ||
        start == null ||
        !_isDay(weekStart)) {
      return null;
    }
    List<int>? days;
    final rawDays = raw['days'];
    if (every == RepeatEvery.week) {
      if (rawDays is! List || rawDays.isEmpty || !rawDays.every(_isDay)) {
        return null;
      }
      days = rawDays.cast<int>();
    } else if (rawDays != null) {
      return null;
    }
    int? monthDay;
    MonthWeekday? nth;
    final rawMonthDay = raw['monthDay'];
    final rawNth = raw['nth'];
    if (every == RepeatEvery.month) {
      if (rawMonthDay is int &&
          rawMonthDay >= 1 &&
          rawMonthDay <= 31 &&
          rawNth == null) {
        monthDay = rawMonthDay;
      } else if (rawMonthDay == null && rawNth is Map) {
        final week = rawNth['week'];
        final weekday = rawNth['weekday'];
        if (week is! int ||
            !(week == -1 || (week >= 1 && week <= 4)) ||
            !_isDay(weekday)) {
          return null;
        }
        nth = MonthWeekday(week, weekday as int);
      } else {
        return null;
      }
    } else if (rawMonthDay != null || rawNth != null) {
      return null;
    }
    DateTime? endsOn;
    int? endsAfter;
    final ends = raw['ends'];
    if (ends != null) {
      if (ends is! Map) return null;
      final on = ends['on'];
      final after = ends['after'];
      if (on is String && after == null) {
        endsOn = dayOfKey(on);
        if (endsOn == null) return null;
      } else if (after is int &&
          on == null &&
          after >= 1 &&
          after <= maxAfter) {
        endsAfter = after;
      } else {
        return null;
      }
    }
    return TaskRepeat(
      every: every,
      interval: interval,
      days: days,
      monthDay: monthDay,
      nth: nth,
      start: start,
      weekStart: weekStart as int,
      endsOn: endsOn,
      endsAfter: endsAfter,
      extra: {
        for (final entry in raw.entries)
          if (entry.key is String && !_known.contains(entry.key))
            entry.key as String: entry.value,
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TaskRepeat && _jsonEqual(other.toJson(), toJson());

  @override
  int get hashCode => Object.hash(every, interval, dayKey(start), weekStart);
}

bool _jsonEqual(Object? a, Object? b) {
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final k in a.keys) {
      if (!b.containsKey(k) || !_jsonEqual(a[k], b[k])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_jsonEqual(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

/// Midnight of [day], local.
DateTime dateOnlyOf(DateTime day) => DateTime(day.year, day.month, day.day);

DateTime _plusDays(DateTime day, int n) =>
    DateTime(day.year, day.month, day.day + n);

int _daysBetween(DateTime a, DateTime b) => DateTime.utc(
  b.year,
  b.month,
  b.day,
).difference(DateTime.utc(a.year, a.month, a.day)).inDays;

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

int _daysIn(int year, int month) => DateTime(year, month + 1, 0).day;

// ---------------------------------------------------------------------------
// Ticks

/// The most ticks a task keeps: the newest days. Mirrors `TASK_TICKS_MAX`.
const int taskTicksMax = 30;

/// A repeating task's ticks: each day it was ticked for, with when, and a
/// negative moment for a tick undone. Mirrors `TaskPayload.ticks`.
typedef TaskTicks = Map<String, int>;

/// [ticks] cut to the newest [taskTicksMax] days.
TaskTicks capTicks(TaskTicks ticks) {
  if (ticks.length <= taskTicksMax) return ticks;
  final keys = ticks.keys.toList()..sort();
  return {
    for (final k in keys.sublist(keys.length - taskTicksMax)) k: ticks[k]!,
  };
}

/// Both sides' ticks, day by day, the later moment winning whatever its
/// sign: the same whichever side merges.
TaskTicks mergeTicks(TaskTicks a, TaskTicks b) {
  final out = <String, int>{...a};
  b.forEach((day, at) {
    final mine = out[day];
    if (mine == null ||
        at.abs() > mine.abs() ||
        (at.abs() == mine.abs() && at > mine)) {
      out[day] = at;
    }
  });
  return capTicks(out);
}

/// The days ticked and not undone, oldest first.
List<DateTime> takenDays(TaskTicks ticks) => [
  for (final key in (ticks.keys.toList()..sort()))
    if (ticks[key]! > 0) ?dayOfKey(key),
];

/// Ticks as a payload holds them, or null when it holds none this build can
/// read.
TaskTicks? ticksOf(Object? raw) {
  if (raw is! Map) return null;
  final out = <String, int>{};
  for (final entry in raw.entries) {
    final key = entry.key;
    final at = entry.value;
    if (key is! String || dayOfKey(key) == null || at is! int || at == 0) {
      return null;
    }
    out[key] = at;
  }
  return capTicks(out);
}

/// "Mon 14 Dec": a repeating task's date, as its toasts and Kapy AI name it.
String firstOnLabel(DateTime day) =>
    '${TaskRepeat.weekdayName(day.weekday).substring(0, 3)} ${day.day} '
    '${const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][day.month - 1]}';
