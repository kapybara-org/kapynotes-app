import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/one_copy.dart';

/// Another copy of Kapy Notes, as far as the lock can tell: a separate
/// process holding the same file's lock, the way the operating system sees
/// it. It lets go when told to, after [holdFor], or when it is killed.
class _OtherCopy {
  _OtherCopy._(this._process, this.exited);

  final Process _process;
  final Future<int> exited;

  static Future<_OtherCopy> holding(
    Directory directory,
    Directory scratch, {
    Duration? holdFor,
  }) async {
    final script = File('${scratch.path}/hold_lock.dart')
      ..writeAsStringSync('''
import 'dart:io';
Future<void> main(List<String> args) async {
  final file = await File(args[0]).open(mode: FileMode.append);
  await file.lock(FileLock.exclusive);
  stdout.writeln('held');
  await stdout.flush();
  final ms = int.parse(args[1]);
  if (ms >= 0) {
    await Future<void>.delayed(Duration(milliseconds: ms));
    exit(0);
  }
  await stdin.drain<void>();
}
''');
    final root = Platform.environment['FLUTTER_ROOT']!;
    final dart =
        '$root/bin/cache/dart-sdk/bin/dart${Platform.isWindows ? '.exe' : ''}';
    final process = await Process.start(dart, [
      script.path,
      '${directory.path}/${OneCopy.fileName}',
      '${holdFor?.inMilliseconds ?? -1}',
    ]);
    final lines = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    await lines.firstWhere((line) => line == 'held');
    return _OtherCopy._(process, process.exitCode);
  }

  /// Ends it as a crash or a forced restart would: no chance to let go.
  Future<void> kill() async {
    _process.kill(ProcessSignal.sigkill);
    await exited;
  }
}

void main() {
  late Directory scratch;
  late Directory notes;

  setUp(() {
    scratch = Directory.systemTemp.createTempSync('one_copy');
    notes = Directory('${scratch.path}/notes')..createSync();
  });

  tearDown(() async {
    await OneCopy.release();
    scratch.deleteSync(recursive: true);
  });

  test('the first copy takes the lock at once, and keeps it', () async {
    final waited = Stopwatch()..start();
    expect(await OneCopy.take(notes), OneCopyLock.ours);
    expect(waited.elapsed, lessThan(const Duration(seconds: 1)));
    expect(File('${notes.path}/${OneCopy.fileName}').existsSync(), isTrue);
    expect(await OneCopy.take(notes), OneCopyLock.ours);
  });

  test('a second copy finds the first, once the wait is over', () async {
    final other = await _OtherCopy.holding(notes, scratch);
    addTearDown(other.kill);
    final waited = Stopwatch()..start();

    expect(
      await OneCopy.take(notes, wait: const Duration(seconds: 1)),
      OneCopyLock.elsewhere,
    );
    expect(waited.elapsed, greaterThanOrEqualTo(const Duration(seconds: 1)));
  });

  test('a copy an update or a restart replaces is waited for, '
      'and the new one opens', () async {
    // The old copy is still quitting when the new one starts.
    final old = await _OtherCopy.holding(
      notes,
      scratch,
      holdFor: const Duration(seconds: 2),
    );
    addTearDown(old.kill);

    expect(await OneCopy.take(notes), OneCopyLock.ours);
    expect(await old.exited, 0);
  });

  test('a copy that crashed never locks anyone out', () async {
    final crashed = await _OtherCopy.holding(notes, scratch);
    await crashed.kill();

    final waited = Stopwatch()..start();
    expect(await OneCopy.take(notes), OneCopyLock.ours);
    expect(waited.elapsed, lessThan(const Duration(seconds: 1)));
  });

  test('where no lock can be made, the copy opens as before', () async {
    // A folder that can't be made, as on a read-only disk.
    final blocked = File('${scratch.path}/a-file')..writeAsStringSync('');
    expect(
      await OneCopy.take(Directory('${blocked.path}/notes')),
      OneCopyLock.unavailable,
    );
  });

  test('only a Mac can bring the other copy forward', () async {
    if (Platform.isMacOS) return;
    expect(await OneCopy.showOther(), isFalse);
    expect(await OneCopy.askStaying(), isFalse);
  });

  group('asking the copy that has the lock whether it is staying', () {
    test('a yes at the first ask ends the wait at once', () async {
      final other = await _OtherCopy.holding(notes, scratch);
      addTearDown(other.kill);
      var asked = 0;
      final waited = Stopwatch()..start();

      final lock = await OneCopy.take(
        notes,
        staying: () async {
          asked++;
          return true;
        },
      );

      expect(lock, OneCopyLock.elsewhere);
      expect(asked, 1);
      expect(waited.elapsed, lessThan(const Duration(milliseconds: 500)));
    });

    test('a late yes ends the wait at the next ask', () async {
      final other = await _OtherCopy.holding(notes, scratch);
      addTearDown(other.kill);
      var asked = 0;
      final waited = Stopwatch()..start();

      final lock = await OneCopy.take(
        notes,
        askEvery: const Duration(milliseconds: 400),
        staying: () async => ++asked >= 3,
      );

      expect(lock, OneCopyLock.elsewhere);
      expect(asked, 3);
      expect(
        waited.elapsed,
        greaterThanOrEqualTo(const Duration(milliseconds: 800)),
      );
      expect(waited.elapsed, lessThan(const Duration(seconds: 3)));
    });

    test('no answer, as from a copy that is quitting or frozen, waits as '
        'before and asks each second', () async {
      final other = await _OtherCopy.holding(notes, scratch);
      addTearDown(other.kill);
      var asked = 0;
      final waited = Stopwatch()..start();

      final lock = await OneCopy.take(
        notes,
        wait: const Duration(milliseconds: 2500),
        staying: () async {
          asked++;
          return false;
        },
      );

      expect(lock, OneCopyLock.elsewhere);
      expect(
        waited.elapsed,
        greaterThanOrEqualTo(const Duration(milliseconds: 2500)),
      );
      expect(asked, 3);
    });

    test('a copy that goes away without answering leaves the lock to this '
        'one', () async {
      final quitting = await _OtherCopy.holding(
        notes,
        scratch,
        holdFor: const Duration(milliseconds: 1500),
      );
      addTearDown(quitting.kill);
      var asked = 0;

      final lock = await OneCopy.take(
        notes,
        staying: () async {
          asked++;
          return false;
        },
      );

      expect(lock, OneCopyLock.ours);
      expect(asked, greaterThanOrEqualTo(1));
      expect(await quitting.exited, 0);
    });

    test('a copy that holds the lock with nothing to ask, such as one older '
        'than 1.39.2, is waited for as before', () async {
      final other = await _OtherCopy.holding(notes, scratch);
      addTearDown(other.kill);
      final waited = Stopwatch()..start();

      expect(
        await OneCopy.take(notes, wait: const Duration(seconds: 1)),
        OneCopyLock.elsewhere,
      );
      expect(waited.elapsed, greaterThanOrEqualTo(const Duration(seconds: 1)));
    });
  });
}
