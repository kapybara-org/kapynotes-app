import 'package:flutter/foundation.dart';

/// An answer's Markdown, read into the blocks the panel draws.
///
/// Small on purpose: what a model writes in an answer, and nothing that
/// reaches outside it. There is no HTML, so `<img>` is the characters it
/// was, and the only picture is one of the person's own, by its `kapy:`
/// handle on a line of its own ([AnswerPicture]); any other `![words](…)`
/// is its words. A rich answer (the contract's `rich`) may also hold
/// `:::page`, `:::chart`, `:::calc` and `:::diagram` blocks; a `:::` line
/// of any other kind is words, as it is in apps before 1.41.0. While an answer is still being written ([streaming]),
/// whatever cannot be drawn yet is held back until it closes: a line that is
/// so far only a list or heading mark, a table row before its line ends or
/// a table before its header's rule, a fence still being opened, and a bold,
/// italic, code or link mark still waiting for its other half. So nothing
/// shows as raw symbols and then changes into what they meant.
List<AnswerBlock> answerBlocks(String text, {bool streaming = false}) {
  var lines = text.replaceAll('\r\n', '\n').split('\n');
  if (streaming && lines.length > 1 && lines.last.isEmpty) {
    lines = lines.sublist(0, lines.length - 1);
  } else if (streaming && lines.isNotEmpty) {
    if (_insideFence(lines.sublist(0, lines.length - 1))) {
      // Code shows as it comes; only a closing fence half typed waits.
      if (_fence.hasMatch(lines.last) || '```'.startsWith(lines.last.trim())) {
        lines = lines.sublist(0, lines.length - 1);
      }
    } else if (_onlyMarks.hasMatch(lines.last) ||
        _directiveMark.hasMatch(lines.last)) {
      lines = lines.sublist(0, lines.length - 1);
    }
  }
  final blocks = _blocks(lines, streaming: streaming);
  if (streaming && blocks.isNotEmpty) {
    final last = blocks.removeLast();
    if (last.settled() case final kept?) blocks.add(kept);
  }
  return blocks;
}

/// An answer that stopped part way, as Markdown that draws as finished:
/// a code block still open is closed, a fence just opened or a closing one
/// half typed goes, and so does a line that is only a list or heading mark,
/// a table row cut before its line ends, or a table that never got the rule
/// under its header. The last line's open marks are closed (see
/// [finishedInline]). Everything before is kept as it came.
String finishedAnswer(String text) {
  final finished = _finished(text);
  final open = _openDirectives(finished.split('\n'));
  return open == 0
      ? finished
      : [finished, for (var i = 0; i < open; i++) ':::'].join('\n');
}

String _finished(String text) {
  final lines = text.replaceAll('\r\n', '\n').trimRight().split('\n');
  final last = lines.removeLast();
  if (_openFence(lines) case final fence?) {
    final closing = _fence.hasMatch(last) || fence.startsWith(last.trim());
    return [...lines, if (!closing) last, fence].join('\n');
  }
  final row = last.trimLeft().startsWith('|');
  final all = [...lines, last];
  final table = all.reversed
      .takeWhile((line) => line.trimLeft().startsWith('|'))
      .length;
  final ruled = table >= 2 && _tableRule.hasMatch(all[all.length - table + 1]);
  if ((row && (!last.trimRight().endsWith('|') || !ruled)) ||
      (!row &&
          (_fence.hasMatch(last) ||
              _onlyMarks.hasMatch(last) ||
              _directiveMark.hasMatch(last)))) {
    return lines.isEmpty ? '' : _finished(lines.join('\n'));
  }
  return [...lines, finishedInline(last)].join('\n');
}

/// [text] as plain lines, for a note that is not written in Markdown: marks
/// gone, items with a bullet or their number, a ticked task with a tick, a
/// table's cells a tab apart, and a rule as --- after a blank line.
String answerPlainText(String text) {
  final out = <String>[];
  void write(List<AnswerBlock> blocks, String lead) {
    for (final block in blocks) {
      switch (block) {
        case AnswerParagraph(:final text) || AnswerHeading(:final text):
          out.add('$lead${plainInline(text)}');
        case AnswerItem(:final text, :final depth, :final number, :final done):
          final mark = switch (done) {
            true => '☑',
            false => '☐',
            null => number ?? '•',
          };
          out.add('$lead${'  ' * depth}$mark ${plainInline(text)}');
        case AnswerQuote(:final blocks):
          write(blocks, '$lead“ ');
        case AnswerCode(:final code):
          out.addAll([for (final line in code.split('\n')) '$lead$line']);
        case AnswerTable(:final header, :final rows):
          for (final row in [header, ...rows]) {
            out.add('$lead${row.map(plainInline).join('\t')}');
          }
        case AnswerRule():
          // A blank line above, so the words before it never read as a
          // heading should the note turn to Markdown.
          if (out.isNotEmpty && out.last.trim().isNotEmpty) out.add(lead);
          out.add('$lead---');
        case AnswerPage(:final title, :final blocks):
          if (title.isNotEmpty) out.add('$lead${plainInline(title)}');
          write(blocks, lead);
        case AnswerChart(:final title, :final labels, :final values):
          if (title.isNotEmpty) out.add('$lead${plainInline(title)}');
          for (final (i, label) in labels.indexed) {
            out.add('$lead${plainInline(label)}\t${answerNumber(values[i])}');
          }
        case AnswerCalc(:final lines):
          for (final line in lines) {
            out.add(
              '$lead${plainInline(line.label)}'
              '${line.amount == null ? '' : ': ${line.amount}'}',
            );
          }
        case AnswerDiagram(:final links, :final notes):
          for (final note in notes.entries) {
            out.add('$lead${note.key}: ${note.value}');
          }
          for (final link in links) {
            out.add(
              '$lead${link.from} → ${link.to}'
              '${link.label == null ? '' : ': ${link.label}'}',
            );
          }
        case AnswerPicture(:final words):
          out.add('$lead$words');
      }
    }
  }

  write(answerBlocks(text), '');
  return out.join('\n');
}

