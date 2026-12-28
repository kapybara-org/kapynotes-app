/// A stretch of days a question asks about, whose notes are found by the day
/// a note sits on and by when it was written or changed.
class AskedSpan {
  const AskedSpan(this.from, this.to, this.label);

  /// Midnight of the first day, local.
  final DateTime from;

  /// Midnight after the last day, local.
  final DateTime to;

  /// How the answer names it: "this week", "November 2026", "3 Dec".
  final String label;

  /// Whether [time] falls in it.
  bool holds(DateTime time) => !time.isBefore(from) && time.isBefore(to);

  @override
  bool operator ==(Object other) =>
      other is AskedSpan &&
      other.from == from &&
      other.to == to &&
      other.label == label;

  @override
  int get hashCode => Object.hash(from, to, label);

  @override
  String toString() => 'AskedSpan($label: $from – $to)';
}

/// The days [question] asks about, read with [now] as the moment it was
/// asked and weeks starting on [firstWeekday], or null when it names none:
///
/// - since a weekday or a date ("since Monday", "सोमवार से");
/// - a date ("3 Dec", "December 3rd", "2026-12-03");
/// - the last so many days, weeks or months ("the last ten days", "past 2
///   weeks", "pichhle 10 din");
/// - a month by name, in English or Hindi, the latest one that has begun
///   unless a year is given ("in October", "Nov 2025", "नवंबर में");
/// - this, last and next week, month and year, in English, Hinglish and
///   Hindi ("is hafte", "pichhle mahine", "इस साल");
/// - today, tonight, yesterday, last night and tomorrow, "aaj" and "आज",
///   and "kal" and "कल", which are yesterday or tomorrow, so both;
/// - a weekday after "on" or before "ko": the coming one, today included,
///   unless the question is put in the past ("did", "was", "kiya"); after
///   "last", the latest one.
///
/// When it names more than one, the first in this order wins.
AskedSpan? askedSpan(
  String question,
  DateTime now, {
  int firstWeekday = DateTime.monday,
}) {
  final words = question.toLowerCase().replaceAll('’', "'");
  final today = DateTime(now.year, now.month, now.day);
  DateTime day(int back) => DateTime(today.year, today.month, today.day - back);
  final tomorrow = day(-1);
  AskedSpan oneDay(DateTime on, String label) =>
      AskedSpan(on, DateTime(on.year, on.month, on.day + 1), label);

  for (final pattern in [_since, _sinceAfter]) {
    if (pattern.firstMatch(words) case final match?) {
      final start = _dayNamed(match.namedGroup('what')!, today);
      if (start != null && !start.isAfter(today)) {
        return AskedSpan(start, tomorrow, 'since ${_dayLabel(start, today)}');
      }
    }
  }
  if (_date(words, today) case final on?) {
    return oneDay(on, _dayLabel(on, today));
  }
  if (_lastSo.firstMatch(words) case final match?) {
    final count = _count(match.namedGroup('n')!);
    final unit = _unitOf(match.namedGroup('unit')!);
    if (count != null && count > 0 && count <= 400) {
      final (days, name) = switch (unit) {
        _Unit.week => (count * 7, 'week'),
        _Unit.month => (count * 30, 'month'),
        _Unit.day => (count, 'day'),
      };
      return AskedSpan(
        day(days - 1),
        tomorrow,
        count == 1 ? 'the last $name' : 'the last $count ${name}s',
      );
    }
  }
  if (_month(words, today) case final month?) {
    return AskedSpan(
      month,
      DateTime(month.year, month.month + 1),
      '${_monthNames[month.month - 1]} ${month.year}',
    );
  }
  final weekStart = day((today.weekday - firstWeekday) % 7);
  DateTime week(int weeks) =>
      DateTime(weekStart.year, weekStart.month, weekStart.day + 7 * weeks);
  for (final (pattern, span) in <(RegExp, AskedSpan Function())>[
    (_thisWeek, () => AskedSpan(weekStart, week(1), 'this week')),
    (_lastWeek, () => AskedSpan(week(-1), weekStart, 'last week')),
    (_nextWeek, () => AskedSpan(week(1), week(2), 'next week')),
    (_pastWeek, () => AskedSpan(day(6), tomorrow, 'the last week')),
    (
      _thisMonth,
      () => AskedSpan(
        DateTime(today.year, today.month),
        DateTime(today.year, today.month + 1),
        'this month',
      ),
    ),
    (
      _lastMonth,
      () => AskedSpan(
        DateTime(today.year, today.month - 1),
        DateTime(today.year, today.month),
        'last month',
      ),
    ),
    (
      _nextMonth,
      () => AskedSpan(
        DateTime(today.year, today.month + 1),
        DateTime(today.year, today.month + 2),
        'next month',
      ),
    ),
    (_pastMonth, () => AskedSpan(day(29), tomorrow, 'the last month')),
    (_thisYear, () => AskedSpan(DateTime(today.year), tomorrow, 'this year')),
    (
      _lastYear,
      () => AskedSpan(
        DateTime(today.year - 1),
        DateTime(today.year),
        'last year',
      ),
    ),
    (_yesterday, () => oneDay(day(1), 'yesterday')),
    (_kal, () => AskedSpan(day(1), day(-2), 'yesterday and tomorrow')),
    (_today, () => oneDay(today, 'today')),
    (_tomorrow, () => oneDay(tomorrow, 'tomorrow')),
  ]) {
    if (pattern.hasMatch(words)) return span();
  }
  if (_onWeekday.firstMatch(words) case final match?) {
    final named = match.namedGroup('what') ?? match.namedGroup('ko');
    final past = match.namedGroup('last') != null || _pastTense.hasMatch(words);
    final on = named == null
        ? null
        : past
        ? _dayNamed(named, today)
        : _comingDay(named, today);
    if (on != null) return oneDay(on, _dayLabel(on, today));
  }
  return null;
}

