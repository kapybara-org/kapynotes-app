import 'package:flutter/services.dart' show TextRange;

import '../crdt/anchor.dart';
import '../crdt/node_id.dart';
import '../crdt/note_doc.dart';
import '../ui/editor/markdown_syntax.dart';

/// One checklist line in a note: `☐`/`☑` or markdown `- [ ]`/`- [x]`.
class TaskLine {
  const TaskLine({
    required this.start,
    required this.end,
    required this.textStart,
    required this.done,
  });

  /// Offset of the line's first character, and of the newline that ends it
  /// (or the end of the note).
  final int start;
  final int end;

  /// Offset of the first character after the box: what a task is anchored
  /// to, because ticking replaces the box and leaves this alone.
  final int textStart;
  final bool done;
}

final RegExp _box = RegExp(r'^[ \t]*(?:([☐☑])|[-*+] \[([ xX])\])[ \t]+(?=\S)');

/// Every checklist line in [text] with words after its box, in order, but
/// for those the editor draws as code: inside a fenced or indented code
/// block, closed or not, in a list or a quote, a line is text. Everything
/// that reads tasks reads them here, so none of them disagrees with the
/// editor about which lines are tasks.
List<TaskLine> taskLines(String text) => readTaskLines(text).tasks;

/// [text]'s checklist lines: the [taskLines] it holds, and those that would
/// be tasks but for being drawn as code. A task's record whose line is in
/// code waits there untouched, for the line to come out again; see
/// [TaskIndex.reconcileNote].
///
/// The last text's lines are kept: an open note asks for them several times
/// each time it is drawn, and a pinch draws it anew at every size.
({List<TaskLine> tasks, List<TaskLine> inCode}) readTaskLines(String text) {
  final last = _lastRead;
  if (last != null && identical(last.text, text)) return last.lines;
  final lines = _readTaskLines(text);
  _lastRead = (text: text, lines: lines);
  return lines;
}

({String text, ({List<TaskLine> tasks, List<TaskLine> inCode}) lines})?
_lastRead;

({List<TaskLine> tasks, List<TaskLine> inCode}) _readTaskLines(String text) {
  final lines = <TaskLine>[];
  var indented = false;
  var fenceAbove = false;
  var fenced = false;
  var start = 0;
  while (start <= text.length) {
    var end = text.indexOf('\n', start);
    if (end < 0) end = text.length;
    final match = _box.firstMatch(text.substring(start, end));
    if (match == null) {
      fenceAbove = fenceAbove || _opensWithFence(text, start, end);
    } else {
      final glyph = match.group(1);
      indented = indented || _indentWidth(text, start) >= 4;
      fenced = fenced || fenceAbove;
      lines.add(
        TaskLine(
          start: start,
          end: end,
          textStart: start + match.end,
          done: glyph != null ? glyph == '☑' : match.group(2) != ' ',
        ),
      );
    }
    start = end + 1;
  }
  // A line is code only below a fence or indented four columns past where
  // its block's words start, so a note with no task line below a fence or
  // indented that far, which is nearly every note, is never parsed.
  if (lines.isEmpty || !(indented || fenced)) {
    return (tasks: lines, inCode: const []);
  }
  final code = _codeBlocksOf(text);
  if (code.isEmpty) return (tasks: lines, inCode: const []);
  final tasks = <TaskLine>[];
  final inCode = <TaskLine>[];
  var block = 0;
  for (final line in lines) {
    while (block < code.length && code[block].end <= line.start) {
      block++;
    }
    final drawnAsCode = block < code.length && code[block].start < line.end;
    (drawnAsCode ? inCode : tasks).add(line);
  }
  return (tasks: tasks, inCode: inCode);
}

/// Whether the line from [start] to [end] could open a fence: three
/// backticks or tildes where its words start, after any indentation, quote
/// markers and list markers, which is the only place a fence can open.
bool _opensWithFence(String text, int start, int end) {
  bool space(int at) =>
      at < end && (text.codeUnitAt(at) == 0x20 || text.codeUnitAt(at) == 0x09);
  var i = start;
  while (i < end) {
    final unit = text.codeUnitAt(i);
    if (unit == 0x20 || unit == 0x09 || unit == 0x3E) {
      i++;
    } else if ((unit == 0x2D || unit == 0x2A || unit == 0x2B) && space(i + 1)) {
      i += 2;
    } else if (unit >= 0x30 && unit <= 0x39) {
      var digit = i;
      while (digit < end &&
          text.codeUnitAt(digit) >= 0x30 &&
          text.codeUnitAt(digit) <= 0x39) {
        digit++;
      }
      if (digit >= end ||
          (text.codeUnitAt(digit) != 0x2E && text.codeUnitAt(digit) != 0x29) ||
          !space(digit + 1)) {
        return false;
      }
      i = digit + 2;
    } else {
      return (unit == 0x60 || unit == 0x7E) &&
          i + 2 < end &&
          text.codeUnitAt(i + 1) == unit &&
          text.codeUnitAt(i + 2) == unit;
    }
  }
  return false;
}

/// How many columns of spaces and tabs open the line at [start], a tab
/// reaching the next multiple of four as it does for the parser.
int _indentWidth(String text, int start) {
  var width = 0;
  for (var i = start; i < text.length; i++) {
    final unit = text.codeUnitAt(i);
    if (unit == 0x20) {
      width++;
    } else if (unit == 0x09) {
      width += 4 - width % 4;
    } else {
      break;
    }
  }
  return width;
}

/// [markdownCodeBlocks] of the notes read last that hold a fence or an
/// indented task, by their text: the notes list, Tasks, Kapy AI and the
/// index each read the same notes again and again.
final Map<String, List<TextRange>> _codeBlocksRead = {};

List<TextRange> _codeBlocksOf(String text) {
  final known = _codeBlocksRead.remove(text);
  final blocks = known ?? markdownCodeBlocks(text);
  _codeBlocksRead[text] = blocks;
  if (_codeBlocksRead.length > 1024) {
    _codeBlocksRead.remove(_codeBlocksRead.keys.first);
  }
  return blocks;
}

/// A task's anchor as it is written into its record: `replica:counter`.
String anchorKey(NoteDoc doc, TaskLine line) =>
    doc.anchorAt(line.textStart + 1).id!.key;

/// Which of [lines], [taskLines] of [doc]'s text, the task anchored at
/// [anchor] is on; -1 once its line has gone, or while the anchor names a
/// character this document has not received yet, or one this build cannot
/// read.
int taskLineIndex(NoteDoc doc, List<TaskLine> lines, String anchor) {
  final parsed = parseAnchor(anchor);
  if (parsed == null || !doc.knows(parsed)) return -1;
  final offset = doc.lineOffsetOf(parsed);
  if (offset == null) return -1;
  var low = 0;
  var high = lines.length;
  while (low < high) {
    final middle = (low + high) ~/ 2;
    if (lines[middle].start <= offset) {
      low = middle + 1;
    } else {
      high = middle;
    }
  }
  return low > 0 && offset <= lines[low - 1].end ? low - 1 : -1;
}

/// The anchor a record names, or null for one this build cannot read.
Anchor? parseAnchor(String key) {
  final split = key.lastIndexOf(':');
  final counter = int.tryParse(key.substring(split + 1));
  if (split <= 0 || counter == null) return null;
  return Anchor(NodeId(key.substring(0, split), counter));
}