/// [text] without its inline marks: `code`, bold, italic, struck words, and
/// a link as its words.
String plainInline(String text) => text.replaceAllMapped(
  inlineMarks,
  (match) =>
      match[1] ??
      match[2] ??
      match[3] ??
      match[4] ??
      match[5] ??
      match[6] ??
      match[7]!,
);

/// The inline marks, in the order they are tried: `code` (1), **bold** (2)
/// and __bold__ (3), *italic* (4) and _italic_ (5), ~~struck~~ (6), and a
/// link's words (7) and address (8).
final inlineMarks = RegExp(
  r'`([^`]+)`'
  r'|\*\*(.+?)\*\*'
  r'|__(.+?)__'
  r'|\*(?![\s*])(.+?)\*'
  r'|(?<![A-Za-z0-9])_(?![\s_])(.+?)_(?![A-Za-z0-9])'
  r'|~~(?!\s)(.+?)~~'
  r'|\[([^\]]+)\]\(([^)\s]+)\)',
);

sealed class AnswerBlock {
  const AnswerBlock();

  /// This block as it may show while the answer is still being written, or
  /// null when nothing of it can show yet.
  AnswerBlock? settled() => this;
}

class AnswerParagraph extends AnswerBlock {
  const AnswerParagraph(this.text);
  final String text;

  @override
  AnswerBlock? settled() {
    final kept = settledInline(text).trimRight();
    return kept.isEmpty ? null : AnswerParagraph(kept);
  }

  @override
  bool operator ==(Object other) =>
      other is AnswerParagraph && other.text == text;

  @override
  int get hashCode => text.hashCode;

  @override
  String toString() => 'AnswerParagraph($text)';
}

class AnswerHeading extends AnswerBlock {
  const AnswerHeading(this.level, this.text);

  /// 1 to 6, as many as its `#`s.
  final int level;
  final String text;

  @override
  AnswerBlock? settled() {
    final kept = settledInline(text).trimRight();
    return kept.isEmpty ? null : AnswerHeading(level, kept);
  }

  @override
  bool operator ==(Object other) =>
      other is AnswerHeading && other.level == level && other.text == text;

  @override
  int get hashCode => Object.hash(level, text);

  @override
  String toString() => 'AnswerHeading($level, $text)';
}

/// A list item: [number] for a numbered one ("2."), [done] for a task, and
/// how deep it is nested.
class AnswerItem extends AnswerBlock {
  const AnswerItem(this.text, {this.depth = 0, this.number, this.done});
  final String text;
  final int depth;
  final String? number;
  final bool? done;

  @override
  AnswerBlock? settled() {
    final kept = settledInline(text).trimRight();
    return kept.isEmpty
        ? null
        : AnswerItem(kept, depth: depth, number: number, done: done);
  }

  @override
  bool operator ==(Object other) =>
      other is AnswerItem &&
      other.text == text &&
      other.depth == depth &&
      other.number == number &&
      other.done == done;

  @override
  int get hashCode => Object.hash(text, depth, number, done);

  @override
  String toString() => 'AnswerItem($text, $depth, $number, $done)';
}

class AnswerQuote extends AnswerBlock {
  const AnswerQuote(this.blocks);
  final List<AnswerBlock> blocks;

  @override
  AnswerBlock? settled() {
    if (blocks.isEmpty) return null;
    final inner = [...blocks];
    final last = inner.removeLast().settled();
    if (last != null) inner.add(last);
    return inner.isEmpty ? null : AnswerQuote(inner);
  }

  @override
  bool operator ==(Object other) =>
      other is AnswerQuote && listEquals(other.blocks, blocks);

  @override
  int get hashCode => Object.hashAll(blocks);

  @override
  String toString() => 'AnswerQuote($blocks)';
}

/// Fenced code; [open] while its closing fence has not come.
class AnswerCode extends AnswerBlock {
  const AnswerCode(this.code, {this.language, this.open = false});
  final String code;
  final String? language;
  final bool open;

  @override
  bool operator ==(Object other) =>
      other is AnswerCode &&
      other.code == code &&
      other.language == language &&
      other.open == open;

  @override
  int get hashCode => Object.hash(code, language, open);

  @override
  String toString() => 'AnswerCode($code, $language, $open)';
}

enum AnswerAlign { start, center, end }

class AnswerTable extends AnswerBlock {
  const AnswerTable(this.header, this.aligns, this.rows);
  final List<String> header;
  final List<AnswerAlign> aligns;

  /// Each as long as [header]: cut, or filled with empty cells.
  final List<List<String>> rows;

  int get columns => header.length;

