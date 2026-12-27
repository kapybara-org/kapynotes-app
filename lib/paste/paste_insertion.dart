import 'dart:math' as math;

import 'package:flutter/services.dart' show TextSelection;

import '../ui/editor/markdown_editing.dart'
    show MarkdownLinePrefix, markdownLinePrefix;
import '../ui/editor/markdown_syntax.dart' show MarkdownAnalyzer;
import 'markdown_text.dart' show cleanPastedText;
import 'paste_tree.dart';
import 'paste_writers.dart' show linkDestination;

/// What the note holds where a paste lands, as far as it changes what the
/// paste may write there.
enum PasteTarget {
  /// Ordinary writing.
  text,

  /// Inside a fenced code block: only the clipboard's own text, as is.
  code,

  /// A table row: only words, with line breaks as <br>.
  table,
}

/// A paste worked out against the note it lands in: the range of the note
/// it replaces, and what replaces it.
class PasteInsertion {
  const PasteInsertion({
    required this.start,
    required this.end,
    required this.text,
    this.images = const [],
  });

  final int start;
  final int end;
  final String text;

  /// Pictures, relative to [start].
  final List<PastedImage> images;
}

/// Fits [output] into the markdown [note] at [selection] the way Notion
/// does, so that a paste reads as if it had been written there.
///
/// The first pasted line joins the words before the caret and takes on its
/// line's kind — pasting a heading into a list item adds words to the item —
/// and the last pasted line joins the words after it. Lines pasted into a
/// list become more items of it, as Return would make them, and lines pasted
/// into a quote stay in the quote. A block that can't share a line (a
/// fence, a table, a picture) gets a line of its own, and a table's rows
/// stay rows of it rather than becoming items. A blank line a list would
/// drop stays where it parts a table from the next block. A caret in front of
/// a line's structure, such as before a heading's hidden #, pastes as it would
/// at the start of the line's words; a selection that takes in the structure
/// is replaced by the paste as written.
PasteInsertion planPaste({
  required String note,
  required TextSelection selection,
  required PasteOutput output,
  PasteTarget target = PasteTarget.text,
  String? clipboardText,
}) {
  final start = selection.start.clamp(0, note.length);
  final end = selection.end.clamp(start, note.length);

  switch (target) {
    case PasteTarget.code:
      return PasteInsertion(
        start: start,
        end: end,
        text: cleanPastedText(clipboardText ?? _words(output.text)),
      );
    case PasteTarget.table:
      final words = cleanPastedText(clipboardText ?? _words(output.text))
          .split('\n')
          .map((line) => line.trim())
          .where((line) => line.isNotEmpty)
          .join('<br>')
          .replaceAllMapped(
            RegExp(r'(\\)?\|'),
            (match) => match[1] == null ? r'\|' : match[0]!,
          );
      return PasteInsertion(start: start, end: end, text: words);
    case PasteTarget.text:
      break;
  }

  final address = (clipboardText ?? output.text).trim();
  if (end > start &&
      _webAddress.hasMatch(address) &&
      !note.substring(start, end).contains('\n')) {
    return PasteInsertion(
      start: start,
      end: end,
      text: '[${note.substring(start, end)}](${linkDestination(address)})',
    );
  }

  final line = _Line.at(note, start);
  if (start < line.contentStart) {
    if (!selection.isCollapsed) {
      return PasteInsertion(
        start: start,
        end: end,
        text: output.text,
        images: output.images,
      );
    }
    return planPaste(
      note: note,
      selection: TextSelection.collapsed(offset: line.contentStart),
      output: output,
      clipboardText: clipboardText,
    );
  }
  final lineEnd = note.indexOf('\n', end) < 0
      ? note.length
      : note.indexOf('\n', end);
  final wordsBefore = note
      .substring(line.contentStart, start)
      .trim()
      .isNotEmpty;
  final wordsAfter = note.substring(end, lineEnd).trim().isNotEmpty;

  final pasted = output.text.split('\n');
  final tableRows = _tableRows(output.text);
  final out = StringBuffer();
  // For each pasted line: where it began in the output, where it begins in
  // what is written, and how much was cut from or added to its front.
  final moves = <({int from, int to, int cut, int added})>[];
  var replaceFrom = start;
  var inFence = false;
  var item = 0;
  var from = 0;

  for (var index = 0; index < pasted.length; index++) {
    final source = pasted[index];
    final lineFrom = from;
    from += source.length + 1;
    var cut = 0;
    var added = '';
    final fence = _fence.hasMatch(source);

    if (index == 0) {
      final standsAlone = _standsAlone(source) || tableRows.contains(0);
      if (standsAlone) {
        if (wordsBefore) {
          added = '\n${line.continuation}';
        } else if (line.isItem && !wordsAfter) {
          // An empty item: the block replaces the marker rather than
          // hanging off it.
          replaceFrom = line.continuationEnd;
        }
      } else if (wordsBefore || line.hasStructure) {
        cut = line.structureOf(source);
      }
    } else if (inFence || tableRows.contains(index)) {
      added = line.continuation;
    } else if (source.trim().isEmpty) {
      if (line.isItem && !_separatesTable(pasted, index, tableRows)) {
        moves.add((from: lineFrom, to: -1, cut: 0, added: 0));
        continue;
      }
      added = line.continuation.trimRight();
    } else if (_isPictureLine(source)) {
      added = '';
    } else if (line.isItem && line.structureOf(source) == 0 && !fence) {
      added = line.continuation + line.nextMarker(++item);
    } else {
      added = line.continuation;
    }
    if (fence) inFence = !inFence;

    if (index > 0) out.write('\n');
    final to = out.length + added.length;
    out
      ..write(added)
      ..write(source.substring(cut));
    moves.add((from: lineFrom, to: to, cut: cut, added: added.length));
  }
  if (wordsAfter &&
      (_standsAlone(pasted.last) || tableRows.contains(pasted.length - 1))) {
    out.write('\n');
  }

  final text = out.toString();
  int? map(int offset) {
    for (var i = moves.length - 1; i >= 0; i--) {
      final move = moves[i];
      if (offset < move.from) continue;
      if (move.to < 0) return null;
      final into = offset - move.from;
      return move.to + (into < move.cut ? 0 : into - move.cut);
    }
    return null;
  }

  final shift = start - replaceFrom;
  final images = <PastedImage>[];
  for (final image in output.images) {
    final at = map(image.offset);
    if (at != null) images.add(PastedImage(at + shift, image.image));
  }
  return PasteInsertion(
    start: replaceFrom,
    end: end,
    text: text,
    images: images,
  );
}

