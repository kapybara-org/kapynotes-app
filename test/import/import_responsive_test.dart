import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/import/sources/evernote.dart';
import 'package:kapy_notes/import/sources/markdown.dart';

import 'enex_generator.dart';

/// Reads with a 4 ms timer running beside it. A read that never lets the event
/// loop turn leaves the timer silent for all of it, which is a frozen window;
/// one that yields between notes lets it fire every few milliseconds.
Future<void> expectResponsive(Future<ImportRead> Function() read) async {
  var ticks = 0;
  final timer = Timer.periodic(const Duration(milliseconds: 4), (_) => ticks++);
  final watch = Stopwatch()..start();
  final result = await read();
  timer.cancel();
  await result.cleanUp?.call();
  expect(result.notes, isNotEmpty);
  expect(
    ticks,
    greaterThan(watch.elapsedMilliseconds / 40),
    reason:
        'the event loop turned $ticks times in ${watch.elapsedMilliseconds} ms',
  );
}

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('import-responsive');
  });

  tearDown(() => temp.delete(recursive: true));

  test('reading a big .enex keeps the event loop turning', () async {
    final file = writeEnex('${temp.path}/Big.enex', 3000);
    await expectResponsive(
      () => EvernoteSource().read([ImportInput(file.path)]),
    );
  });

  test(
    'reading a big folder of Markdown keeps the event loop turning',
    () async {
      final folder = Directory('${temp.path}/notes')..createSync();
      for (var i = 0; i < 3000; i++) {
        File('${folder.path}/n$i.md').writeAsStringSync(
          '# Note $i\n\nSome **text** for note $i.\n\n- one\n- two\n',
        );
      }
      await expectResponsive(
        () => MarkdownSource().read([ImportInput(folder.path)]),
      );
    },
  );
}