RegExp _words(String pattern) => RegExp(
  '(?<![\\p{L}\\p{M}\\p{N}])(?:$pattern)(?![\\p{L}\\p{M}\\p{N}])',
  caseSensitive: false,
  unicode: true,
);

const _hafta = 'haft[ae]|hafton|हफ़्ते|हफ्ते|हफ़्ता|हफ्ता|सप्ताह';
const _mahina = 'mahine|mahina|महीने|महीना|माह';
const _saal = 'saal|sal|साल|वर्ष';
const _this = 'is|iss|इस';
const _last = 'pichh?l[ae]|पिछले|पिछला|गए|गये';
const _next = 'agl[ae]|अगले|अगला';

final _thisWeek = _words('this week|(?:$_this) (?:$_hafta|week)');
final _lastWeek = _words(
  'last week|previous week|the week before|(?:$_last) (?:$_hafta|week)',
);
final _nextWeek = _words('next week|coming week|(?:$_next) (?:$_hafta|week)');
final _pastWeek = _words('past week|past seven days');
final _thisMonth = _words('this month|(?:$_this) (?:$_mahina|month)');
final _lastMonth = _words(
  'last month|previous month|(?:$_last) (?:$_mahina|month)',
);
final _nextMonth = _words('next month|(?:$_next) (?:$_mahina|month)');
final _pastMonth = _words('past month|past thirty days');
final _thisYear = _words('this year|(?:$_this) (?:$_saal|year)');
final _lastYear = _words('last year|previous year|(?:$_last) (?:$_saal|year)');
final _yesterday = _words('yesterday|last night');
final _kal = _words('kal|कल');
final _today = _words(
  'today|tonight|this morning|this afternoon|this evening|aaj|आज',
);
final _tomorrow = _words('tomorrow');

const _weekdays = [
  ['monday', 'mon', 'somvar', 'somwar', 'सोमवार'],
  ['tuesday', 'tue', 'tues', 'mangalvar', 'mangalwar', 'मंगलवार'],
  ['wednesday', 'wed', 'budhvar', 'budhwar', 'बुधवार'],
  ['thursday', 'thu', 'thurs', 'guruvar', 'guruwar', 'गुरुवार', 'वीरवार'],
  ['friday', 'fri', 'shukravar', 'shukrawar', 'शुक्रवार'],
  ['saturday', 'sat', 'shanivar', 'shaniwar', 'शनिवार'],
  ['sunday', 'sun', 'ravivar', 'raviwar', 'रविवार', 'इतवार'],
];

