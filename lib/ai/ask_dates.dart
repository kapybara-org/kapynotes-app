import '../ui/reminders/reminder_time.dart';
import '../ui/sidebar_timestamp.dart';

/// A day, and maybe a minute of it, that the person's words name for a task:
/// what Kapy AI sets when they ask to be reminded.
class AskWhen {
  const AskWhen(this.day, {this.minute, this.nextYear = false});

  /// Midnight of the day, local.
  final DateTime day;

  /// Minutes after midnight, or null when the words name no time.
  final int? minute;

  /// Whether the words named a day and month without a year that passed
  /// lately this year, so it is next year's, which the person is told.
  final bool nextYear;

  /// "7 Dec 2027", or "7 Dec 2027, 17:30" with a time, on the device's
  /// clock.
  String get label {
    final date = '${day.day} ${SidebarTimestamp.shortMonth(day)} ${day.year}';
    final at = minute;
    return at == null ? date : '$date, ${minuteTime(at)}';
  }

  @override
  bool operator ==(Object other) =>
      other is AskWhen &&
      other.day == day &&
      other.minute == minute &&
      other.nextYear == nextYear;

  @override
  int get hashCode => Object.hash(day, minute, nextYear);

  @override
  String toString() => 'AskWhen($label${nextYear ? ', next year' : ''})';
}

/// How far ahead a day the model read, and the app couldn't, may be.
const Duration askWhenReach = Duration(days: 731);

/// What [words], the person's own words for when, name, read by the app's
/// own rules with [now] as the moment they asked:
///
/// - a day and month without a year is this year's, or next year's once it
///   has passed;
/// - a date with a year that has passed names nothing;
/// - today, tonight, tomorrow, the day after, in so many hours, days, weeks
///   or months, a weekday ("Friday" is the first one after today, "next
///   Friday" the one in the week after this one), next week (its Monday) and
///   the end of the month, in English, Hindi and Hinglish;
/// - a time ("5 pm", "17:30", "at 5", "5 baje", "शाम 5 बजे") or a part of the
///   day ("morning" is 9:00, "afternoon" 14:00, "evening" 18:00, "night"
///   21:00); a time alone is today's, or tomorrow's once it has passed; an
///   hour without am or pm that has gone today is the evening's while that
///   is still ahead.
///
/// When the words hold nothing the app can read, [modelDay] and
/// [modelMinute], what the model made of them, are taken, as long as the day
/// is from today to [askWhenReach] ahead. Null when there's no day.
///
/// In a [talk], where "Monday" is often the Monday the talk has settled on,
/// a weekday the words name is the model's day when that falls on the same
/// weekday later than the first one after today; every other reading stays
/// the app's, which knows words the model gets wrong ("परसों").
AskWhen? readAskWhen(
  String words, {
  required DateTime now,
  DateTime? modelDay,
  int? modelMinute,
  bool talk = false,
}) {
  final text = _normal(words);
  final today = DateTime(now.year, now.month, now.day);
  final read = _timeIn(text);
  final minuteNow = now.hour * 60 + now.minute;
  // An hour said without am or pm that has gone today is this evening's
  // while that's still ahead: "today at 9" at 14:30 is 21:00.
  int? on(DateTime day) =>
      read != null &&
          read.either &&
          day == today &&
          read.minute <= minuteNow &&
          read.minute + 12 * 60 > minuteNow
      ? read.minute + 12 * 60
      : read?.minute;
  final time = read?.minute;
  final explicit = _dateIn(text, today);
  if (explicit != null) {
    if (explicit.day.isBefore(today)) return null;
    return AskWhen(
      explicit.day,
      minute: on(explicit.day),
      nextYear: explicit.nextYear,
    );
  }
  if (_namesDate(text)) return null;
  final relative = _relativeIn(text, today, now);
  if (relative != null) {
    final settled = talk && modelDay != null
        ? DateTime(modelDay.year, modelDay.month, modelDay.day)
        : null;
    final named = _weekday.firstMatch(text)?[2];
    if (settled != null &&
        named != null &&
        relative.day.weekday == _weekdayNames[named] &&
        settled.weekday == relative.day.weekday &&
        settled.isAfter(relative.day) &&
        !settled.isAfter(today.add(askWhenReach))) {
      final minute =
          modelMinute != null && modelMinute >= 0 && modelMinute < 1440
          ? modelMinute
          : null;
      return AskWhen(settled, minute: relative.minute ?? on(settled) ?? minute);
    }
    return AskWhen(relative.day, minute: relative.minute ?? on(relative.day));
  }
  if (time != null) {
    final later = on(today)!;
    final passed = minuteNow >= later;
    return AskWhen(
      passed ? DateTime(today.year, today.month, today.day + 1) : today,
      minute: passed ? time : later,
    );
  }
  if (modelDay == null) return null;
  final day = DateTime(modelDay.year, modelDay.month, modelDay.day);
  if (day.isBefore(today) || day.isAfter(today.add(askWhenReach))) {
    return null;
  }
  final minute = modelMinute != null && modelMinute >= 0 && modelMinute < 1440
      ? modelMinute
      : null;
  return AskWhen(day, minute: minute);
}

