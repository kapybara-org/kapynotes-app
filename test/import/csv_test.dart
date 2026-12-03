import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/import/csv.dart';

void main() {
  group('parseCsv', () {
    test('reads plain rows with LF, CRLF and no final newline', () {
      expect(parseCsv('a,b\n1,2\r\n3,4'), [
        ['a', 'b'],
        ['1', '2'],
        ['3', '4'],
      ]);
    });

    test('reads quoted cells with commas, doubled quotes and line breaks', () {
      final rows = parseCsv(
        'a,b\r\n"x, y","say ""hi"""\r\n"line1\r\nline2",z\r\n',
      );
      expect(rows, [
        ['a', 'b'],
        ['x, y', 'say "hi"'],
        ['line1\r\nline2', 'z'],
      ]);
    });

    test('drops a leading byte order mark', () {
      expect(parseCsv('\uFEFFTYPE,CONTENT\nTASK,Hi'), [
        ['TYPE', 'CONTENT'],
        ['TASK', 'Hi'],
      ]);
    });

    test('keeps empty cells and leaves out empty lines', () {
      expect(parseCsv('a,,c\n\n,,\n"",x\n'), [
        ['a', '', 'c'],
        ['', '', ''],
        ['', 'x'],
      ]);
    });

    test(
      'keeps a quote inside an unquoted cell and a quoted empty last cell',
      () {
        expect(parseCsv('5" pipe,"",""'), [
          ['5" pipe', '', ''],
        ]);
      },
    );

    test('reads a lone CR as a row end and an empty text as no rows', () {
      expect(parseCsv('a\rb'), [
        ['a'],
        ['b'],
      ]);
      expect(parseCsv(''), isEmpty);
    });
  });

  group('CsvTable', () {
    test('finds cells by header name, in any order and any case', () {
      final table = CsvTable(
        parseCsv('Title,KIND,Extra\nOne,TEXT,x\nTwo,NOTE'),
      );
      expect(table.rows, hasLength(2));
      expect(table.rows[0]['kind'], 'TEXT');
      expect(table.rows[0]['TITLE'], 'One');
      expect(table.rows[1]['Kind'], 'NOTE');
    });

    test('gives an empty cell for a missing column or a short row', () {
      final table = CsvTable(parseCsv('a,b\n1'));
      expect(table.rows.single['b'], '');
      expect(table.rows.single['nope'], '');
    });

    test('starts at the header row that isHeader accepts', () {
      final table = CsvTable.parse(
        '"Date: today"\n"Version: 7.1"\n"Status: \n0 Normal"\nFolder Name,Title\nHome,Milk\n',
        isHeader: (cells) => cells.first == 'Folder Name',
      );
      expect(table!.headers, ['Folder Name', 'Title']);
      expect(table.rows.single['Title'], 'Milk');
    });

    test('is null when no row is the header', () {
      expect(
        CsvTable.parse('a,b\n1,2', isHeader: (c) => c.first == 'x'),
        isNull,
      );
      expect(CsvTable.parse(''), isNull);
    });

    test('hasColumns ignores case', () {
      final table = CsvTable(parseCsv('TYPE,Content\n'));
      expect(table.hasColumns(['type', 'CONTENT']), isTrue);
      expect(table.hasColumns(['type', 'date']), isFalse);
    });
  });

  group('firstBytesAsText', () {
    test('reads the start of a file without its byte order mark', () {
      final dir = Directory.systemTemp.createTempSync('kapy-import-test-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/a.csv')
        ..writeAsBytesSync([0xEF, 0xBB, 0xBF, ...'TYPE,CONTENT\n'.codeUnits]);
      expect(firstBytesAsText(file.path, 8), 'TYPE,');
      expect(firstBytesAsText(file.path), 'TYPE,CONTENT\n');
      expect(firstBytesAsText('${dir.path}/missing.csv'), isNull);
    });
  });
}