  @override
  AnswerBlock? settled() {
    if (rows.isEmpty) return this;
    final last = rows.last;
    return AnswerTable(header, aligns, [
      ...rows.sublist(0, rows.length - 1),
      [for (final cell in last) settledInline(cell).trimRight()],
    ]);
  }

  @override
  bool operator ==(Object other) =>
      other is AnswerTable &&
      listEquals(other.header, header) &&
      listEquals(other.aligns, aligns) &&
      other.rows.length == rows.length &&
      [for (var i = 0; i < rows.length; i++) listEquals(other.rows[i], rows[i])]
          .every((same) => same);

  @override
  int get hashCode => Object.hash(
    Object.hashAll(header),
    Object.hashAll(aligns),
    Object.hashAll(rows.map(Object.hashAll)),
  );

  @override
  String toString() => 'AnswerTable($header, $aligns, $rows)';
}

class AnswerRule extends AnswerBlock {
  const AnswerRule();

  @override
  bool operator ==(Object other) => other is AnswerRule;

  @override
  int get hashCode => 0;
}

/// A draft the answer made, `:::page Title` … `:::`: something to keep or
/// work on, drawn apart from the chat. [id] is the one the app gave it when
/// the answer was kept (`{#k7f2}` after the title), shared by every version
/// of the same draft in a chat; [edited] marks a version the person wrote
/// by hand (`{#k7f2 edited}`). [open] while its closing `:::` has not come.
class AnswerPage extends AnswerBlock {
  const AnswerPage(
    this.title,
    this.blocks, {
    this.id,
    this.edited = false,
    this.open = false,
  });
  final String title;
  final List<AnswerBlock> blocks;
  final String? id;
  final bool edited;
  final bool open;

  @override
  AnswerBlock? settled() {
    final inner = [...blocks];
    if (inner.isNotEmpty) {
      final last = inner.removeLast().settled();
      if (last != null) inner.add(last);
    }
    return AnswerPage(title, inner, id: id, edited: edited, open: open);
  }

  @override
  bool operator ==(Object other) =>
      other is AnswerPage &&
      other.title == title &&
      listEquals(other.blocks, blocks) &&
      other.id == id &&
      other.edited == edited &&
      other.open == open;

  @override
  int get hashCode =>
      Object.hash(title, Object.hashAll(blocks), id, edited, open);

  @override
  String toString() => 'AnswerPage($title, $blocks, $id, $edited, $open)';
}

enum AnswerChartKind { bar, line, pie }

/// `:::chart bar|line|pie Title` around a table of labels and numbers. A
/// table whose numbers don't read as numbers is an [AnswerTable] instead.
/// [open] while its closing `:::` has not come, so it draws when whole.
class AnswerChart extends AnswerBlock {
  const AnswerChart(
    this.kind,
    this.title,
    this.labels,
    this.values, {
    this.header = const [],
    this.written = const [],
    this.open = false,
  });
  final AnswerChartKind kind;
  final String title;

  /// The table's header row, when it had one: what the labels and numbers
  /// are ("Month", "Spending").
  final List<String> header;
  final List<String> labels;

  /// As long as [labels].
  final List<double> values;

  /// Each of [values] as the answer wrote it, with its marks taken off
  /// ("€896", "41,200", "40%"), or empty where only the numbers are known.
  final List<String> written;
  final bool open;

  @override
  bool operator ==(Object other) =>
      other is AnswerChart &&
      other.kind == kind &&
      other.title == title &&
      listEquals(other.header, header) &&
      listEquals(other.labels, labels) &&
      listEquals(other.values, values) &&
      listEquals(other.written, written) &&
      other.open == open;

  @override
  int get hashCode => Object.hash(
    kind,
    title,
    Object.hashAll(header),
    Object.hashAll(labels),
    Object.hashAll(values),
    Object.hashAll(written),
    open,
  );

  @override
  String toString() =>
      'AnswerChart($kind, $title, $header, $labels, $values, $written, $open)';
}

/// One line of a sum: what it is and its amount as written, or no amount
/// for a line that is only words.
@immutable
class AnswerCalcLine {
  const AnswerCalcLine(this.label, this.amount);
  final String label;
  final String? amount;

  @override
  bool operator ==(Object other) =>
      other is AnswerCalcLine && other.label == label && other.amount == amount;

  @override
  int get hashCode => Object.hash(label, amount);

  @override
  String toString() => '$label: $amount';
}

/// `:::calc`, lines of `Label: amount` and a last line `Total`, then `:::`.
/// The app works the total out; [total] is that line's own words ("Total",
/// or what it was written in), and whatever amount follows them is never
/// read, since an answer kept on this device carries the app's own.
class AnswerCalc extends AnswerBlock {
  const AnswerCalc(this.lines, {this.total, this.open = false});
  final List<AnswerCalcLine> lines;
  final String? total;
  final bool open;

  @override
  bool operator ==(Object other) =>
      other is AnswerCalc &&
      listEquals(other.lines, lines) &&
      other.total == total &&
      other.open == open;

  @override
  int get hashCode => Object.hash(Object.hashAll(lines), total, open);

  @override
  String toString() => 'AnswerCalc($lines, $total, $open)';
}

/// One arrow of a diagram, with the words on it if any.
@immutable
class AnswerLink {
  const AnswerLink(this.from, this.to, [this.label]);
  final String from;
  final String to;
  final String? label;

  @override
  bool operator ==(Object other) =>
      other is AnswerLink &&
      other.from == from &&
      other.to == to &&
      other.label == label;