/// [words] in lower case, with Devanagari digits as ASCII, ordinal endings
/// off ("7th" is "7"), and runs of spaces and commas as one space.
String _normal(String words) {
  final buffer = StringBuffer();
  for (final rune in words.toLowerCase().runes) {
    buffer.writeCharCode(
      rune >= 0x0966 && rune <= 0x096F ? 0x30 + rune - 0x0966 : rune,
    );
  }
  return buffer
      .toString()
      .replaceAllMapped(RegExp(r'(\d)(?:st|nd|rd|th)\b'), (match) => match[1]!)
      .replaceAll(RegExp(r'[\s,]+'), ' ')
      .trim();
}

const _monthNames = <String, int>{
  'january': 1,
  'jan': 1,
  'february': 2,
  'feb': 2,
  'march': 3,
  'mar': 3,
  'april': 4,
  'apr': 4,
  'may': 5,
  'june': 6,
  'jun': 6,
  'july': 7,
  'jul': 7,
  'august': 8,
  'aug': 8,
  'september': 9,
  'sept': 9,
  'sep': 9,
  'october': 10,
  'oct': 10,
  'november': 11,
  'nov': 11,
  'december': 12,
  'dec': 12,
  'जनवरी': 1,
  'फ़रवरी': 2,
  'फरवरी': 2,
  'मार्च': 3,
  'अप्रैल': 4,
  'मई': 5,
  'जून': 6,
  'जुलाई': 7,
  'अगस्त': 8,
  'सितंबर': 9,
  'सितम्बर': 9,
  'अक्टूबर': 10,
  'अक्तूबर': 10,
  'नवंबर': 11,
  'नवम्बर': 11,
  'दिसंबर': 12,
  'दिसम्बर': 12,
};

/// [pattern] as whole words in any script: no letter, mark or digit right
/// before or after it.
RegExp _re(String pattern) => RegExp(
  '(?<![\\p{L}\\p{M}\\p{N}])(?:$pattern)(?![\\p{L}\\p{M}\\p{N}])',
  unicode: true,
);

final _months = _monthNames.keys.map(RegExp.escape).join('|');
final _dayMonth = _re('(\\d{1,2}) (?:of )?($_months)(?: (\\d{4}))?');
final _monthDay = _re('($_months) (\\d{1,2})(?: (\\d{4}))?');
final _numeric = _re(r'(\d{1,2})[/.\-](\d{1,2})(?:[/.\-](\d{4}|\d{2}))?');
final _iso = _re(r'(\d{4})-(\d{1,2})-(\d{1,2})');
final _timeAfter = RegExp(r'^ ?(?:am|pm|a\.m|p\.m|baje|bje|बजे)');

/// A date the words write out, and whether its year was left out and the
/// day has passed this year, so it's next year's.
({DateTime day, bool nextYear})? _dateIn(String text, DateTime today) {
  ({DateTime day, bool nextYear})? dated(int year, int month, int day) {
    if (month < 1 || month > 12 || day < 1) return null;
    final date = DateTime(year, month, day);
    return date.month == month ? (day: date, nextYear: false) : null;
  }

  ({DateTime day, bool nextYear})? yearless(int month, int day) {
    final now = dated(today.year, month, day);
    if (now != null && !now.day.isBefore(today)) return now;
    // Passed, or 29 February in a year without one: the next year that has
    // the day. Said to the person only when it passed lately: 5 January
    // asked for in December is plainly next year's.
    final lately =
        now != null && today.difference(now.day) < const Duration(days: 183);
    for (var year = today.year + 1; year <= today.year + 4; year++) {
      final later = dated(year, month, day);
      if (later != null) return (day: later.day, nextYear: lately);
    }
    return null;
  }

  int fullYear(String raw) =>
      raw.length == 2 ? 2000 + int.parse(raw) : int.parse(raw);

  if (_iso.firstMatch(text) case final m?) {
    return dated(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!));
  }
  if (_dayMonth.firstMatch(text) case final m?) {
    final day = int.parse(m[1]!);
    final month = _monthNames[m[2]!]!;
    return m[3] == null
        ? yearless(month, day)
        : dated(int.parse(m[3]!), month, day);
  }
  if (_monthDay.firstMatch(text) case final m?) {
    final month = _monthNames[m[1]!]!;
    final day = int.parse(m[2]!);
    return m[3] == null
        ? yearless(month, day)
        : dated(int.parse(m[3]!), month, day);
  }
  for (final m in _numeric.allMatches(text)) {
    // "5.30 pm" is a time, not a date.
    if (m[3] == null && _timeAfter.hasMatch(text.substring(m.end))) continue;
    // Day first, as India and most of the world write it.
    final day = int.parse(m[1]!);
    final month = int.parse(m[2]!);
    return m[3] == null
        ? yearless(month, day)
        : dated(fullYear(m[3]!), month, day);
  }
  return null;
}

