import '../print/note_print.dart';
import '../ui/editor/markdown_syntax.dart' show MarkdownCellAlign;

/// Writes [note] as plain text: its words, top to bottom, with what only
/// formatting showed (lists, tasks, quotes, tables, pictures) spelt out in
/// characters any text editor shows.
String renderNotePlainText(NotePrint note) {
  final out = <String>[
    if (note.titleText.isNotEmpty) note.titleText,
    note.dateLine,
    '',
  ];
  for (final block in note.blocks) {
    switch (block) {
      case PrintLine():
        out.add(_line(block));
      case PrintTable():
        out.addAll(_table(block));
      case PrintCode(:final lines):
        out.addAll([for (final line in lines) '    $line'.trimRight()]);
      case PrintRule():
        out.add('----------');
      case PrintFormula(:final tex):
        out.add(tex);
      case PrintImage():
        out.add('[Picture]');
      case PrintAttachment(:final label, :final words):
        out.add('[$label]');
        if (words != null) out.add(words);
      case PrintDrawing():
        out.add('[Drawing]');
    }
  }
  while (out.length > 3 && out.last.trim().isEmpty) {
    out.removeLast();
  }
  return '${out.join('\n')}\n';
}

String _line(PrintLine line) {
  final words = _words(line.runs);
  final marker = switch (line.marker) {
    PrintBullet() => '- ',
    PrintNumber(:final label) => '$label ',
    PrintCheckbox(:final checked) => checked ? '[x] ' : '[ ] ',
    null => '',
  };
  final indent = line.marker == null ? '' : '  ' * line.depth;
  final quote = '> ' * line.quote;
  final result = line.result == null ? '' : ' → ${line.result!.text}';
  return '$quote$indent$marker$words$result'.trimRight();
}

/// A link's words, then where it goes when they don't say.
String _words(List<PrintRun> runs) {
  final out = StringBuffer();
  for (final (index, run) in runs.indexed) {
    out.write(run.text);
    final address = run.address;
    if (address != null &&
        (index == runs.length - 1 || runs[index + 1].address != address)) {
      out.write(' ($address)');
    }
  }
  return out.toString();
}

/// The table in columns lined up with spaces, a rule under the header row,
/// and each column's words to the side it's aligned to.
List<String> _table(PrintTable table) {
  final columns = table.columns;
  final cells = [
    for (final row in table.rows)
      [
        for (var column = 0; column < columns; column++)
          column < row.length
              ? _words(row[column]).replaceAll(RegExp(r'\s+'), ' ').trim()
              : '',
      ],
  ];
  final widths = List<int>.filled(columns, 1);
  for (final row in cells) {
    for (final (column, cell) in row.indexed) {
      if (cell.runes.length > widths[column]) {
        widths[column] = cell.runes.length;
      }
    }
  }
  String pad(String cell, int column) {
    final room = widths[column] - cell.runes.length;
    final align = column < table.aligns.length
        ? table.aligns[column]
        : MarkdownCellAlign.start;
    return switch (align) {
      MarkdownCellAlign.end => '${' ' * room}$cell',
      MarkdownCellAlign.center =>
        '${' ' * (room ~/ 2)}$cell${' ' * (room - room ~/ 2)}',
      _ => '$cell${' ' * room}',
    };
  }

  return [
    for (final (index, row) in cells.indexed) ...[
      [
        for (final (column, cell) in row.indexed) pad(cell, column),
      ].join('  ').trimRight(),
      if (index == 0) [for (final width in widths) '-' * width].join('  '),
    ],
  ];
}