  @override
  int get hashCode => Object.hash(from, to, label);

  @override
  String toString() => '$from -> $to${label == null ? '' : ': $label'}';
}

/// `:::diagram`, lines of `A -> B` or `A -> B: what joins them`, and
/// lines of `A: words about A` for a step's own words, then `:::`. A line
/// `A -> B -> C` is two arrows, the words on the last.
class AnswerDiagram extends AnswerBlock {
  const AnswerDiagram(this.links, {this.notes = const {}, this.open = false});

  /// At most [answerDiagramLinksMax].
  final List<AnswerLink> links;

  /// A step's own words, by its name, for steps [links] name.
  final Map<String, String> notes;
  final bool open;

  @override
  bool operator ==(Object other) =>
      other is AnswerDiagram &&
      listEquals(other.links, links) &&
      mapEquals(other.notes, notes) &&
      other.open == open;

  @override
  int get hashCode => Object.hash(
    Object.hashAll(links),
    Object.hashAll([
      for (final e in notes.entries) Object.hash(e.key, e.value),
    ]),
    open,
  );

  @override
  String toString() => 'AnswerDiagram($links, $notes, $open)';
}

/// The most arrows a diagram draws; the rest are dropped.
const int answerDiagramLinksMax = 24;

/// One of the person's own pictures or files, `![words](kapy:m3)` on a line
/// of its own: [handle] is what follows `kapy:`, a handle given for the
/// question (`m3`) or, in an answer kept on this device, the stable one it
/// was turned into. Whether it is one this app gave out is for the app to
/// check before it shows anything; until then it is its [words].
class AnswerPicture extends AnswerBlock {
  const AnswerPicture(this.words, this.handle);
  final String words;
  final String handle;

  @override
  bool operator ==(Object other) =>
      other is AnswerPicture && other.words == words && other.handle == handle;

  @override
  int get hashCode => Object.hash(words, handle);

  @override
  String toString() => 'AnswerPicture($words, $handle)';
}

/// [block] as the blocks every answer had before rich answers, for where a
/// rich block has no drawing of its own: a draft as its title and what it
/// holds, a chart as its table, a sum as its lines and [total] (worked out
/// by the app), a diagram as its arrows, a picture as its words.
List<AnswerBlock> answerBasicBlocks(
  AnswerBlock block, {
  String? Function(AnswerCalc calc)? total,
}) => switch (block) {
  AnswerPage(:final title, :final blocks) => [
    if (title.isNotEmpty) AnswerHeading(3, title),
    for (final inner in blocks) ...answerBasicBlocks(inner, total: total),
  ],
  AnswerChart(:final title, :final header, :final labels, :final values) => [
    if (title.isNotEmpty) AnswerParagraph('**$title**'),
    AnswerTable(
      header.length >= 2 ? header.sublist(0, 2) : const ['', ''],
      const [AnswerAlign.start, AnswerAlign.end],
      [
        for (final (i, label) in labels.indexed)
          [label, answerNumber(values[i])],
      ],
    ),
  ],
  AnswerCalc(:final lines, total: final words) => [
    for (final line in lines)
      AnswerItem(
        line.amount == null ? line.label : '${line.label}: ${line.amount}',
      ),
    if (words != null || lines.isNotEmpty)
      if (total?.call(block) case final sum?)
        AnswerItem('**${words ?? 'Total'}: $sum**'),
  ],
  AnswerDiagram(:final links, :final notes) => [
    for (final note in notes.entries) AnswerItem('${note.key}: ${note.value}'),
    for (final link in links)
      AnswerItem(
        '${link.from} → ${link.to}${link.label == null ? '' : ': ${link.label}'}',
      ),
  ],
  AnswerPicture(:final words) => [if (words.isNotEmpty) AnswerParagraph(words)],
  _ => [block],
};

/// [text] with every `![words](…)` as its words.
String _picturesAsWords(String text) =>
    text.replaceAllMapped(_anyPicture, (match) => match[1]!);

/// [value] as a chart's label shows it: a whole number without a point.
String answerNumber(double value) => value == value.roundToDouble()
    ? value.toInt().toString()
    : value.toString();

/// [text] up to the first inline mark still waiting for its other half,
/// for an answer still being written: `**bold` shows as nothing yet, and so
/// does `[words](https://exa`, until each closes.
@visibleForTesting
String settledInline(String text) {
  final open = _openMarks(text);
  return open.isEmpty
      ? text
      : text.substring(0, open.map((entry) => entry.$2).reduce(_min));
}

