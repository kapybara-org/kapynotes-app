import 'dart:convert';

import '../ai/answer_engine.dart';
import '../ai/kapy_ai.dart';
import '../ai/retrieval.dart';
import '../data/note_attachment.dart';
import 'meeting_words.dart';

/// What Kapy AI is told about the meeting it writes up.
class MeetingAbout {
  const MeetingAbout({
    required this.title,
    required this.startedAt,
    this.people = const [],
  });

  final String title;
  final DateTime startedAt;

  /// The guests' names, as the calendar has them.
  final List<String> people;
}

/// Writes a meeting's summary, decisions, to-dos and timeline from its
/// words, with whichever model the person uses for Kapy AI.
///
/// The words go in parts no longer than the model reads at once; each part
/// is written up on its own, and a meeting of more than one part gets one
/// more call that writes a single summary from the parts'. Nothing is
/// written that the words don't say, and what was said off the record was
/// never recorded, so it can't be.
class MeetingOutliner {
  MeetingOutliner({
    required this.engine,
    required this.model,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final AnswerEngine engine;
  final KapyModel model;
  final DateTime Function() _now;

  /// The most of the words one call reads: a device model's few thousand
  /// tokens, or within what Kapy AI Cloud takes in a question's notes.
  int get partChars => _onDevice ? 4500 : 40000;

  bool get _onDevice => model.kind == KapyModelKind.device;

  /// Throws an [AnswerFailure] when the model can't be reached, and
  /// [MeetingOutlineUnreadable] when what came back isn't an outline twice.
  Future<MeetingOutline> outline({
    required MeetingAbout about,
    required List<TranscriptSegment> segments,
    required int durationMs,
  }) async {
    final parts = _parts(meetingScript(segments));
    final written = <_Part>[];
    for (final (index, part) in parts.indexed) {
      written.add(
        await _write(
          about,
          part,
          durationMs,
          part: parts.length > 1 ? (index + 1, parts.length) : null,
        ),
      );
    }
    var summary = written.first.summary;
    if (written.length > 1) {
      summary = _cut(
        (await _ask(_summaryQuestion, _summaryInstructions, [
          ReadNote(
            id: 'meeting-parts',
            title: about.title,
            text: [
              for (final (index, part) in written.indexed)
                'Part ${index + 1}: ${part.summary}',
            ].join('\n\n'),
            edited: about.startedAt,
          ),
        ])).trim(),
        MeetingOutline.summaryMax,
      );
    }
    return MeetingOutline(
      engine: model.id,
      at: _now().millisecondsSinceEpoch,
      summary: summary,
      decisions: _once([
        for (final part in written) ...part.decisions,
      ], (moment) => moment.t),
      todos: _once([
        for (final part in written) ...part.todos,
      ], (todo) => todo.t),
      timeline: [for (final part in written) ...part.timeline],
    );
  }

  List<String> _parts(String script) {
    final parts = <String>[];
    final part = StringBuffer();
    for (final line in const LineSplitter().convert(script)) {
      if (part.isNotEmpty && part.length + line.length + 1 > partChars) {
        parts.add(part.toString());
        part.clear();
      }
      part.writeln(
        line.length > partChars ? line.substring(0, partChars) : line,
      );
    }
    if (part.isNotEmpty || parts.isEmpty) parts.add(part.toString());
    return parts;
  }

  Future<_Part> _write(
    MeetingAbout about,
    String script,
    int durationMs, {
    (int, int)? part,
  }) async {
    final note = ReadNote(
      id: 'meeting',
      title: about.title,
      text: [
        'Meeting: ${about.title}',
        'Date: ${_day(about.startedAt)}',
        if (about.people.isNotEmpty) 'Guests: ${about.people.join(', ')}',
        if (part != null) 'Part ${part.$1} of ${part.$2} of the words.',
        '',
        script,
      ].join('\n'),
      edited: about.startedAt,
    );
    for (var tries = 1; ; tries++) {
      final read = _read(
        await _ask(question, _instructions, [note]),
        durationMs,
        dates: !_onDevice,
      );
      if (read != null) return read;
      if (tries == 2) throw const MeetingOutlineUnreadable();
    }
  }

  /// Each part's answer fits in this on a device model, whose window the
  /// part and the question share: 4,096 tokens, of which a part of
  /// [partChars] and the question take about half.
  static const int deviceAnswerTokens = 1400;

  Future<String> _ask(
    String question,
    String instructions,
    List<ReadNote> notes,
  ) => engine.answer(
    model,
    AnswerRequest(
      question: question,
      notes: notes,
      today: _now(),
      ownInstructions: instructions,
      answerTokens: _onDevice ? deviceAnswerTokens : null,
    ),
  );

  /// What a model that takes instructions is told for [question]: Kapy AI's
  /// own are for chats, and a small model under them answers in prose, or
  /// lists every fact it read as a decision or a to-do.
  static const String _instructions =
      'You write up meetings from their words. Answer with one JSON object '
      'exactly as the question describes, and nothing else: no words before '
      'or after it and no code fence. A decision is only something the '
      'people agreed on. A to-do is only something someone said they, or '
      'another person, will do. A fact, a number or an idea is neither. '
      'Leave a list empty rather than guess.';

  /// [items] with each said once, the first time: the parts of a long
  /// meeting can each find the same one.
  static List<T> _once<T>(List<T> items, String Function(T) text) {
    final seen = <String>{};
    return [
      for (final item in items)
        if (seen.add(
          text(item).toLowerCase().replaceAll(
            RegExp(r'[^\p{L}\p{N}]', unicode: true),
            '',
          ),
        ))
          item,
    ];
  }

  static const String _summaryInstructions =
      'You write up meetings. Answer with the summary alone, as plain '
      'sentences.';

  static String _day(DateTime at) =>
      '${at.year.toString().padLeft(4, '0')}-'
      '${at.month.toString().padLeft(2, '0')}-'
      '${at.day.toString().padLeft(2, '0')}';

  /// What each part asks, within what Kapy AI Cloud takes as a question.
  static const String question =
      'Write up the meeting in the note "Meeting", from its words alone. '
      'Each line of the words starts with when it was said, [m:ss] after '
      'the recording started, and who said it: "You" is the person asking, '
      'everyone else is "The others". Answer with only this JSON, in the '
      'language the words are in:\n'
      '{"summary": "two to four sentences on what was agreed and what '
      'happens next", "decisions": [{"at": "m:ss", "text": "a decision"}], '
      '"todos": [{"text": "a thing someone said they would do", "who": '
      '"their name as said, You for the person asking, or null", "due": '
      '"YYYY-MM-DD or null"}], "timeline": [{"at": "m:ss", "text": "a few '
      'words on what was talked about from then"}]}\n'
      'Rules: only what the words say; never add names, dates or numbers '
      'they don\'t. "at" is the [m:ss] of the line it comes from. A due date '
      'said as a weekday or "tomorrow" is counted from the meeting\'s date. '
      'A timeline entry for each change of subject, at most one a minute. '
      'Empty lists when there is nothing of that kind.';

  static const String _summaryQuestion =
      'These are summaries of the parts of one meeting, in order. Write one '
      'summary of the whole meeting from them, two to four sentences on what '
      'was agreed and what happens next, in their language. Answer with the '
      'summary alone.';

  /// Without [dates], to-dos keep no due date: a device model counted
  /// "Friday" and "January 15th" from the meeting's date wrongly more
  /// often than not, and the words as said stay in the to-do.
  static _Part? _read(String raw, int durationMs, {bool dates = true}) {
    final json = readLooseJson(raw);
    if (json is! Map) return null;
    final Map<Object?, Object?> map = json;
    final summary = map['summary'];
    if (summary is! String) return null;
    List<Map<Object?, Object?>> list(String key) => [
      if (map[key] case final List items)
        for (final item in items)
          if (item is Map) item,
    ];
    MeetingMoment? moment(Map<Object?, Object?> item) {
      final at = meetingMsOf(item['at']);
      final text = item['text'];
      if (at == null || at > durationMs || text is! String) return null;
      return MeetingMoment.fromJson({'ms': at, 't': text});
    }

    return _Part(
      summary: _cut(summary, MeetingOutline.summaryMax),
      decisions: [for (final item in list('decisions')) ?moment(item)],
      todos: [
        for (final item in list('todos'))
          ?MeetingTodo.fromJson({
            't': item['text'],
            'who': item['who'],
            'due': dates ? item['due'] : null,
          }),
      ],
      timeline: [for (final item in list('timeline')) ?moment(item)],
    );
  }
}

/// The JSON object in [raw], coping with what a small model gets wrong: words
/// or a code fence around it, a comma before a closing bracket, and an
/// answer cut off before its end, which keeps every item that was whole.
/// Null when there is no object to be had.
Object? readLooseJson(String raw) {
  final start = raw.indexOf('{');
  if (start < 0) return null;
  final text = raw.substring(start);
  final whole = text.lastIndexOf('}');
  if (whole >= 0) {
    final decoded = _decode(text.substring(0, whole + 1));
    if (decoded != null) return decoded;
  }
  // Cut off: back to each comma in turn, dropping the item after it, with
  // what is still open closed.
  var end = text.length;
  for (var tries = 0; tries < 200 && end > 0; tries++) {
    final closed = _closed(text.substring(0, end));
    if (closed != null) {
      final decoded = _decode(closed);
      if (decoded != null) return decoded;
    }
    end = text.lastIndexOf(',', end - 1);
  }
  return null;
}

/// [text] as it is, or else without the commas a small model leaves before
/// a closing bracket, outside its strings only.
Object? _decode(String text) {
  for (final candidate in [text, _withoutTrailingCommas(text)]) {
    try {
      return jsonDecode(candidate);
    } on FormatException {
      continue;
    }
  }
  return null;
}

String _withoutTrailingCommas(String text) {
  final out = StringBuffer();
  var inString = false;
  var escaped = false;
  for (var i = 0; i < text.length; i++) {
    final char = text[i];
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (char == r'\') {
        escaped = true;
      } else if (char == '"') {
        inString = false;
      }
    } else if (char == '"') {
      inString = true;
    } else if (char == ',') {
      final next = text.substring(i + 1).trimLeft();
      if (next.startsWith('}') || next.startsWith(']')) continue;
    }
    out.write(char);
  }
  return out.toString();
}

/// [text] with the brackets it leaves open closed, or null when it stops
/// inside a string or after a key.
String? _closed(String text) {
  final open = <String>[];
  var inString = false;
  var escaped = false;
  for (final char in text.split('')) {
    if (inString) {
      if (escaped) {
        escaped = false;
      } else if (char == r'\') {
        escaped = true;
      } else if (char == '"') {
        inString = false;
      }
      continue;
    }
    switch (char) {
      case '"':
        inString = true;
      case '{':
        open.add('}');
      case '[':
        open.add(']');
      case '}' || ']':
        if (open.isEmpty) return null;
        open.removeLast();
    }
  }
  if (inString) return null;
  final trimmed = text.trimRight();
  if (trimmed.endsWith(':')) return null;
  final body = trimmed.endsWith(',')
      ? trimmed.substring(0, trimmed.length - 1)
      : trimmed;
  return body + open.reversed.join();
}

/// `m:ss` or `h:mm:ss`, as [meetingClock] writes it, in milliseconds; null
/// for anything else.
int? meetingMsOf(Object? clock) {
  if (clock is! String) return null;
  final parts = clock.trim().split(':');
  if (parts.length < 2 || parts.length > 3) return null;
  final numbers = [for (final part in parts) int.tryParse(part)];
  if (numbers.contains(null) || numbers.any((n) => n! < 0)) return null;
  final [first, ...rest] = [for (final n in numbers) n!];
  var seconds = first;
  for (final n in rest) {
    if (n >= 60) return null;
    seconds = seconds * 60 + n;
  }
  return seconds * 1000;
}

String _cut(String text, int max) {
  final line = text.trim();
  return line.length <= max ? line : line.substring(0, max).trimRight();
}

class _Part {
  const _Part({
    required this.summary,
    required this.decisions,
    required this.todos,
    required this.timeline,
  });

  final String summary;
  final List<MeetingMoment> decisions;
  final List<MeetingTodo> todos;
  final List<MeetingMoment> timeline;
}

/// What the model wrote back wasn't an outline, asked twice.
class MeetingOutlineUnreadable implements Exception {
  const MeetingOutlineUnreadable();
}