/// [output] as the whole of a note that was blank ([Note.blankBody]), when
/// it opens with a heading: the heading's words as the note's first line,
/// which names it in place of "New Note", and the rest under it, so the
/// name is not written twice. Null when it opens with anything else.
PasteOutput? namedByHeading(PasteOutput output) {
  final text = output.text;
  if (output.formats.isNotEmpty) return null;
  int lineEnd(int from) {
    final at = text.indexOf('\n', from);
    return at < 0 ? text.length : at;
  }

  final firstEnd = lineEnd(0);
  final first = text.substring(0, firstEnd);
  String? words;
  var headingEnd = firstEnd;
  if (_atxHeading.firstMatch(first) case final match?) {
    words = match[1]!;
  } else if (firstEnd < text.length && !_notSetext.hasMatch(first)) {
    final secondEnd = lineEnd(firstEnd + 1);
    if (_setextUnderline.hasMatch(text.substring(firstEnd + 1, secondEnd))) {
      words = first.trim();
      headingEnd = secondEnd;
    }
  }
  if (words == null || words.trim().isEmpty || words.contains('\uFFFC')) {
    return null;
  }
  // Past the heading's line end and the blank lines after it.
  var restStart = headingEnd;
  while (restStart < text.length) {
    final next = lineEnd(restStart + 1);
    if (text.substring(restStart + 1, next).trim().isNotEmpty) break;
    restStart = next;
  }
  restStart = math.min(restStart + 1, text.length);
  final rest = text.substring(restStart);
  final shift = words.length + 1 - restStart;
  return PasteOutput(
    text: '$words\n$rest',
    images: [
      for (final image in output.images)
        if (image.offset >= restStart)
          PastedImage(image.offset + shift, image.image),
    ],
  );
}

final _atxHeading = RegExp(r'^ {0,3}#{1,6}[ \t]+(.*?)(?:[ \t]+#+)?[ \t]*$');
final _setextUnderline = RegExp(r'^ {0,3}(?:=+|-+)[ \t]*$');
final _notSetext = RegExp(r'^\s*$|^ {0,3}(?:[-*+>#|]|\d{1,9}[.)]|```|~~~)');

