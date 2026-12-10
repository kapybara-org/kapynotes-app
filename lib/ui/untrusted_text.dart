/// Control characters and direction marks, which could hide text or flip the
/// words around a name another device chose.
final _unsafe = RegExp(
  r'[\p{Cc}\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]',
  unicode: true,
);

/// Text from another device, such as its name, made safe to show inside a
/// sentence: control characters and direction marks are stripped, and what
/// is left sits in a first-strong isolate so it reads in its own direction
/// without moving anything around it. Empty when nothing is left.
String isolateUntrusted(String text) {
  final clean = text.replaceAll(_unsafe, '').trim();
  return clean.isEmpty ? '' : '\u2068$clean\u2069';
}
