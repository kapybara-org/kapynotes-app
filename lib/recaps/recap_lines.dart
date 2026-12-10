import '../ui/sidebar_timestamp.dart';
import 'recap_period.dart';

/// The labels a recap's answer is written in, one line each, and the ones
/// a month and a year ask for: the words on its cards, and nothing else.
const Map<RecapKind, Set<String>> recapLabels = {
  RecapKind.month: {'TITLE', 'TOPIC', 'HIGHLIGHT', 'NEXT'},
  RecapKind.year: {'TITLE', 'TOPIC', 'MOMENT', 'LINE', 'NEXT'},
};

const Set<String> _allLabels = {
  'TITLE',
  'HIGHLIGHT',
  'TOPIC',
  'MOMENT',
  'LINE',
  'NEXT',
};

/// The most of each a recap keeps.
const int recapHighlightsMax = 3;
const int recapTopicsMax = 3;

/// The longest digest a digest call is asked for.
const int recapDigestChars = 1500;

/// The days [period] covers, spelt out for a model that has no clock:
/// "November 2026" or "2026".
String recapDates(RecapPeriod period) => period.kind == RecapKind.year
    ? '${period.first.year}'
    : '${SidebarTimestamp.monthName(period.first)} ${period.first.year}';

/// The question for one part of a longer recap: a digest of [label]'s
/// notes that the recap itself reads later.
String recapDigestQuestion(RecapPeriod period, String label) =>
    'These are my notes, tasks and voice notes from $label, part of '
    '${recapDates(period)}. Write a digest of them for a recap written '
    'later: what happened, what was decided and what is still open, in at '
    'most $recapDigestChars characters of plain text. Name each note you '
    'mention by its exact title. Add nothing the notes do not say.';

/// The question for the recap itself, asking for labelled lines rather than
/// prose so each card gets its own words.
String recapQuestion(RecapPeriod period) {
  final dates = recapDates(period);
  final year = period.kind == RecapKind.year;
  final reads = year
      ? 'These are digests of my notes from $dates, one for each month.'
      : 'These are digests of my notes from $dates.';
  final lines = [
    'TITLE: a cover title of at most 6 words',
    if (!year)
      'HIGHLIGHT: <exact note title> | <one line about it>, up to '
          '$recapHighlightsMax lines, each naming a different note',
    'TOPIC: <a topic in 1 to 3 words> | <one line about it>, up to '
        '$recapTopicsMax lines',
    if (year) ...[
      'MOMENT: <month name> | <one line about that month>, one for each month '
          'there is a digest for',
      'LINE: the one line that sums up the year',
    ],
    'NEXT: one line on what comes next',
  ];
  return '$reads Write a recap of them. Reply with only these lines, each on '
      'a line of its own, in plain text, starting with its label:\n'
      '${lines.join('\n')}\n'
      'Write nothing else. Keep each line under 20 words.';
}

/// [text] with every line that [readRecapLines] would take for a labelled
/// line written so it no longer is one, so a note, a transcript or an earlier
/// digest cannot hand the model a line to repeat as if the recap wrote it.
/// Each line is judged as the reader sees it: without list marks, bold or
/// invisible characters.
String recapDefanged(String text) => [
  for (final line in text.split('\n'))
    switch (_labelled.firstMatch(_plain(line))) {
      final match? when _allLabels.contains(match[1]!.toUpperCase()) =>
        '${match[1]} - ${match[2]}',
      _ => line,
    },
].join('\n');

/// What a recap's calls were sent, by which an answer's lines are checked:
/// note titles and voice note titles and, for a year, months, each in lower
/// case.
class RecapSent {
  RecapSent({Map<String, String>? notes, Set<int>? months})
    : notes = notes ?? {},
      months = months ?? {};

  /// Each title, to the note it names.
  final Map<String, String> notes;
  final Set<int> months;
}

class RecapHighlight {
  const RecapHighlight({
    required this.noteId,
    required this.title,
    required this.line,
  });

  final String noteId;
  final String title;
  final String line;
}

typedef RecapTopicLine = ({String name, String line});

/// A year's line for one month, January being 1.
typedef RecapMoment = ({int month, String line});

/// The words of a recap's cards, as far as they survived [readRecapLines].
/// What is missing leaves its card to the numbers, and a missing title to
/// [recapTitle].
class RecapLines {
  const RecapLines({
    this.title,
    this.highlights = const [],
    this.topics = const [],
    this.moments = const [],
    this.line,
    this.next,
  });

  final String? title;
  final List<RecapHighlight> highlights;
  final List<RecapTopicLine> topics;
  final List<RecapMoment> moments;
  final String? line;
  final String? next;

  /// The lines as the answer message keeps them, in the order of the cards.
  String get text => [
    if (title case final title?) 'TITLE: $title',
    for (final it in highlights) 'HIGHLIGHT: ${it.title} | ${it.line}',
    for (final topic in topics) 'TOPIC: ${topic.name} | ${topic.line}',
    for (final moment in moments)
      'MOMENT: ${_monthNames[moment.month - 1]} | ${moment.line}',
    if (line case final line?) 'LINE: $line',
    if (next case final next?) 'NEXT: $next',
  ].join('\n');