final _webAddress = RegExp(r'^(https?://|mailto:)\S+$');
final _fence = RegExp(r'^\s*(`{3,}|~{3,})');

String _words(String text) => text.replaceAll('￼', '');

bool _isPictureLine(String line) =>
    line.isNotEmpty && line.replaceAll('￼', '').isEmpty;

/// The lines of [text], by index, that are rows of a table, as the note
/// reads them: GFM's, with or without the pipes at either end.
Set<int> _tableRows(String text) {
  if (!text.contains('|')) return const {};
  final tables = MarkdownAnalyzer().analyze(text).tables;
  if (tables.isEmpty) return const {};
  final rows = <int>{};
  var table = 0;
  var lineStart = 0;
  for (var index = 0; table < tables.length; index++) {
    final newline = text.indexOf('\n', lineStart);
    final lineEnd = newline < 0 ? text.length : newline;
    while (table < tables.length && tables[table].end <= lineStart) {
      table++;
    }
    if (table < tables.length && tables[table].start <= lineEnd) {
      rows.add(index);
    }
    if (newline < 0) break;
    lineStart = newline + 1;
  }
  return rows;
}

/// Whether the blank line at [index] of [pasted] stands between a table and
/// another block. A reader of the note's markdown runs a table on to the next
/// blank line, so without it two pasted tables would read as one.
bool _separatesTable(List<String> pasted, int index, Set<int> tableRows) {
  var before = index - 1;
  while (before >= 0 && pasted[before].trim().isEmpty) {
    before--;
  }
  var after = index + 1;
  while (after < pasted.length && pasted[after].trim().isEmpty) {
    after++;
  }
  return before >= 0 &&
      after < pasted.length &&
      (tableRows.contains(before) || tableRows.contains(after));
}

/// A line that can't share its line with other words: a fence, a line
/// written as a table row, a rule, display math, a picture.
bool _standsAlone(String line) {
  final trimmed = line.trimLeft();
  return _isPictureLine(line) ||
      trimmed.startsWith('|') ||
      _fence.hasMatch(line) ||
      trimmed.startsWith(r'$$') ||
      RegExp(r'^([-*_])(\s*\1){2,}\s*$').hasMatch(trimmed);
}

/// The structure of the line a paste lands on.
class _Line {
  _Line._(this._note, this._prefix);

  factory _Line.at(String note, int offset) =>
      _Line._(note, markdownLinePrefix(note, offset));

  final String _note;
  final MarkdownLinePrefix _prefix;

  /// Where the line's words begin, after its structure.
  int get contentStart => _prefix.headingEnd;

  bool get isItem => _prefix.isListItem;

  /// Whether the line is a list item, a quote or a heading — anything with a
  /// kind of its own for pasted words to take on.
  bool get hasStructure =>
      isItem || _prefix.isQuoted || _prefix.headingLevel > 0;

  /// Where [continuation] ends in the note.
  int get continuationEnd => isItem ? _prefix.markerStart : _prefix.quoteEnd;

  /// What a pasted line keeps in front of it to stay in this line's
  /// container: indentation and quote markers.
  String get continuation =>
      _note.substring(_prefix.lineStart, continuationEnd);

  /// The marker for the item [count] after this one.
  String nextMarker(int count) {
    final marker = _note.substring(_prefix.markerStart, _prefix.markerEnd);
    final box = _prefix.isTask && !_prefix.glyph ? '[ ] ' : '';
    if (_prefix.isOrdered) {
      final digits = RegExp(r'^\d+').firstMatch(marker)![0]!;
      final delimiter = marker.substring(digits.length);
      return '${int.parse(digits) + count}$delimiter $box';
    }
    if (marker == '☑') return '☐ ';
    return '$marker $box';
  }

  /// How much of a pasted [line] is its own structure, to cut when it joins
  /// this one.
  int structureOf(String line) =>
      _pastedMarkdownStructure.firstMatch(line)?.end ?? 0;
}

final _pastedMarkdownStructure = RegExp(
  r'^[ \t]*((>[ \t]?)+)?([-*+][ \t]+|\d{1,9}[.)][ \t]+)?(\[[ xX]\][ \t]+)?(#{1,6}[ \t]+)?',
);
