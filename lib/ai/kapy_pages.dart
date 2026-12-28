import 'dart:math';

import '../calc/engine.dart';
import 'answer_calc.dart';
import 'answer_handles.dart';
import 'answer_markdown.dart';
import 'kapy_ai.dart';
import 'lookups.dart' show chatMatches;
import 'retrieval.dart' show questionTerms;

/// One version of a draft in a chat: a `:::page` in an answer, with the id
/// the app gave it when the answer was kept ([keptDrafts]). Every version
/// of the same draft carries the same id.
class KapyDraft {
  const KapyDraft({
    required this.id,
    required this.title,
    required this.text,
    required this.messageId,
    this.edited = false,
  });

  final String id;
  final String title;

  /// What it holds: the Markdown under its title, up to its closing `:::`.
  final String text;

  /// The answer it is in.
  final String messageId;

  /// Whether the person wrote this version by hand ([editedDraft]).
  final bool edited;
}

/// The most a draft holds, the contract's `AI_ACT_TEXT_MAX_CHARS`: a
/// message past about 45 KB stays on the device that wrote it.
const int draftMaxChars = 30000;

/// The most of a draft a question to change it sends, the contract's
/// `AI_NOTE_TEXT_MAX_CHARS`.
const int draftNoteChars = 12000;

/// A page shorter than this, in lines that hold something or in
/// characters, is no draft: it is kept as an ordinary answer.
const int draftMinLines = 6;
const int draftMinChars = 300;

/// How the note a question to change a draft sends it in is titled, before
/// the draft's own title. The server's rules name it.
const String draftNotePrefix = 'Page: ';

/// The question a draft changed by hand is kept under, with its title.
const String draftEditedWords = 'Changed “{title}” by hand';

String draftEditedQuestion(String title) =>
    draftEditedWords.replaceFirst('{title}', title);

/// The note a question sends the earlier messages of its own chat in, those
/// the chat so far leaves out ([earlierPicks]).
const String earlierTitle = 'Earlier in this chat';
const int earlierMost = 4;
const int earlierChars = 1500;

/// Every draft in [messages], each version in order.
List<KapyDraft> draftsIn(List<KapyMessage> messages) => [
  for (final message in messages)
    if (message.role == KapyRole.assistant)
      for (final page in _pages(_lines(message.text)))
        if (page.id case final id?)
          KapyDraft(
            id: id,
            title: page.title,
            text: page.body.join('\n'),
            messageId: message.id,
            edited: page.edited,
          ),
];

/// The versions of the draft [id] in [messages], oldest first: each answer
/// that carries it, Try again's among them.
List<KapyDraft> draftVersions(List<KapyMessage> messages, String id) => [
  for (final draft in draftsIn(messages))
    if (draft.id == id) draft,
];

KapyDraft? latestDraft(List<KapyMessage> messages, String id) =>
    draftVersions(messages, id).lastOrNull;

/// [answer], as a model wrote it, as it is kept in a chat whose answers so
/// far are [earlier]:
///
/// - each draft gets an id the model never writes: the id of the draft
///   [changing] names for the first, as for a question asking to change
///   it, or of the latest draft in [earlier] with the same title, case and
///   spacing aside, or a new one;
/// - a draft that is no earlier draft's and is shorter than
///   [draftMinLines] or [draftMinChars] loses its marker lines, and is an
///   ordinary answer;
/// - a draft holds at most [draftMaxChars];
/// - each sum's `Total` line holds the total [calculator] works out, so
///   apps that don't work it out read it too.
String keptDrafts(
  String answer, {
  List<KapyMessage> earlier = const [],
  String? changing,
  CalcEngine? calculator,
  Random? random,
}) {
  final lines = _withTotals(_lines(answer), calculator);
  final known = draftsIn(earlier);
  final taken = {for (final draft in known) draft.id};
  final out = <String>[];
  var at = 0;
  var first = true;
  for (final page in _pages(lines)) {
    out.addAll(lines.sublist(at, page.start));
    at = page.end + 1;
    final same = (first ? changing : null) ?? _sameTitle(known, page.title);
    first = false;
    if (same == null && _short(page.body)) {
      if (page.title.isNotEmpty) out.add('### ${page.title}');
      out.addAll(page.body);
      continue;
    }
    final id = same ?? _newId(taken, random ?? _random);
    taken.add(id);
    out
      ..add(_marker(page.title, id))
      ..addAll(_capped(page.body))
      ..add(':::');
  }
  out.addAll(lines.sublist(at));
  return out.join('\n');
}

