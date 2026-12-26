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
