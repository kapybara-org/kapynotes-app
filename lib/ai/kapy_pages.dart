import 'dart:math';

import '../calc/engine.dart';
import 'answer_calc.dart';
import 'answer_handles.dart';
import 'answer_markdown.dart';
import 'kapy_ai.dart';
import 'lookups.dart' show chatMatches;
import 'posts.dart';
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
    this.network,
  });

  final String id;
  final String title;

  /// What it holds: the Markdown under its title, up to its closing `:::`.
  final String text;

  /// The answer it is in.
  final String messageId;

  /// Whether the person wrote this version by hand ([editedDraft]).
  final bool edited;

  /// For a post (KAP-1079), the network this version is written for: the
  /// version's label.
  final PostNetwork? network;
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
            network: page.network,
          ),
];

/// Whether [chat] holds a draft, which its row in the chats marks.
bool holdsDraft(KapyChat chat) => chat.messages.any(
  (message) =>
      message.role == KapyRole.assistant &&
      message.text.contains(':::') &&
      draftsIn([message]).isNotEmpty,
);

/// The versions of the draft [id] in [messages], oldest first: each answer
/// that carries it, Try again's among them.
List<KapyDraft> draftVersions(List<KapyMessage> messages, String id) => [
  for (final draft in draftsIn(messages))
    if (draft.id == id) draft,
];

KapyDraft? latestDraft(List<KapyMessage> messages, String id) =>
    draftVersions(messages, id).lastOrNull;

/// The latest version of the post draft [id] written for [network]; null
/// when none is yet.
KapyDraft? postVersion(
  List<KapyMessage> messages,
  String id,
  PostNetwork network,
) => [
  for (final draft in draftVersions(messages, id))
    if (draft.network == network) draft,
].lastOrNull;

/// The person's question that [answerId] answers: the last of theirs
/// before it.
KapyMessage? _askedBefore(List<KapyMessage> messages, String answerId) {
  final at = messages.indexWhere((message) => message.id == answerId);
  return messages
      .take(at < 0 ? 0 : at)
      .where((message) => message.role == KapyRole.user)
      .lastOrNull;
}

/// The notes the post [id], a draft, was made from: those the question
/// that wrote its first version named. Empty for a draft that isn't a post.
List<String> postSourceOf(List<KapyMessage> messages, String id) {
  final first = draftVersions(messages, id).firstOrNull;
  if (first == null || first.network == null) return const [];
  final asked = _askedBefore(messages, first.messageId);
  return [
    for (final mention in asked?.mentions ?? const <KapyMention>[])
      if (mention.kind == KapyMentionKind.note) mention.id,
  ];
}

/// What the person asked for the post [id] in each question that wrote a
/// version of it, a line each: a name they asked to keep, or to thank, is
/// theirs to have in the post as much as the note's words are.
String postAskedOf(List<KapyMessage> messages, String id) {
  final versions = draftVersions(messages, id);
  if (versions.firstOrNull?.network == null) return '';
  return {
    for (final version in versions)
      if (_askedBefore(messages, version.messageId) case final asked?)
        asked.text,
  }.join('\n');
}

/// The draft [answer] holds as [question], a draft changed by hand, says
/// it does: what a chat shows as one line rather than as a question and an
/// answer. Null for any other pair.
KapyDraft? draftEditedIn(KapyMessage question, KapyMessage? answer) {
  if (question.role != KapyRole.user || answer == null) return null;
  for (final draft in draftsIn([answer])) {
    if (draft.edited && question.text == draftEditedQuestion(draft.title)) {
      return draft;
    }
  }
  return null;
}

/// The draft [streamed], an answer still being written, holds so far: its
/// title and the Markdown under it. Null before its marker line has ended.
({String title, String text})? draftBeingWritten(String streamed) {
  final lines = _lines(streamed);
  final page = _pages(lines).firstOrNull;
  if (page == null || page.start == lines.length - 1) return null;
  return (title: page.title, text: page.body.join('\n'));
}

/// What a draft is, read from what it holds rather than from what the
/// model said: its card's icon follows it.
enum KapyDraftKind { document, checklist, table, code }

/// [blocks], what a draft holds, as a [KapyDraftKind]: a checklist when
/// every line is a to-do, a table when tables and charts are all it holds,
/// code when most of its lines are, and otherwise a document. Headings and
/// rules don't count.
KapyDraftKind draftKind(List<AnswerBlock> blocks) {
  final parts = [
    for (final block in _leaves(blocks))
      if (block is! AnswerHeading && block is! AnswerRule) block,
  ];
  if (parts.isEmpty) return KapyDraftKind.document;
  if (parts.every((block) => block is AnswerItem && block.done != null)) {
    return KapyDraftKind.checklist;
  }
  if (parts.every((block) => block is AnswerTable || block is AnswerChart)) {
    return KapyDraftKind.table;
  }
  final code = parts.whereType<AnswerCode>().fold(
    0,
    (sum, block) => sum + _linesOf(block),
  );
  if (code * 2 > draftLineCount(blocks)) return KapyDraftKind.code;
  return KapyDraftKind.document;
}

/// How many lines [blocks], what a draft holds so far, take as it is
/// written: what its card counts while it streams beside the chat.
int draftLineCount(List<AnswerBlock> blocks) =>
    _leaves(blocks).fold(0, (sum, block) => sum + _linesOf(block));

