import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/data_version.dart';

void main() {
  late Directory notes;
  File mark() => File('${notes.path}/${DataVersionMark.fileName}');
  Map<String, Object?> read() =>
      jsonDecode(mark().readAsStringSync()) as Map<String, Object?>;

  setUp(() => notes = Directory.systemTemp.createTempSync('data_version'));
  tearDown(() => notes.deleteSync(recursive: true));

  test('notes with no mark yet are marked with this copy', () async {
    expect(
      await DataVersionMark.check(notes, app: '1.40.0'),
      isA<DataVersionOk>(),
    );
    expect(read(), {'dataVersion': kDataVersion, 'app': '1.40.0'});
  });

  test('an older or an equal copy opens them, and says it did', () async {
    mark().writeAsStringSync(jsonEncode({'dataVersion': 1, 'app': '1.41.0'}));

    expect(
      await DataVersionMark.check(notes, app: '1.40.0', dataVersion: 2),
      isA<DataVersionOk>(),
    );
    expect(read(), {'dataVersion': 2, 'app': '1.40.0'});

    // Going back a version that stores the same way opens them too.
    expect(
      await DataVersionMark.check(notes, app: '1.39.0', dataVersion: 2),
      isA<DataVersionOk>(),
    );
    expect(read(), {'dataVersion': 2, 'app': '1.39.0'});
  });

  test(
    'notes from a newer data version are left exactly as they are',
    () async {
      const written = '{"dataVersion":3,"app":"1.44.0"}';
      mark().writeAsStringSync(written);

      final check = await DataVersionMark.check(
        notes,
        app: '1.40.0',
        dataVersion: 2,
      );

      expect(check, isA<DataVersionNewer>());
      check as DataVersionNewer;
      expect(check.dataVersion, 3);
      expect(check.app, '1.44.0');
      expect(mark().readAsStringSync(), written);
      expect(notes.listSync(), hasLength(1));
    },
  );

  test('a mark that can\'t be read counts as the first data version', () async {
    for (final damaged in ['', 'not json', '[]', '{"dataVersion":"2"}']) {
      mark().writeAsStringSync(damaged);
      expect(
        await DataVersionMark.check(notes, app: '1.40.0'),
        isA<DataVersionOk>(),
        reason: damaged,
      );
      expect(read()['dataVersion'], kDataVersion, reason: damaged);
    }
  });

  test('a mark that can\'t be written still lets the copy open', () async {
    final blocked = File('${notes.path}/a-file')..writeAsStringSync('');
    expect(
      await DataVersionMark.check(
        Directory('${blocked.path}/notes'),
        app: '1.40.0',
      ),
      isA<DataVersionOk>(),
    );
  });
}
