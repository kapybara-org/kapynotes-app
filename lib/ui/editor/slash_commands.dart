import 'package:flutter/services.dart';

/// Everything the editor's slash menu can do.
///
/// These are commands, not document nodes. Kapy Notes remains one editable
/// string; a command either changes the current line, inserts ordinary text,
/// or enters an attachment through the editor's existing path.
enum SlashCommandType {
  checklist,
  bulletedList,
  image,
  voiceNote,
  table,
  divider,
  video,
  file,
  numberedList,
  quote,
  codeBlock,
  heading1,
  heading2,
  heading3,
  formula,
  camera,
}

/// A chosen command. Tables carry the size picked in the menu.
class SlashCommandChoice {
  const SlashCommandChoice(this.type) : tableRows = null, tableColumns = null;

  const SlashCommandChoice.table({required int rows, required int columns})
    : type = SlashCommandType.table,
      tableRows = rows,
      tableColumns = columns;

  final SlashCommandType type;
  final int? tableRows;
  final int? tableColumns;
}

/// The slash-led part of the current line that acts as a command search.
class SlashCommandInvocation {
  const SlashCommandInvocation({required this.range, required this.query});

  final TextRange range;
  final String query;
}

final _slashQuery = RegExp(r'^[\p{L}\p{N} _-]*$', unicode: true);

/// A list item's marker, written plain or in Markdown, after its indent.
final _listMarker = RegExp(
  r'^([ \t]*)(?:[☐☑•◦▪] |[-*+] (?:\[[ xX]\] )?|\d{1,9}[.)] )$',
);

/// Where the marker of the list item [slash] begins, when the `/` at [slash]
/// is the first thing in that item, or null when it is not in one.
int? slashListItemStart(String text, int slash) {
  final lineStart = slash == 0 ? 0 : text.lastIndexOf('\n', slash - 1) + 1;
  final marker = _listMarker.firstMatch(text.substring(lineStart, slash));
  return marker == null ? null : lineStart + marker.group(1)!.length;
}

/// Finds a slash command only when `/` begins the current line, or the
/// list item on it, as `☐ /` does.
///
/// Division is the app's primary language, so a slash after any other
/// character must remain an operator. Requiring the caret at the end of the
/// line also prevents moving through an existing `/something` line from
/// unexpectedly raising a menu.
SlashCommandInvocation? slashCommandInvocation(TextEditingValue value) {
  final selection = value.selection;
  if (!selection.isValid || !selection.isCollapsed) return null;
  final caret = selection.extentOffset;
  if (caret < 0 || caret > value.text.length) return null;

  final lineStart = caret == 0
      ? 0
      : value.text.lastIndexOf('\n', caret - 1) + 1;
  final nextLine = value.text.indexOf('\n', lineStart);
  final lineEnd = nextLine < 0 ? value.text.length : nextLine;
  if (caret != lineEnd || lineStart >= lineEnd) return null;
  var slash = lineStart;
  if (value.text.codeUnitAt(slash) != 0x2F) {
    slash = value.text.indexOf('/', lineStart);
    if (slash < 0 ||
        slash >= caret ||
        slashListItemStart(value.text, slash) == null) {
      return null;
    }
  }

  final query = value.text.substring(slash + 1, caret);
  if (query.length > 48 || !_slashQuery.hasMatch(query)) return null;
  return SlashCommandInvocation(
    range: TextRange(start: slash, end: caret),
    query: query,
  );
}

/// Plain GFM source for a simple table.
///
/// [rows] counts the rows under the header, the ones the size picker shows.
/// The header and Markdown's delimiter row come on top of them. The header
/// cells are written empty: the editor shows what each is for in grey, which
/// is never saved, so typing fills a header rather than adding to a label.
String markdownTableTemplate({required int rows, required int columns}) {
  final rowCount = rows.clamp(1, 6);
  final columnCount = columns.clamp(1, 6);
  String row(Iterable<String> cells) => '| ${cells.join(' | ')} |';

  return [
    row(List.filled(columnCount, '')),
    row(List.filled(columnCount, '---')),
    for (var index = 0; index < rowCount; index++)
      row(List.filled(columnCount, '')),
  ].join('\n');
}

/// Replaces a command search (or a collapsed insertion point) in one edit.
TextEditingValue replaceSlashCommandRange(
  TextEditingValue value,
  TextRange range,
  String replacement, {
  TextSelection? selection,
}) {
  if (!range.isValid || range.start < 0 || range.end > value.text.length) {
    return value;
  }
  return TextEditingValue(
    text: value.text.replaceRange(range.start, range.end, replacement),
    selection:
        selection ??
        TextSelection.collapsed(offset: range.start + replacement.length),
  );
}

/// Inserts a block without splicing it into the middle of surrounding prose.
///
/// A slash command already occupies its own line and therefore needs no
/// padding. The mobile insert button can be used in the middle of a line, so
/// that path receives the one newline needed on either side. [selectionInBlock]
/// is relative to [block], before those boundary newlines are added.
TextEditingValue replaceWithSlashCommandBlock(
  TextEditingValue value,
  TextRange range,
  String block, {
  TextSelection? selectionInBlock,
}) {
  if (!range.isValid || range.start < 0 || range.end > value.text.length) {
    return value;
  }
  final leading = range.start > 0 && value.text[range.start - 1] != '\n'
      ? '\n'
      : '';
  final trailing =
      range.end < value.text.length && value.text[range.end] != '\n'
      ? '\n'
      : '';
  final replacement = '$leading$block$trailing';
  final selection = selectionInBlock;
  return replaceSlashCommandRange(
    value,
    range,
    replacement,
    selection: selection == null
        ? null
        : TextSelection(
            baseOffset: range.start + leading.length + selection.baseOffset,
            extentOffset: range.start + leading.length + selection.extentOffset,
            affinity: selection.affinity,
            isDirectional: selection.isDirectional,
          ),
  );
}