const _months = [
  ['january', 'jan', 'जनवरी'],
  ['february', 'feb', 'फ़रवरी', 'फरवरी'],
  ['march', 'mar', 'मार्च'],
  ['april', 'apr', 'अप्रैल'],
  ['may', 'मई'],
  ['june', 'jun', 'जून'],
  ['july', 'jul', 'जुलाई'],
  ['august', 'aug', 'अगस्त'],
  ['september', 'sept', 'sep', 'सितंबर', 'सितम्बर'],
  ['october', 'oct', 'अक्टूबर', 'अक्तूबर'],
  ['november', 'nov', 'नवंबर', 'नवम्बर'],
  ['december', 'dec', 'दिसंबर', 'दिसम्बर'],
];

const _monthNames = [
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

final String _weekdayWords = [
  for (final names in _weekdays) ...names,
].join('|');
final String _monthWords = [for (final names in _months) ...names].join('|');
final String _dayAndMonth =
    '\\d{1,2}(?:st|nd|rd|th)? (?:of )?(?:$_monthWords)|'
    '(?:$_monthWords) \\d{1,2}(?:st|nd|rd|th)?';

final _since = _words(
  'since (?:last |this )?(?<what>$_weekdayWords|$_dayAndMonth)',
);
final _sinceAfter = _words('(?<what>$_weekdayWords|$_dayAndMonth) (?:se|से)');
final _onWeekday = _words(
  '(?:on|(?<last>last|this past|pichhle|पिछले)) (?<what>$_weekdayWords)|'
  '(?<ko>$_weekdayWords) (?:ko|को)',
);

/// Words that put a question in the past: "What did I do on Friday?" is the
/// Friday gone, "What do I have on Friday?" the one coming.
final _pastTense = _words(
  'did|was|were|had|went|happened|wrote|written|met|said|decided|'
  'discussed|kiya|kiye|kiyaa|tha|thi|hua|hui|hue|gaya|gayi|likha|किया|किए|'
  'था|थी|थे|हुआ|हुई|गया|गई|लिखा',
);

const _numberWords = {
  'one': 1,
  'two': 2,
  'three': 3,
  'four': 4,
  'five': 5,
  'six': 6,
  'seven': 7,
  'eight': 8,
  'nine': 9,
  'ten': 10,
  'eleven': 11,
  'twelve': 12,
  'fourteen': 14,
  'fifteen': 15,
  'twenty': 20,
  'thirty': 30,
  'do': 2,
  'teen': 3,
  'char': 4,
  'paanch': 5,
  'panch': 5,
  'saat': 7,
  'das': 10,
  'pandrah': 15,
  'bees': 20,
  'tees': 30,
  'दो': 2,
  'तीन': 3,
  'चार': 4,
  'पांच': 5,
  'पाँच': 5,
  'सात': 7,
  'दस': 10,
  'पंद्रह': 15,
  'बीस': 20,
  'तीस': 30,
};

final _lastSo = _words(
  '(?:the )?(?:last|past|previous|pichh?l[ae]|पिछले) '
  '(?<n>\\d{1,3}|a couple of|couple of|a few|few|${_numberWords.keys.join('|')}) '
  '(?<unit>days?|weeks?|months?|din|dino|dinon|दिन|दिनों|$_hafta|$_mahina)',
);

enum _Unit { day, week, month }

_Unit _unitOf(String word) =>
    word.startsWith('week') || RegExp('^(?:$_hafta)\$').hasMatch(word)
    ? _Unit.week
    : word.startsWith('month') || RegExp('^(?:$_mahina)\$').hasMatch(word)
    ? _Unit.month
    : _Unit.day;

int? _count(String text) => switch (text) {
  'a couple of' || 'couple of' => 2,
  'a few' || 'few' => 3,
  _ => int.tryParse(text) ?? _numberWords[text],
};

int? _monthOf(String word) {
  for (final (i, names) in _months.indexed) {
    if (names.contains(word)) return i + 1;
  }
  return null;
}

int? _weekdayOf(String word) {
  for (final (i, names) in _weekdays.indexed) {
    if (names.contains(word)) return i + 1;
  }
  return null;
}

/// The weekday [what] names, the coming one, today included; or the date
/// it names.
DateTime? _comingDay(String what, DateTime today) {
  if (_weekdayOf(what.trim()) case final weekday?) {
    return DateTime(
      today.year,
      today.month,
      today.day + (weekday - today.weekday) % 7,
    );
  }
  return _date(what, today);
}

/// A weekday (the latest one, today included) or a date that [what] names.
DateTime? _dayNamed(String what, DateTime today) {
  if (_weekdayOf(what.trim()) case final weekday?) {
    return DateTime(
      today.year,
      today.month,
      today.day - (today.weekday - weekday) % 7,
    );
  }
  return _date(what, today);
}

final _iso = RegExp(r'\b(\d{4})-(\d{2})-(\d{2})\b');
final _dayMonth = _words(
  '(?<d>\\d{1,2})(?:st|nd|rd|th)? (?:of )?(?<m>$_monthWords)(?:,? (?<y>\\d{4}))?',
);
final _monthDay = _words(
  '(?<m>$_monthWords) (?<d>\\d{1,2})(?:st|nd|rd|th)?(?:,? (?<y>\\d{4}))?',
);

/// A date written out in [words]. A day and month without a year is this
/// year's, or last year's once it is more than two months ahead.
DateTime? _date(String words, DateTime today) {
  if (_iso.firstMatch(words) case final match?) {
    final month = int.parse(match[2]!);
    final date = DateTime(int.parse(match[1]!), month, int.parse(match[3]!));
    if (date.month == month) return date;
  }
  for (final pattern in [_dayMonth, _monthDay]) {
    for (final match in pattern.allMatches(words)) {
      final number = int.parse(match.namedGroup('d')!);
      final month = _monthOf(match.namedGroup('m')!);
      if (month == null || number < 1 || number > 31) continue;
      final year = int.tryParse(match.namedGroup('y') ?? '');
      var date = DateTime(year ?? today.year, month, number);
      if (date.month != month) continue;
      if (year == null && date.isAfter(today.add(const Duration(days: 62)))) {
        date = DateTime(today.year - 1, month, number);
      }
      return date;
    }
  }
  return null;
}

final _namedMonth = _words(
  '(?:(?<lead>in|of|during|for|from|through|throughout) )?'
  '(?<m>$_monthWords)(?: (?<y>\\d{4}))?'
  '(?: (?<trail>mein|me|ka|ki|ke|में|का|की|के|से))?',
);

/// The first day of the month [words] names: the latest one that has begun,
/// unless a year is given. A name that is also an everyday word ("may",
/// "march") or a short one ("dec") counts only beside a year or after "in",
/// "of", "during" or "for".
DateTime? _month(String words, DateTime today) {
  for (final match in _namedMonth.allMatches(words)) {
    final word = match.namedGroup('m')!;
    final month = _monthOf(word);
    if (month == null) continue;
    final year = int.tryParse(match.namedGroup('y') ?? '');
    final framed =
        year != null ||
        match.namedGroup('lead') != null ||
        match.namedGroup('trail') != null;
    if (!framed && (word == 'may' || word == 'march' || word.length <= 4)) {
      continue;
    }
    if (year != null) return DateTime(year, month);
    return month > today.month
        ? DateTime(today.year - 1, month)
        : DateTime(today.year, month);
  }
  return null;
}

String _dayLabel(DateTime day, DateTime today) {
  final short = _monthNames[day.month - 1].substring(0, 3);
  return day.year == today.year
      ? '${day.day} $short'
      : '${day.day} $short ${day.year}';
}

/// [question] without the words that name its days, so what is left says
/// what it is about: "what did I write about running since 3 Dec" leaves
/// "what did I write about running".
String withoutDayWords(String question) =>
    question.replaceAll(_dayWords, ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

final RegExp _dayWords = _words(
  '$_weekdayWords|$_monthWords|\\d{1,4}(?:st|nd|rd|th)?|'
  'today|tonight|yesterday|tomorrow|morning|afternoon|evening|night|'
  'days?|weeks?|weekend|months?|years?|since|past|last|previous|next|'
  'coming|couple|few|${_numberWords.keys.join('|')}|'
  'aaj|kal|din|dino|dinon|se|tak|$_hafta|$_mahina|$_saal|$_last|$_next|'
  'आज|कल|दिन|दिनों|से|तक',
);
