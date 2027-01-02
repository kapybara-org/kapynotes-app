import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/diagnostics/crash_box.dart';
import 'package:kapy_notes/diagnostics/crash_send.dart';
import 'package:kapy_notes/diagnostics/crash_text.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Planted in a note path, a name, and an error. It must not appear in the
/// bytes that would be sent, nor in the lines the person is shown.
const phrase = 'unique-phrase-z9q';

void main() {
  test('a secret in an error, a note path and a name is not sent', () {
    final error = FormatException('note titled $phrase');
    final stack = StackTrace.fromString('''
#0      $phrase (package:kapynotes/main.dart:12:3)
#1      load (file:///home/$phrase/Notes/$phrase.md:1:1)
#2      Future.then (dart:async/future.dart:20:5)
''');
    final report = crashFromError(
      kind: 'start',
      error: error,
      stack: stack,
      system: 'linux',
      version: '1.44.0',
      os: 'Linux 6.8.0-40-generic #41-Ubuntu SMP',
    );
    expect(report.type, 'FormatException');
    expect(report.code, 'format');
    expect(report.frames.map((frame) => frame.module), ['main.dart', 'future.dart']);
    expect(report.os, '6.8.0');
    _absent(report);
  });

  test('a Java message, an ANR subject and a tombstone path are not sent', () {
    final trace = '''
java.lang.RuntimeException: $phrase in the note
	at com.kapybara.kapynotes.MainActivity.onCreate(MainActivity.kt:42)
	at android.app.Activity.performCreate(Activity.java:8000)
Subject: $phrase
  | group="main" sCount=1
  at com.kapybara.kapynotes.Editor.onDraw(Editor.kt:9)
    #00 pc 000000000001a2b3  /data/app/$phrase/lib/arm64/libapp.so (BuildId: abcdef0123456789)
    #01 pc 00000010  /home/$phrase/not-a-library
''';
    final report = crashFromNative(
      {
        'kind': 'native',
        'signal': 'SIGSEGV',
        'message': phrase,
        'path': '/home/$phrase/notes',
        'title': phrase,
        'trace': trace,
      },
      system: 'android',
      version: '1.44.0',
      os: '14',
    );
    expect(report, isNotNull);
    expect(
      report!.frames.map((frame) => '${frame.module}+${frame.offset}'),
      ['MainActivity.kt+2a', 'Activity.java+1f40', 'Editor.kt+9', 'libapp.so+1a2b3'],
    );
    expect(report.frames[3].build, 'abcdef0123456789');
    _absent(report);
  });

  test('a native record with a path for a module drops that frame', () {
    final report = crashFromNative(
      {
        'id': '11111111-1111-4111-8111-111111111111',
        'kind': 'native',
        'signal': 'SIGSEGV',
        'frames': [
          {'module': '/home/$phrase/libapp.so', 'offset': '1a2b'},
          {'module': 'libflutter.so', 'offset': '0x00c0'},
        ],
      },
      system: 'linux',
      version: '1.44.0',
      os: '6.8.0',
    );
    expect(report!.frames, hasLength(1));
    expect(report.frames.single.module, 'libflutter.so');
    expect(report.frames.single.offset, 'c0');
    expect(report.toJson().keys, isNot(contains('message')));
    _absent(report);
  });

  test('the lines show every value that is sent', () {
    final report = CrashReport(
      id: '11111111-1111-4111-8111-111111111111',
      kind: 'closed',
      system: 'linux',
      version: '1.44.0',
      os: '6.8.0',
      type: 'FormatException',
      code: 'format',
      build: 'abcdef01',
      frames: const [CrashFrame(module: 'libapp.so', offset: '1a2b')],
      quiet: const [
        CrashQuiet(type: 'StateError', code: 'state', count: 2, frames: []),
      ],
      reply: 'ada@example.com',
    );
    final lines = crashLines(report).join('\n');
    for (final value in _values(report.toJson())) {
      if (value == 'closed' || value == 'linux') continue;
      expect(lines, contains(value), reason: value);
    }
    expect(lines, contains('The app closed'));
    expect(lines, contains('Linux'));
  });

  test('a file exception keeps its type and drops the path in its message', () {
    final error = FileSystemException('open failed', '/home/$phrase/notes.md');
    final quiet = crashQuietFrom(error, StackTrace.fromString('#0 open (dart:io/file.dart:4:2)'));
    expect(quiet!.type, 'FileSystemException');
    expect(quiet.code, 'io');
    expect(jsonEncode(quiet.toJson()), isNot(contains(phrase)));
  });

  test('the box on disk does not keep the phrase', () async {
    final dir = await Directory.systemTemp.createTemp('crash-box-');
    addTearDown(() => dir.delete(recursive: true));
    final box = CrashBox(
      directory: dir,
      system: 'linux',
      version: '1.44.0',
      os: '6.8.0',
    );
    box.note(FormatException(phrase), StackTrace.fromString('#0 bad (package:kapynotes/app.dart:3:1)'));
    box.writeStart(FormatException('title $phrase'), StackTrace.empty);
    await box.save();
    final onDisk = dir
        .listSync(recursive: true)
        .whereType<File>()
        .map((file) => file.readAsStringSync())
        .join('\n');
    expect(onDisk, isNot(contains(phrase)));
    expect(box.quiet.single.type, 'FormatException');
    expect(box.quiet.single.code, 'format');
  });

  test('the same crash is offered once, and a missing route is quiet', () async {
    final dir = await Directory.systemTemp.createTemp('crash-box-');
    addTearDown(() => dir.delete(recursive: true));
    final box = CrashBox(
      directory: dir,
      system: 'linux',
      version: '1.44.0',
      os: '6.8.0',
    );
    final report = crashFromError(
      kind: 'closed',
      error: StateError(phrase),
      system: 'linux',
      version: '1.44.0',
      os: '6.8.0',
      id: '22222222-2222-4222-8222-222222222222',
    );
    box.add(report);
    box.add(report);
    expect(box.pending, hasLength(1));
    await box.dismiss(report.id);
    box.add(report);
    expect(box.pending, isEmpty);

    final sent = <String>[];
    final client = MockClient((request) async {
      sent.add(request.body);
      expect(request.body, isNot(contains(phrase)));
      return http.Response('', 404);
    });
    final result = await postCrash(report, client: client);
    expect(result, CrashSend.dropped);
    expect(sent, hasLength(1));
    client.close();
  });

  test('an offline send stays queued and a later open sends it', () async {
    final dir = await Directory.systemTemp.createTemp('crash-box-');
    addTearDown(() => dir.delete(recursive: true));
    final box = CrashBox(
      directory: dir,
      system: 'linux',
      version: '1.44.0',
      os: '6.8.0',
    );
    final report = crashFromError(
      kind: 'closed',
      error: StateError('closed'),
      system: 'linux',
      version: '1.44.0',
      os: '6.8.0',
      id: '33333333-3333-4333-8333-333333333333',
    );
    await box.queue(report);
    var calls = 0;
    await flushCrashes(box.queued, (id, result) async {
      if (result == CrashSend.sent) await box.dropQueued(id);
    }, post: (_) async {
      calls += 1;
      return calls == 1 ? CrashSend.later : CrashSend.sent;
    });
    expect(box.queued, hasLength(1));
    await flushCrashes(box.queued, (id, result) async {
      if (result == CrashSend.sent) await box.dropQueued(id);
    }, post: (_) async => CrashSend.sent);
    expect(box.queued, isEmpty);
  });

  test('quiet errors stay at the newest 20', () {
    final box = CrashBox(
      directory: null,
      system: 'linux',
      version: '1.44.0',
      os: '6.8.0',
    );
    for (var i = 0; i < 25; i++) {
      box.note(StateError('$i'), StackTrace.fromString('#0 bad (package:kapynotes/n$i.dart:1:1)'));
    }
    expect(box.quiet, hasLength(20));
    expect(box.quiet.first.frames.first.module, 'n5.dart');
    expect(box.quiet.last.frames.first.module, 'n24.dart');
    box.note(StateError('again'), StackTrace.fromString('#0 bad (package:kapynotes/n24.dart:1:1)'));
    expect(box.quiet, hasLength(20));
    expect(box.quiet.last.count, 2);
  });
}

void _absent(CrashReport report) {
  expect(crashBytes(report), isNot(contains(phrase)));
  expect(crashLines(report).join('\n'), isNot(contains(phrase)));
  expect(jsonEncode(report.toJson()), isNot(contains('message')));
}

Iterable<String> _values(Object? value) sync* {
  if (value is String) {
    yield value;
  } else if (value is Map) {
    for (final item in value.values) {
      yield* _values(item);
    }
  } else if (value is List) {
    for (final item in value) {
      yield* _values(item);
    }
  }
}