  /// A month's lines as the digest a year recap reads instead of asking
  /// again.
  String get digest => [
    ?title,
    for (final topic in topics) '${topic.name}: ${topic.line}',
    for (final it in highlights) '${it.title}: ${it.line}',
    if (next case final next?) 'Next: $next',
  ].join('\n');
}

/// A recap's own name, where its answer gave it none: "Recap · November". An
/// older build lists a recap as a chat under this name.
String recapTitle(RecapPeriod period) => 'Recap · ${period.label}';

/// The lines of [answer] that hold, for a recap of [period] that was sent
/// [sent]. Every line is untrusted: a line without one of the period's
/// labels, or with a second label inside it, is dropped; a highlight must
/// name a note that was sent, and a moment must name a month that was sent; the
/// first of each counts, and every line is cut to fit its card.
RecapLines readRecapLines(
  String answer, {
  required RecapPeriod period,
  required RecapSent sent,
}) {
  final allowed = recapLabels[period.kind]!;
  String? title;
  String? line;
  String? next;
  final highlights = <RecapHighlight>[];
  final topics = <RecapTopicLine>[];
  final moments = <RecapMoment>[];
  for (final raw in answer.split('\n')) {
    final match = _labelled.firstMatch(_plain(raw));
    if (match == null) continue;
    final label = match[1]!.toUpperCase();
    final value = match[2]!.trim();
    if (!allowed.contains(label) ||
        value.isEmpty ||
        _innerLabel.hasMatch(value)) {
      continue;
    }
    final fields = _fields(value);
    switch (label) {
      case 'TITLE':
        title ??= _cut(value, 60);
      case 'LINE':
        line ??= _cut(value, 160);
      case 'NEXT':
        next ??= _cut(value, 160);
      case 'HIGHLIGHT' when fields.length == 2:
        final noteId = sent.notes[fields[0].toLowerCase()];
        if (noteId == null ||
            highlights.length == recapHighlightsMax ||
            highlights.any((it) => it.noteId == noteId)) {
          continue;
        }
        highlights.add(
          RecapHighlight(
            noteId: noteId,
            title: _cut(fields[0], 80),
            line: _cut(fields[1], 140),
          ),
        );
      case 'TOPIC' when fields.length == 2 && fields[0].isNotEmpty:
        if (topics.length == recapTopicsMax) continue;
        topics.add((name: _cut(fields[0], 32), line: _cut(fields[1], 140)));
      case 'MOMENT' when fields.length == 2:
        final month = _month(fields[0]);
        if (month == null ||
            !sent.months.contains(month) ||
            moments.any((it) => it.month == month)) {
          continue;
        }
        moments.add((month: month, line: _cut(fields[1], 140)));
    }
  }
  moments.sort((a, b) => a.month.compareTo(b.month));
  return RecapLines(
    title: title,
    highlights: highlights,
    topics: [
      for (final topic in topics)
        if (topic.line.isNotEmpty) topic,
    ],
    moments: [
      for (final moment in moments)
        if (moment.line.isNotEmpty) moment,
    ],
    line: line,
    next: next,
  );
}

final RegExp _labelled = RegExp(r'^([A-Za-z]+)\s*:\s*(.*)$');

final RegExp _innerLabel = RegExp('\\b(${_allLabels.join('|')})\\s*:');

final RegExp _control = RegExp(
  r'[\u0000-\u001f\u007f-\u009f\u200b-\u200f\u202a-\u202e\u2066-\u2069]',
);

/// A line with its control and direction characters gone, its spaces
/// single, and the list marks and emphasis a model adds taken off.
String _plain(String raw) => raw
    .replaceAll(_control, ' ')
    .replaceAll('**', '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim()
    .replaceFirst(RegExp(r'^(?:[-*•]|\d+[.)])\s*'), '');

/// [value] split at its first bar, each part unquoted: the last keeps any
/// bars of its own.
List<String> _fields(String value) {
  final bar = value.indexOf('|');
  return bar < 0
      ? [_unquoted(value)]
      : [
          _unquoted(value.substring(0, bar)),
          _unquoted(value.substring(bar + 1)),
        ];
}

String _unquoted(String field) =>
    field.trim().replaceAll(RegExp('^["“”\'‘’`_]+|["“”\'‘’`_]+\$'), '').trim();

/// [text] in at most [max] characters, cut at a word with an ellipsis.
String _cut(String text, int max) {
  if (text.length <= max) return text;
  final head = text.substring(0, max - 1);
  final space = head.lastIndexOf(' ');
  return '${(space > max ~/ 2 ? head.substring(0, space) : head).trimRight()}…';
}

int? _month(String name) {
  final lower = name.toLowerCase();
  for (var i = 0; i < 12; i++) {
    final full = _monthNames[i].toLowerCase();
    if (lower == full || lower == full.substring(0, 3)) return i + 1;
  }
  return null;
}

const List<String> _monthNames = [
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