/// The answer that keeps [text], the person's own version of [draft]
/// written by hand: the whole draft under its title and id, marked edited,
/// at most [draftMaxChars], its sums' totals worked out by [calculator].
String editedDraft(KapyDraft draft, String text, {CalcEngine? calculator}) => [
  _marker(draft.title, draft.id, edited: true),
  ..._capped(_withTotals(_lines(text.trim()), calculator)),
  ':::',
].join('\n');

/// [text], from the chat so far, as it goes to a model: each draft without
/// the id the app gave it, or, unless [whole], as a line that says what it
/// was, "[Page “Packing list for Lisbon”, 34 lines]".
String draftsForModel(String text, {bool whole = true}) {
  final lines = _lines(text);
  final pages = _pages(lines);
  if (pages.isEmpty) return text;
  final out = <String>[];
  var at = 0;
  for (final page in pages) {
    out.addAll(lines.sublist(at, page.start));
    at = page.end + 1;
    if (whole) {
      out
        ..add(':::page ${page.title}'.trimRight())
        ..addAll(page.body)
        ..add(':::');
      continue;
    }
    final count = page.body.where((line) => line.trim().isNotEmpty).length;
    final title = page.title.isEmpty ? '' : ' “${page.title}”';
    out.add('[Page$title, $count line${count == 1 ? '' : 's'}]');
  }
  out.addAll(lines.sublist(at));
  return out.join('\n');
}

/// The messages of [earlier], a chat's latest versions before a question,
/// that go with [question] in a note of their own when [history], what of
/// the chat goes as the chat so far, leaves them out: at most [earlierMost]
/// that hold its words, as the chats' lookup matches them, those holding
/// the most first and then the latest, in the chat's order.
List<KapyMessage> earlierPicks(
  List<KapyMessage> earlier,
  List<KapyMessage> history,
  String question,
) {
  if (earlier.length <= history.length) return const [];
  final terms = questionTerms(question);
  if (terms.isEmpty) return const [];
  final sent = {for (final message in history) message.id};
  final matched = [
    for (final (index, message) in earlier.indexed)
      if (!sent.contains(message.id))
        if (chatMatches(AnswerHandles.words(message.text), terms)
            case final count when count > 0)
          (index: index, count: count),
  ]..sort((a, b) => b.count != a.count ? b.count - a.count : b.index - a.index);
  final picked = [for (final match in matched.take(earlierMost)) match.index]
    ..sort();
  return [for (final index in picked) earlier[index]];
}

/// [picks] as the note [earlierTitle] reads them: who said each, and its
/// words as [forModel] gives them to a model, each draft as the line that
/// says what it was, cut to [earlierChars].
String earlierNote(
  List<KapyMessage> picks,
  String Function(String text) forModel,
) => [
  for (final message in picks)
    '${message.role == KapyRole.user ? 'The person asked' : 'Kapy AI answered'}:\n'
        '${_cut(draftsForModel(forModel(message.text), whole: false), earlierChars)}',
].join('\n\n');

final _random = Random.secure();

const _idLetters = 'abcdefghijklmnopqrstuvwxyz0123456789';

String _newId(Set<String> taken, Random random) {
  while (true) {
    final id = String.fromCharCodes([
      for (var i = 0; i < 6; i++)
        _idLetters.codeUnitAt(random.nextInt(_idLetters.length)),
    ]);
    if (!taken.contains(id)) return id;
  }
}

String _marker(String title, String id, {bool edited = false}) =>
    ':::page${title.isEmpty ? '' : ' $title'} {#$id${edited ? ' edited' : ''}}';

String? _sameTitle(List<KapyDraft> known, String title) {
  final key = _titleKey(title);
  if (key.isEmpty) return null;
  for (final draft in known.reversed) {
    if (_titleKey(draft.title) == key) return draft.id;
  }
  return null;
}

