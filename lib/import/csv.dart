import 'dart:convert';
import 'dart:io';

/// The first [count] bytes of the file at [path] read as UTF-8 text without
/// its byte order mark, for telling an app's export from its first bytes;
/// null when the file can't be opened.
String? firstBytesAsText(String path, [int count = 512]) {
  try {
    final file = File(path).openSync();
    try {
      final text = utf8.decode(file.readSync(count), allowMalformed: true);
      return text.startsWith('\uFEFF') ? text.substring(1) : text;
    } finally {
      file.closeSync();
    }
  } on FileSystemException {
    return null;
  }
}

/// Reads RFC 4180 CSV: quoted cells, doubled quotes, line breaks inside
/// quotes, CRLF or LF row ends, and a leading byte order mark. Lines with
/// nothing on them are left out.
List<List<String>> parseCsv(String text) {
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  var started = false;

  void endCell() {
    row.add(cell.toString());
    cell.clear();
    started = false;
  }

  void endRow() {
    endCell();
    if (row.length > 1 || row.first.isNotEmpty) rows.add(row);
    row = <String>[];
  }

  final length = text.length;
  var i = text.startsWith('\uFEFF') ? 1 : 0;
  while (i < length) {
    final c = text[i];
    if (quoted) {
      if (c != '"') {
        cell.write(c);
      } else if (i + 1 < length && text[i + 1] == '"') {
        cell.write('"');
        i++;
      } else {
        quoted = false;
      }
    } else if (c == '"' && !started) {
      quoted = true;
      started = true;
    } else if (c == ',') {
      endCell();
    } else if (c == '\r' || c == '\n') {
      if (c == '\r' && i + 1 < length && text[i + 1] == '\n') i++;
      endRow();
    } else {
      cell.write(c);
      started = true;
    }
    i++;
  }
  if (started || cell.isNotEmpty || row.isNotEmpty) endRow();
  return rows;
}

/// One row of a [CsvTable], its cells read by the header's names.
class CsvRow {
  const CsvRow._(this._columns, this.cells);

  final Map<String, int> _columns;
  final List<String> cells;

  /// The cell under [column] (any capitals), or '' when the row has no such
  /// column or is shorter than the header.
  String operator [](String column) {
    final index = _columns[column.trim().toLowerCase()];
    return index == null || index >= cells.length ? '' : cells[index];
  }
}

/// Parsed CSV whose columns are found by header name, never by position.
class CsvTable {
  /// Reads [records] with the header at [headerAt]; the rows before it are
  /// left out.
  CsvTable(List<List<String>> records, {int headerAt = 0})
    : headers = [for (final name in records[headerAt]) name.trim()] {
    final columns = <String, int>{};
    for (var i = 0; i < headers.length; i++) {
      columns.putIfAbsent(headers[i].toLowerCase(), () => i);
    }
    rows = [
      for (final cells in records.skip(headerAt + 1)) CsvRow._(columns, cells),
    ];
  }

  /// Reads [text], whose header row is the first one that [isHeader] accepts;
  /// null when there is none.
  static CsvTable? parse(
    String text, {
    bool Function(List<String> cells)? isHeader,
  }) {
    final records = parseCsv(text);
    final at = isHeader == null ? 0 : records.indexWhere(isHeader);
    return at < 0 || records.isEmpty ? null : CsvTable(records, headerAt: at);
  }

  final List<String> headers;
  late final List<CsvRow> rows;

  bool hasColumns(Iterable<String> names) {
    final lower = {for (final h in headers) h.toLowerCase()};
    return names.every((name) => lower.contains(name.toLowerCase()));
  }
}
