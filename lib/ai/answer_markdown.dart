import 'package:flutter/foundation.dart';

/// An answer's Markdown, read into the blocks the panel draws.
///
/// Small on purpose: what a model writes in an answer, and nothing that
/// reaches outside it. There is no HTML and no image here, so `<img>` is the
/// characters it was. While an answer is still being written ([streaming]),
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
    } else if (_onlyMarks.hasMatch(lines.last)) {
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
      (!row && (_fence.hasMatch(last) || _onlyMarks.hasMatch(last)))) {
    return lines.isEmpty ? '' : finishedAnswer(lines.join('\n'));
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

List<AnswerBlock> _blocks(List<String> lines, {required bool streaming}) {
  final blocks = <AnswerBlock>[];
  final paragraph = <String>[];
  void flush() {
    if (paragraph.isEmpty) return;
    blocks.add(AnswerParagraph(paragraph.join('\n')));
    paragraph.clear();
  }

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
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
      blocks.add(AnswerHeading(heading[1]!.length, heading[2]!));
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
          words,
          depth: (indent ~/ 2).clamp(0, 3),
          number: RegExp(r'\d').hasMatch(marker) ? marker : null,
          done: done,
        ),
      );
      continue;
    }
    paragraph.add(line.trim());
  }
  flush();
  return blocks;
}