/// Whether the words write a date out that isn't one, such as "31 Feb", so
/// nothing else in them stands in for it.
bool _namesDate(String text) =>
    _iso.hasMatch(text) || _dayMonth.hasMatch(text) || _monthDay.hasMatch(text);

const _weekdayNames = <String, int>{
  'monday': 1,
  'mon': 1,
  'tuesday': 2,
  'tue': 2,
  'tues': 2,
  'wednesday': 3,
  'wed': 3,
  'thursday': 4,
  'thu': 4,
  'thur': 4,
  'thurs': 4,
  'friday': 5,
  'fri': 5,
  'saturday': 6,
  'sat': 6,
  'sunday': 7,
  'sun': 7,
  'somvar': 1,
  'somwar': 1,
  'mangalvar': 2,
  'mangalwar': 2,
  'budhvar': 3,
  'budhwar': 3,
  'guruvar': 4,
  'guruwar': 4,
  'brihaspativar': 4,
  'shukravar': 5,
  'shukrawar': 5,
  'shanivar': 6,
  'shaniwar': 6,
  'ravivar': 7,
  'raviwar': 7,
  'itvaar': 7,
  'itwar': 7,
  'itvar': 7,
  'सोमवार': 1,
  'मंगलवार': 2,
  'बुधवार': 3,
  'गुरुवार': 4,
  'बृहस्पतिवार': 4,
  'शुक्रवार': 5,
  'शनिवार': 6,
  'रविवार': 7,
  'इतवार': 7,
};

const _nextWords = {'next', 'agle', 'agli', 'aglay', 'अगले', 'अगली'};

final _weekdays = _weekdayNames.keys.map(RegExp.escape).join('|');
final _weekday = _re(
  '(?:(next|agle|agli|aglay|अगले|अगली|this|is|इस|coming) )?($_weekdays)',
);
final _today = _re('today|aaj|आज');
final _tonight = _re('tonight|aaj raat|aaj rat|आज रात');
final _tomorrow = _re('tomorrow|tmrw|tmr|kal|कल');
final _dayAfter = _re('day after tomorrow|day after|parson|parso|परसों|परसो');
final _inDays = _re(
  r'(?:in|after) (\d{1,3}) (days?|weeks?|months?)|'
  r'(\d{1,3}) (days?|weeks?|months?|din|hafte|hafton|हफ्ते|हफ़्ते|दिन|'
  r'mahine|महीने) '
  r'(?:later|baad|bad|बाद|mein|में)',
);
final _nextWeek = _re(
  'next week|agle hafte|agle week|aglay hafte|अगले हफ्ते|अगले हफ़्ते|'
  'अगले सप्ताह',
);
final _monthEnd = _re(
  'end of (?:the|this) month|month end|month-end|'
  'mahine ke (?:aakhir|akhir|ant)(?: mein| me)?|'
  'महीने के (?:आखिर|आख़िर|अंत)(?: में)?',
);
final _inHours = _re(
  r'in (\d{1,2}) (hours?|hrs?|minutes?|mins?)|'
  r'(\d{1,2}) (ghante|ghanta|घंटे|घंटा|minute|minat|मिनट) '
  r'(?:baad|bad|बाद|mein|में)',
);