/// What [blocks], a draft, holds, as its card says it under its title:
/// "8 to-dos and a table", "6 to-dos", "a chart", or else its words, "120
/// words". At most three parts.
String draftSize(List<AnswerBlock> blocks) {
  final leaves = _leaves(blocks);
  int count<T extends AnswerBlock>([bool Function(T block)? test]) =>
      leaves.whereType<T>().where(test ?? (_) => true).length;
  String some(int n, String one, String many) => n == 1 ? one : '$n $many';
  final todos = count<AnswerItem>((item) => item.done != null);
  final items = count<AnswerItem>((item) => item.done == null);
  final code = leaves.whereType<AnswerCode>().fold(
    0,
    (sum, block) => sum + _linesOf(block),
  );
  final parts = [
    if (todos > 0) some(todos, '1 to-do', 'to-dos'),
    if (items > 0) some(items, '1 item', 'items'),
    if (count<AnswerTable>() case final n when n > 0)
      some(n, 'a table', 'tables'),
    if (count<AnswerChart>() case final n when n > 0)
      some(n, 'a chart', 'charts'),
    if (count<AnswerCalc>() case final n when n > 0) some(n, 'a sum', 'sums'),
    if (code > 0) some(code, '1 line of code', 'lines of code'),
    if (count<AnswerPicture>() case final n when n > 0)
      some(n, 'a picture', 'pictures'),
  ].take(3).toList();
  if (parts.isEmpty) {
    final words = plainInline(
      _blocksText(blocks),
    ).split(RegExp(r'\s+')).where((word) => word.isNotEmpty).length;
    return some(words, '1 word', 'words');
  }
  if (parts.length == 1) return parts.single;
  return '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';
}

/// [text], a message, as a search's line or a lookup quotes it: each
/// draft's marker as its title alone, and the lines that open and close a
/// chart, a sum or a diagram, or close a draft, gone.
String withoutDraftMarks(String text) {
  final lines = _lines(text);
  final blocks = answerDirectives(lines);
  if (blocks.isEmpty) return text;
  final drop = <int>{};
  final titles = <int, String>{};
  for (final block in blocks) {
    if (block.kind == 'page') {
      final page = _pageAt(lines, block);
      if (page.title.isNotEmpty) titles[block.start] = page.title;
    }
    drop.add(block.start);
    if (block.closed) drop.add(block.end);
    if (block.kind == 'page') {
      final inner = lines.sublist(block.start + 1, block.end + 1);
      for (final nested in answerDirectives(inner)) {
        drop.add(block.start + 1 + nested.start);
        if (nested.closed) drop.add(block.start + 1 + nested.end);
      }
    }
  }
  return [
    for (final (i, line) in lines.indexed)
      if (titles[i] case final title?) title else if (!drop.contains(i)) line,
  ].join('\n');
}

List<AnswerBlock> _leaves(List<AnswerBlock> blocks) => [
  for (final block in blocks)
    ...switch (block) {
      AnswerQuote(:final blocks) ||
      AnswerPage(:final blocks) => _leaves(blocks),
      _ => [block],
    },
];

int _linesOf(AnswerBlock block) => switch (block) {
  AnswerParagraph(:final text) => '\n'.allMatches(text).length + 1,
  AnswerCode(:final code) =>
    code.isEmpty ? 0 : '\n'.allMatches(code).length + 1,
  AnswerTable(:final rows) => rows.length + 2,
  AnswerChart(:final labels) => labels.length + 1,
  AnswerCalc(:final lines) => lines.length,
  AnswerDiagram(:final links) => links.length,
  AnswerQuote(:final blocks) ||
  AnswerPage(:final blocks) => draftLineCount(blocks),
  _ => 1,
};

/// The words [blocks], what a draft holds, say, for counting them.
String _blocksText(List<AnswerBlock> blocks) => [
  for (final block in _leaves(blocks))
    switch (block) {
      AnswerParagraph(:final text) ||
      AnswerHeading(:final text) ||
      AnswerItem(:final text) => text,
      AnswerCode(:final code) => code,
      AnswerTable(:final header, :final rows) => [
        header.join(' '),
        for (final row in rows) row.join(' '),
      ].join('\n'),
      AnswerPicture(:final words) => words,
      _ => '',
    },
].join('\n\n');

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
///   apps that don't work it out read it too;
/// - with [post], the answer to a post's question (KAP-1079), its first
///   page is that post, however short: titled [KeptPost.title], marked
///   with its network, and a version of [KeptPost.draftId] or a new draft.
String keptDrafts(
  String answer, {
  List<KapyMessage> earlier = const [],
  String? changing,
  KeptPost? post,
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
    final asPost = first ? post : null;
    final same = asPost != null
        ? asPost.draftId
        : (first ? changing : null) ?? _sameTitle(known, page.title);
    first = false;
    if (asPost != null) {
      final id = same ?? _newId(taken, random ?? _random);
      taken.add(id);
      out
        ..add(_marker(asPost.title, id, network: asPost.network))
        ..addAll(_capped(page.body))
        ..add(':::');
      continue;
    }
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
  _marker(draft.title, draft.id, edited: true, network: draft.network),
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

String _marker(
  String title,
  String id, {
  bool edited = false,
  PostNetwork? network,
}) =>
    ':::page${title.isEmpty ? '' : ' $title'} '
    '{#$id${edited ? ' edited' : ''}${network == null ? '' : ' post=${network.wire}'}}';

/// How a post's answer is kept ([keptDrafts]): the network it is written
/// for, the draft's title, and the draft it is the next version of, or
/// null for a new one.
typedef KeptPost = ({PostNetwork network, String title, String? draftId});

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
  PostNetwork? network,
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
    network: PostNetwork.parse(mark?[3]),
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
