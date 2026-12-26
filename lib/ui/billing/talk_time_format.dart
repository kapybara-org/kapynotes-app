/// A length of talk time as a person reads it: "30 min", "1 h",
/// "2 h 30 min", and "Less than 1 min" for a few seconds.
///
/// Rounded down to whole minutes, so a balance never reads as more than is
/// there. No time at all reads "0 min".
String talkTimeLength(Duration length) {
  if (length <= Duration.zero) return '0 min';
  final minutes = length.inMinutes;
  if (minutes == 0) return 'Less than 1 min';
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  if (hours == 0) return '$rest min';
  if (rest == 0) return '$hours h';
  return '$hours h $rest min';
}

/// A length of talk time as a screen reader says it: "30 minutes",
/// "1 hour", "2 hours 30 minutes". Rounded down to whole minutes, as
/// [talkTimeLength] is.
String talkTimeSpoken(Duration length) {
  final minutes = length.isNegative ? 0 : length.inMinutes;
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  String unit(int count, String name) => '$count $name${count == 1 ? '' : 's'}';
  if (hours == 0) return unit(rest, 'minute');
  if (rest == 0) return unit(hours, 'hour');
  return '${unit(hours, 'hour')} ${unit(rest, 'minute')}';
}

/// What talk time is, where it is sold beside the packs: on the Pro page and
/// in Settings › Add-ons.
const String talkTimeAddOnDetail =
    'Any length, 30 min to 10 h. Used after your monthly 30 min, and kept '
    'until you use it.';