/// A day the words name from today, and the minute when that names one
/// too ("tonight", "in 2 hours").
({DateTime day, int? minute})? _relativeIn(
  String text,
  DateTime today,
  DateTime now,
) {
  DateTime plus(int days) =>
      DateTime(today.year, today.month, today.day + days);
  if (_inHours.firstMatch(text) case final m?) {
    final count = int.parse(m[1] ?? m[3]!);
    final unit = m[2] ?? m[4]!;
    final hours = RegExp('^(?:h|g|घ)').hasMatch(unit);
    final at = now.add(Duration(minutes: hours ? count * 60 : count));
    return (
      day: DateTime(at.year, at.month, at.day),
      minute: at.hour * 60 + at.minute,
    );
  }
  if (_dayAfter.hasMatch(text)) return (day: plus(2), minute: null);
  if (_tonight.hasMatch(text)) return (day: today, minute: 21 * 60);
  if (_inDays.firstMatch(text) case final m?) {
    final count = int.parse(m[1] ?? m[3]!);
    final unit = m[2] ?? m[4]!;
    if (RegExp('^(?:month|mahine|महीने)').hasMatch(unit)) {
      // A month from 31 January is the last day of February.
      final last = DateTime(today.year, today.month + count + 1, 0);
      return (
        day: today.day > last.day
            ? last
            : DateTime(today.year, today.month + count, today.day),
        minute: null,
      );
    }
    final weeks = RegExp('^(?:week|hafte|hafton|हफ्ते|हफ़्ते)').hasMatch(unit);
    return (day: plus(weeks ? count * 7 : count), minute: null);
  }
  if (_nextWeek.hasMatch(text)) {
    return (day: plus(8 - today.weekday), minute: null);
  }
  if (_monthEnd.hasMatch(text)) {
    return (day: DateTime(today.year, today.month + 1, 0), minute: null);
  }
  if (_weekday.firstMatch(text) case final m?) {
    final weekday = _weekdayNames[m[2]!]!;
    var ahead = (weekday - today.weekday + 7) % 7;
    if (ahead == 0) ahead = 7;
    // "Next Friday" is the Friday of the week after this one.
    if (_nextWords.contains(m[1]) && today.weekday + ahead <= 7) ahead += 7;
    return (day: plus(ahead), minute: null);
  }
  if (_tomorrow.hasMatch(text)) return (day: plus(1), minute: null);
  if (_today.hasMatch(text)) return (day: today, minute: null);
  return null;
}

final _clock = _re(r'(\d{1,2})[:.](\d{2}) ?(am|pm|a\.m\.?|p\.m\.?)?');
final _hourMarked = _re(r'(\d{1,2}) ?(am|pm|a\.m\.?|p\.m\.?|o.clock)');
final _baje = _re(r'(\d{1,2})(?:[:.](\d{2}))? ?(?:baje|bje|बजे)');
final _atHour = _re(r'(?:at|@) (\d{1,2})');
final _morning = _re('morning|subah|sube|सुबह');
final _afternoon = _re('afternoon|dopahar|dopehar|dophar|दोपहर');
final _evening = _re('evening|shaam|sham|शाम');
final _night = _re('night|raat|rat|रात');
final _noon = _re('noon|midday');

/// The minute of the day the words name, or null; [either] when it is an
/// hour said without am or pm read as the morning's, which could be the
/// evening's.
({int minute, bool either})? _timeIn(String text) {
  final morning = _morning.hasMatch(text);
  final later =
      _afternoon.hasMatch(text) ||
      _evening.hasMatch(text) ||
      _night.hasMatch(text);
  ({int minute, bool either})? at(int hour, int minute, String? mark) {
    if (hour > 23 || minute > 59) return null;
    ({int minute, bool either}) fixed(int hours) =>
        (minute: hours * 60 + minute, either: false);
    if (mark != null) {
      if (hour < 1 || hour > 12) return null;
      return fixed(hour % 12 + (mark.startsWith('p') ? 12 : 0));
    }
    if (hour >= 13 || hour == 0) return fixed(hour);
    if (later) return fixed(hour == 12 ? 12 : hour + 12);
    if (morning) return fixed(hour);
    // An hour said alone, from 1 to 7, is in the afternoon or evening: a
    // call at 5 is at 17:00.
    if (hour <= 7) return fixed(hour + 12);
    return (minute: hour * 60 + minute, either: hour < 12);
  }

  if (_clock.firstMatch(text) case final m?) {
    final hour = int.parse(m[1]!);
    final minute = int.parse(m[2]!);
    // "5.12" with nothing after it is more likely a date.
    if (m[3] != null || m[0]!.contains(':') || minute > 12) {
      final found = at(hour, minute, m[3]);
      if (found != null) return found;
    }
  }
  if (_hourMarked.firstMatch(text) case final m?) {
    final mark = m[2]!.startsWith('o') ? null : m[2];
    final found = at(int.parse(m[1]!), 0, mark);
    if (found != null) return found;
  }
  if (_baje.firstMatch(text) case final m?) {
    final found = at(int.parse(m[1]!), int.parse(m[2] ?? '0'), null);
    if (found != null) return found;
  }
  for (final m in _atHour.allMatches(text)) {
    // "at 7 Dec" is a day, and "at 7/12" a date, not a time.
    final rest = text.substring(m.end);
    if (RegExp('^(?: (?:of )?(?:$_months)|[/.\\-]\\d)').hasMatch(rest)) {
      continue;
    }
    final found = at(int.parse(m[1]!), 0, null);
    if (found != null) return found;
  }
  if (_noon.hasMatch(text)) return (minute: 12 * 60, either: false);
  if (_night.hasMatch(text)) return (minute: 21 * 60, either: false);
  if (_evening.hasMatch(text)) return (minute: 18 * 60, either: false);
  if (_afternoon.hasMatch(text)) return (minute: 14 * 60, either: false);
  if (morning) return (minute: 9 * 60, either: false);
  return null;
}