String _titleKey(String title) =>
    plainInline(title).toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

bool _short(List<String> body) =>
    body.where((line) => line.trim().isNotEmpty).length < draftMinLines ||
    body.join('\n').trim().length < draftMinChars;

List<String> _capped(List<String> body) {
  if (body.join('\n').length <= draftMaxChars) return body;
  final kept = finishedAnswer(body.join('\n').substring(0, draftMaxChars - 64));
  return _lines(kept);
}

String _cut(String text, int most) =>
    text.length <= most ? text : text.substring(0, most);

List<String> _lines(String text) => text.replaceAll('\r\n', '\n').split('\n');

/// A page in an answer's [lines], from its marker line [start] to its
/// closing line [end] (its last line when it never closed): its title, read
/// as [answerBlocks] reads it, the id the app gave it, and the lines it
/// holds under its title.
typedef _Page = ({
  int start,
  int end,
  String title,
  String? id,
  bool edited,
  List<String> body,
});

List<_Page> _pages(List<String> lines) => [
  for (final block in answerDirectives(lines))
    if (block.kind == 'page') _pageAt(lines, block),
];

_Page _pageAt(
  List<String> lines,
  ({String kind, int start, int end, bool closed}) block,
) {
  final marker = lines[block.start];
  final mark = answerPageId.firstMatch(marker);
  final bare = mark == null ? marker : marker.substring(0, mark.start);
  var body = lines.sublist(
    block.start + 1,
    block.closed ? block.end : block.end + 1,
  );
  final page = answerBlocks(
    [bare, ...body, ':::'].join('\n'),
  ).whereType<AnswerPage>().first;
  if (_markerTitle.firstMatch(bare)![1]!.isEmpty && page.title.isNotEmpty) {
    final at = body.indexWhere((line) => line.trim().isNotEmpty);
    body = body.sublist(at + 1);
  }
  return (
    start: block.start,
    end: block.end,
    title: page.title,
    id: mark?[1],
    edited: mark?[2] != null,
    body: body,
  );
}

final _markerTitle = RegExp(r'^\s{0,3}:::[ \t]*page\b[ \t]*(.*?)\s*$');

/// [lines] with each sum's total line holding what [calculator] makes of
/// its lines, inside drafts too.
List<String> _withTotals(List<String> lines, CalcEngine? calculator) {
  if (calculator == null) return lines;
  final out = <String>[];
  var at = 0;
  for (final block in answerDirectives(lines)) {
    out.addAll(lines.sublist(at, block.start));
    at = block.end + 1;
    final whole = lines.sublist(block.start, block.end + 1);
    out.addAll(switch (block.kind) {
      'calc' => _totalled(whole, closed: block.closed, calculator: calculator),
      'page' => [whole.first, ..._withTotals(whole.sublist(1), calculator)],
      _ => whole,
    });
  }
  out.addAll(lines.sublist(at));
  return out;
}

List<String> _totalled(
  List<String> whole, {
  required bool closed,
  required CalcEngine calculator,
}) {
  final calc = answerBlocks(
    [...whole, if (!closed) ':::'].join('\n'),
  ).whereType<AnswerCalc>().firstOrNull;
  final sum = calc == null ? null : answerCalcTotal(calc, calculator);
  if (sum == null) return whole;
  return [
    for (final (i, line) in whole.indexed)
      if (i == 0 || (closed && i == whole.length - 1))
        line
      else
        _totalLine(line, sum),
  ];
}

String _totalLine(String line, String sum) {
  final match = _calcLine.firstMatch(line);
  final label = match?[2];
  if (label == null ||
      !(_total.hasMatch(label) || _totalHindi.hasMatch(label))) {
    return line;
  }
  return '${match![1]}${label.replaceAll('*', '').trim()}: $sum';
}

/// A sum's line as [answerBlocks] reads it: a list mark (1), and its label
/// (2) before any `:` or `=` and its amount.
final _calcLine = RegExp(r'^(\s*(?:[-*+•]\s+)?)(.+?)\s*(?:[:=].*)?$');
final _total = RegExp(r'^\**total\b', caseSensitive: false);
final _totalHindi = RegExp(r'^\**(कुल|jod|kul)\b', caseSensitive: false);