/// [text] with every inline mark still waiting for its other half closed,
/// for an answer that stopped there: `Pay **Ma` is `Pay **Ma**`, a link cut
/// in its address keeps its words, and a mark with nothing after it goes.
@visibleForTesting
String finishedInline(String text) {
  var out = text;
  var open = _openMarks(out);
  final link = open.where((entry) => entry.$1 == '](').firstOrNull;
  if (link != null) {
    final address = out.indexOf('](', link.$2);
    out = out.substring(0, link.$2) + out.substring(link.$2 + 1, address);
    open = _openMarks(out);
  }
  for (final (mark, at) in open.reversed) {
    if (mark == '[') continue;
    if (out.substring(at + mark.length).trim().isEmpty) {
      out = out.substring(0, at);
    } else {
      out = '${mark == '`' ? out : out.trimRight()}$mark';
    }
  }
  return out.trimRight();
}

/// Each inline mark in [text] still waiting for its other half, by kind,
/// with where it starts, the earliest first.
List<(String, int)> _openMarks(String text) {
  final open = <(String, int)>[];
  var i = 0;
  bool isWord(int at) =>
      at >= 0 && at < text.length && RegExp(r'[A-Za-z0-9]').hasMatch(text[at]);
  void toggle(String kind, int at) {
    final index = open.lastIndexWhere((entry) => entry.$1 == kind);
    if (index >= 0) {
      open.removeRange(index, open.length);
    } else {
      open.add((kind, at));
    }
  }

  while (i < text.length) {
    final rest = text.substring(i);
    final inCode = open.any((entry) => entry.$1 == '`');
    final inAddress = open.any((entry) => entry.$1 == '](');
    if (rest.startsWith('`')) {
      toggle('`', i);
      i += 1;
      continue;
    }
    if (inCode) {
      i += 1;
      continue;
    }
    if (inAddress) {
      if (rest.startsWith(')') || rest.startsWith(' ')) {
        open.removeWhere((entry) => entry.$1 == '](' || entry.$1 == '[');
      }
      i += 1;
      continue;
    }
    if (rest.startsWith('**') ||
        rest.startsWith('__') ||
        rest.startsWith('~~')) {
      final mark = rest.substring(0, 2);
      final closes = open.any((entry) => entry.$1 == mark);
      if (closes || (rest.length == 2 || rest[2] != ' ')) toggle(mark, i);
      i += 2;
      continue;
    }
    if (rest.startsWith('*')) {
      final closes = open.any((entry) => entry.$1 == '*');
      if (closes || rest.length == 1 || rest[1] != ' ') toggle('*', i);
      i += 1;
      continue;
    }
    if (rest.startsWith('_')) {
      final closes = open.any((entry) => entry.$1 == '_');
      if (closes ? !isWord(i + 1) : !isWord(i - 1)) toggle('_', i);
      i += 1;
      continue;
    }
    if (rest.startsWith('[')) {
      open.add(('[', i));
      i += 1;
      continue;
    }
    if (rest.startsWith(']')) {
      final index = open.lastIndexWhere((entry) => entry.$1 == '[');
      if (index >= 0) {
        if (i + 1 == text.length) {
          // "[words]" at the end may yet be a link.
          i += 1;
          continue;
        }
        if (text[i + 1] == '(') {
          open.add(('](', open[index].$2));
          i += 2;
          continue;
        }
        open.removeAt(index);
      }
      i += 1;
      continue;
    }
    i += 1;
  }
  return open;
}

int _min(int a, int b) => a < b ? a : b;

final _fence = RegExp(r'^\s{0,3}(```|~~~)\s*([\w+#.-]*)\s*$');
final _heading = RegExp(r'^\s{0,3}(#{1,6})\s+(.*?)\s*#*\s*$');
final _rule = RegExp(r'^\s{0,3}([-*_])(\s*\1){2,}\s*$');
final _item = RegExp(r'^(\s*)([-*+•]|\d{1,3}[.)])\s+(.*)$');
final _task = RegExp(r'^\[([ xX])\]\s+(.*)$');
final _quote = RegExp(r'^\s{0,3}>\s?(.*)$');
final _tableRule = RegExp(r'^\s*\|?\s*:?-+:?\s*(\|\s*:?-+:?\s*)*\|?\s*$');

/// A rich answer's block opening: `:::page Title`, `:::chart bar Title`,
/// `:::calc`, `:::diagram`. Any other word after `:::` is no block.
final _directive = RegExp(
  r'^\s{0,3}:::[ \t]*(page|chart|calc|diagram)\b[ \t]*(.*?)\s*$',
);
final _directiveEnd = RegExp(r'^\s{0,3}:::\s*$');

/// A line still being written that may yet open or close a block, which
/// waits for its line to end.
final _directiveMark = RegExp(r'^\s{0,3}:{1,3}([ \t]*[a-z]*([ \t].*)?)?$');

/// The id the app gives a page, after its title: `{#k7f2}`, `{#k7f2 edited}`,
/// and for a post the network it is written for (3), `{#k7f2 post=x}`.
final answerPageId = RegExp(
  r'\s*\{#([a-z0-9]{1,16})( edited)?(?: post=(linkedin|x|instagram|threads))?\}\s*$',
);

/// A picture alone on its line, and any picture at all.
final _pictureLine = RegExp(r'^\s*!\[([^\]]*)\]\(\s*kapy:([^)\s]+)\s*\)\s*$');
final _anyPicture = RegExp(r'!\[([^\]]*)\]\([^)]*\)');

/// One number in a chart's cell: `41,200`, `₹12,400`, `3.5`, `-2`, `12%`.
final _cellNumber = RegExp(
  r'^[^\d\-]{0,4}(-?\d[\d,]*(?:\.\d+)?)\s*[^\d]{0,6}$',
);

/// A sum's line: `Label: amount`, perhaps as a list item.
final _calcLine = RegExp(r'^\s*(?:[-*+•]\s+)?(.+?)\s*[:=]\s*(.*?)\s*$');

/// A diagram's arrow, `->` or `→`.
final _arrow = RegExp(r'\s*(?:-+>|→)\s*');

/// Where each `:::page`, `:::chart`, `:::calc` and `:::diagram` block of
/// [lines] sits that no other block holds, as [answerBlocks] reads them:
/// its kind, the line that opens it, and the line of its own `:::`, or the
/// last line when it never came ([closed] false). Fenced code is passed
/// over.
List<({String kind, int start, int end, bool closed})> answerDirectives(
  List<String> lines,
) {
  final out = <({String kind, int start, int end, bool closed})>[];
  for (var i = 0; i < lines.length; i++) {
    if (_directive.firstMatch(lines[i]) case final open?) {
      final (_, end, closed) = _directiveBody(lines, i);
      out.add((kind: open[1]!, start: i, end: end, closed: closed));
      i = end;
      continue;
    }
    if (_fence.firstMatch(lines[i]) case final fence?) {
      while (++i < lines.length) {
        final close = _fence.firstMatch(lines[i]);
        if (close != null && close[1] == fence[1] && close[2]!.isEmpty) break;
      }
    }
  }
  return out;
}

/// How many blocks [lines] leave open.
int _openDirectives(List<String> lines) {
  var open = 0;
  String? fence;
  for (final line in lines) {
    if (_fence.firstMatch(line) case final mark?) {
      if (fence == null) {
        fence = mark[1];
      } else if (mark[1] == fence && mark[2]!.isEmpty) {
        fence = null;
      }
      continue;
    }
    if (fence != null) continue;
    if (_directive.hasMatch(line)) {
      open++;
    } else if (_directiveEnd.hasMatch(line) && open > 0) {
      open--;
    }
  }
  return open;
}

/// The lines inside the block [lines][start] opens, up to its own `:::`,
/// with where that is, or the last line when it never came. Blocks inside
/// it, and fenced code, are passed over.
(List<String>, int, bool) _directiveBody(List<String> lines, int start) {
  var depth = 0;
  String? fence;
  for (var i = start + 1; i < lines.length; i++) {
    final line = lines[i];
    if (_fence.firstMatch(line) case final mark?) {
      if (fence == null) {
        fence = mark[1];
      } else if (mark[1] == fence && mark[2]!.isEmpty) {
        fence = null;
      }
      continue;
    }
    if (fence != null) continue;
    if (_directive.hasMatch(line)) {
      depth++;
    } else if (_directiveEnd.hasMatch(line)) {
      if (depth == 0) return (lines.sublist(start + 1, i), i, true);
      depth--;
    }
  }
  return (lines.sublist(start + 1), lines.length - 1, false);
}

/// [cell]'s one number, or null when it holds anything else.
double? _numberIn(String cell) {
  final match = _cellNumber.firstMatch(plainInline(cell).trim());
  return match == null ? null : double.tryParse(match[1]!.replaceAll(',', ''));
}

List<AnswerBlock> _page(
  String rest,
  List<String> body, {
  required bool closed,
  required bool streaming,
}) {
  var title = rest;
  String? id;
  var edited = false;
  if (answerPageId.firstMatch(title) case final mark?) {
    id = mark[1];
    edited = mark[2] != null;
    title = title.substring(0, mark.start);
  }
  var inner = body;
  if (title.isEmpty) {
    // The model put the title on the next line, as a heading or not.
    final first = inner.indexWhere((line) => line.trim().isNotEmpty);
    if (first >= 0) {
      final heading = _heading.firstMatch(inner[first]);
      final line = inner[first].trim();
      if (heading != null ||
          (line.length <= 80 &&
              !_item.hasMatch(line) &&
              !_isTableRow(line) &&
              !_fence.hasMatch(line) &&
              !_directive.hasMatch(line))) {
        title = heading?[2] ?? line;
        inner = inner.sublist(first + 1);
      }
    }
  }
  return [
    AnswerPage(
      title.trim(),
      _blocks(inner, streaming: streaming, inPage: true),
      id: id,
      edited: edited,
      open: !closed,
    ),
  ];
}

List<AnswerBlock> _chart(
  String rest,
  List<String> body, {
  required bool closed,
}) {
  final words = rest.split(RegExp(r'\s+'));
  final kind = AnswerChartKind.values
      .where((kind) => kind.name == words.first.toLowerCase())
      .firstOrNull;
  var title = kind == null ? rest : words.skip(1).join(' ');
  final lines = [
    for (final line in body)
      if (line.trim().isNotEmpty) line,
  ];
  if (title.isEmpty && lines.isNotEmpty && !_isTableRow(lines.first)) {
    title = _heading.firstMatch(lines.first)?[2] ?? lines.first.trim();
  }
  final rows = [
    for (final line in lines)
      if (_isTableRow(line) &&
          !(_tableRule.hasMatch(line) && line.contains('-')))
        _cells(line),
  ];
  final headed =
      rows.isNotEmpty &&
      (rows.first.length < 2 || _numberIn(rows.first[1]) == null);
  final header = headed ? rows.first : const <String>[];
  final data = headed ? rows.sublist(1) : rows;
  final values = [
    for (final row in data) row.length < 2 ? null : _numberIn(row[1]),
  ];
  if (!closed) {
    return [
      AnswerChart(
        kind ?? AnswerChartKind.bar,
        title.trim(),
        [
          for (final (i, row) in data.indexed)
            if (values[i] != null) row[0],
        ],
        [for (final value in values) ?value],
        header: header,
        written: [
          for (final (i, row) in data.indexed)
            if (values[i] != null) plainInline(row[1]).trim(),
        ],
        open: true,
      ),
    ];
  }
  if (data.isNotEmpty && values.every((value) => value != null)) {
    return [
      AnswerChart(
        kind ?? AnswerChartKind.bar,
        title.trim(),
        [for (final row in data) row[0]],
        [for (final value in values) value!],
        header: header,
        written: [for (final row in data) plainInline(row[1]).trim()],
      ),
    ];
  }
  // Not numbers: what it said, as a table and words.
  final columns = rows.fold(
    0,
    (most, row) => row.length > most ? row.length : most,
  );
  return [
    if (title.trim().isNotEmpty) AnswerParagraph(title.trim()),
    if (rows.isNotEmpty)
      AnswerTable(
        [
          for (var c = 0; c < columns; c++)
            headed ? header.elementAtOrNull(c) ?? '' : '',
        ],
        List.filled(columns, AnswerAlign.start),
        [
          for (final row in data)
            [for (var c = 0; c < columns; c++) row.elementAtOrNull(c) ?? ''],
        ],
      ),
  ];
}

List<AnswerBlock> _calc(List<String> body, {required bool closed}) {
  final lines = <AnswerCalcLine>[];
  String? total;
  for (final line in body) {
    final words = line.trim();
    if (words.isEmpty) continue;
    final match = _calcLine.firstMatch(words);
    final label = match?[1] ?? words.replaceFirst(RegExp(r'^[-*+•]\s+'), '');
    if (RegExp(r'^\**total\b', caseSensitive: false).hasMatch(label) ||
        RegExp(r'^\**(कुल|jod|kul)\b', caseSensitive: false).hasMatch(label)) {
      total = label.replaceAll('*', '').trim();
      continue;
    }
    final amount = match?[2];
    lines.add(
      AnswerCalcLine(label, amount == null || amount.isEmpty ? null : amount),
    );
  }
  return [AnswerCalc(lines, total: total, open: !closed)];
}

List<AnswerBlock> _diagram(List<String> body, {required bool closed}) {
  final links = <AnswerLink>[];
  final words = <String>[];
  final notes = <String, String>{};
  for (final line in body) {
    var text = line.trim().replaceFirst(RegExp(r'^[-*+•]\s+'), '');
    if (text.isEmpty) continue;
    final parts = text.split(_arrow);
    if (parts.length < 2 || parts.any((part) => part.trim().isEmpty)) {
      words.add(text);
      final colon = text.indexOf(':');
      if (colon > 0) {
        final name = text.substring(0, colon).trim();
        final note = text.substring(colon + 1).trim();
        if (name.isNotEmpty && note.isNotEmpty) notes[name] = note;
      }
      continue;
    }
    String? label;
    final last = parts.last;
    final colon = last.indexOf(':');
    if (colon > 0) {
      label = last.substring(colon + 1).trim();
      parts[parts.length - 1] = last.substring(0, colon);
      if (label.isEmpty) label = null;
    }
    for (var i = 0; i + 1 < parts.length; i++) {
      links.add(
        AnswerLink(
          parts[i].trim(),
          parts[i + 1].trim(),
          i + 2 == parts.length ? label : null,
        ),
      );
    }
  }
  if (links.isEmpty) {
    return closed
        ? [for (final line in words) AnswerParagraph(line)]
        : [AnswerDiagram(const [], open: true)];
  }
  final kept = links.take(answerDiagramLinksMax).toList();
  final named = {
    for (final link in kept) ...[link.from, link.to],
  };
  return [
    AnswerDiagram(
      kept,
      notes: {
        for (final note in notes.entries)
          if (named.contains(note.key)) note.key: note.value,
      },
      open: !closed,
    ),
  ];
}

/// A line still being written that is so far only marks: `-`, `1.`, `##`,
/// `>`, `- [`, a fence being opened, or a table row, which waits for its
/// line to end.
final _onlyMarks = RegExp(
  r'^\s*(#{1,6}|>+|[-*+•]|\d{1,3}[.)]?|[-*+]\s+\[[ xX]?\]?|\|.*|`{1,3}[\w+#.-]*|~{1,3}[\w+#.-]*|[-*_](\s*[-*_])*)\s*$',
);

bool _insideFence(List<String> lines) => _openFence(lines) != null;

/// The fence [lines] leave open, ``` or ~~~, or null when every one closed.
String? _openFence(List<String> lines) {
  String? open;
  for (final line in lines) {
    final fence = _fence.firstMatch(line);
    if (fence == null) continue;
    final mark = fence[1]!;
    if (open == null) {
      open = mark;
    } else if (mark == open && fence[2]!.isEmpty) {
      open = null;
    }
  }
  return open;
}

bool _isTableRow(String line) =>
    line.trimLeft().startsWith('|') ||
    (line.contains('|') && line.trim().isNotEmpty);

List<String> _cells(String line) {
  var row = line.trim();
  if (row.startsWith('|')) row = row.substring(1);
  if (row.endsWith('|') && !row.endsWith(r'\|')) {
    row = row.substring(0, row.length - 1);
  }
  final cells = <String>[];
  final cell = StringBuffer();
  for (var i = 0; i < row.length; i++) {
    if (row[i] == r'\' && i + 1 < row.length && row[i + 1] == '|') {
      cell.write('|');
      i++;
    } else if (row[i] == '|') {
      cells.add(cell.toString().trim());
      cell.clear();
    } else {
      cell.write(row[i]);
    }
  }
  cells.add(cell.toString().trim());
  return cells;
}

List<AnswerBlock> _blocks(
  List<String> lines, {
  required bool streaming,
  bool inPage = false,
}) {
  final blocks = <AnswerBlock>[];
  final paragraph = <String>[];
  void flush() {
    if (paragraph.isEmpty) return;
    blocks.add(AnswerParagraph(paragraph.join('\n')));
    paragraph.clear();
  }

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (_directive.firstMatch(line) case final open?) {
      flush();
      final (body, end, closed) = _directiveBody(lines, i);
      i = end;
      final rest = open[2]!;
      blocks.addAll(switch (open[1]!) {
        // Pages never nest: one inside a page is more of the page.
        'page' when inPage => _blocks(body, streaming: streaming, inPage: true),
        'page' => _page(rest, body, closed: closed, streaming: streaming),
        'chart' => _chart(rest, body, closed: closed),
        'calc' => _calc(body, closed: closed),
        _ => _diagram(body, closed: closed),
      });
      continue;
    }
    if (_pictureLine.firstMatch(line) case final picture?) {
      flush();
      blocks.add(AnswerPicture(picture[1]!.trim(), picture[2]!));
      continue;
    }
    if (_fence.firstMatch(line) case final fence?) {
      flush();
      final mark = fence[1]!;
      final language = fence[2]!.isEmpty ? null : fence[2];
      final code = <String>[];
      var closed = false;
      while (++i < lines.length) {
        final close = _fence.firstMatch(lines[i]);
        if (close != null && close[1] == mark && close[2]!.isEmpty) {
          closed = true;
          break;
        }
        code.add(lines[i]);
      }
      blocks.add(
        AnswerCode(code.join('\n'), language: language, open: !closed),
      );
      continue;
    }
    if (line.trim().isEmpty) {
      flush();
      continue;
    }
    if (_heading.firstMatch(line) case final heading?) {
      flush();
      blocks.add(
        AnswerHeading(heading[1]!.length, _picturesAsWords(heading[2]!)),
      );
      continue;
    }
    if (_rule.hasMatch(line)) {
      // "---" right under words would make them a heading elsewhere; here
      // it is always a rule, and ends the paragraph.
      flush();
      blocks.add(const AnswerRule());
      continue;
    }
    if (_isTableRow(line) &&
        i + 1 < lines.length &&
        _tableRule.hasMatch(lines[i + 1]) &&
        lines[i + 1].contains('-')) {
      flush();
      final header = _cells(line);
      final aligns = [
        for (final cell in _cells(lines[i + 1]))
          cell.startsWith(':') && cell.endsWith(':') && cell.length > 1
              ? AnswerAlign.center
              : cell.endsWith(':')
              ? AnswerAlign.end
              : AnswerAlign.start,
      ];
      final rows = <List<String>>[];
      i += 1;
      while (i + 1 < lines.length &&
          lines[i + 1].trim().isNotEmpty &&
          _isTableRow(lines[i + 1])) {
        i += 1;
        final cells = _cells(lines[i]);
        rows.add([
          for (var c = 0; c < header.length; c++)
            cells.elementAtOrNull(c) ?? '',
        ]);
      }
      blocks.add(
        AnswerTable(header, [
          for (var c = 0; c < header.length; c++)
            aligns.elementAtOrNull(c) ?? AnswerAlign.start,
        ], rows),
      );
      continue;
    }
    if (streaming &&
        line.trimLeft().startsWith('|') &&
        lines
            .skip(i)
            .every(
              (rest) => rest.trim().isEmpty || rest.trimLeft().startsWith('|'),
            ) &&
        !(i + 1 < lines.length && lines[i + 1].trim().isEmpty)) {
      // A table's header, before the rule under it has come.
      break;
    }
    if (_quote.firstMatch(line) != null) {
      flush();
      final inner = <String>[];
      while (i < lines.length) {
        final quoted = _quote.firstMatch(lines[i]);
        if (quoted == null) break;
        inner.add(quoted[1]!);
        i++;
      }
      i--;
      blocks.add(AnswerQuote(_blocks(inner, streaming: streaming)));
      continue;
    }
    if (_item.firstMatch(line) case final item?) {
      flush();
      final indent = item[1]!.replaceAll('\t', '    ').length;
      final marker = item[2]!;
      var words = item[3]!;
      bool? done;
      if (_task.firstMatch(words) case final task?) {
        done = task[1] != ' ';
        words = task[2]!;
      }
      // Lines under an item, indented and not items of their own, are more
      // of its words.
      while (i + 1 < lines.length &&
          lines[i + 1].startsWith(RegExp(r'\s{2,}')) &&
          lines[i + 1].trim().isNotEmpty &&
          !_item.hasMatch(lines[i + 1]) &&
          !_fence.hasMatch(lines[i + 1])) {
        i++;
        words = '$words ${lines[i].trim()}';
      }
      blocks.add(
        AnswerItem(
          _picturesAsWords(words),
          depth: (indent ~/ 2).clamp(0, 3),
          number: RegExp(r'\d').hasMatch(marker) ? marker : null,
          done: done,
        ),
      );
      continue;
    }
    paragraph.add(_picturesAsWords(line.trim()));
  }
  flush();
  return blocks;
}
