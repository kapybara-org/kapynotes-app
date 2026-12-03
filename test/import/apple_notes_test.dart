import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/note_format.dart';
import 'package:kapy_notes/import/apple_channel.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/import/sources/apple_notes.dart';

const _channel = MethodChannel(AppleImportChannel.channelName);

Map<String, Object?> _fixture() =>
    jsonDecode(
          File(
            'test/fixtures/import/apple-notes/apple-events.json',
          ).readAsStringSync(),
        )
        as Map<String, Object?>;

/// Answers the channel as the Mac does, from [data] in the fixture's shape,
/// and keeps the ids each page asked for in [pages].
void _serve(Map<String, Object?> data, {List<List<String>>? pages}) {
  final notes = (data['notes']! as List).cast<Map<String, Object?>>();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_channel, (call) async {
        switch (call.method) {
          case 'notesIndex':
            return {
              'folders': data['folders'],
              'notes': [for (final note in notes) note['id']],
            };
          case 'notesPage':
            final ids = (call.arguments as List).cast<String>();
            pages?.add(ids);
            return [
              for (final note in notes)
                if (ids.contains(note['id'])) note,
            ];
        }
        return null;
      });
}

Map<String, Object?> _note(String id, String folder, String body) => {
  'id': id,
  'folder': folder,
  'name': id,
  'locked': false,
  'created': '2025-01-01T00:00:00Z',
  'modified': '2025-01-02T00:00:00Z',
  'body': body,
  'attachments': const [],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null),
  );

  test('a note keeps its folders, words, look, picture and tags', () async {
    _serve(_fixture());
    final read = await const AppleNotesSource().readHere();
    addTearDown(() => read.cleanUp?.call());

    expect(read.app, ImportApp.appleNotes);
    final chai = read.notes.single;
    expect(chai.key, 'applenotes:x-coredata://F/ICNote/p10');
    expect(chai.folder, ['Notes', 'Recipes']);
    expect(chai.tags, ['recipes']);
    expect(chai.createdAt, DateTime.utc(2025, 2, 1, 7));
    expect(chai.updatedAt, DateTime.utc(2025, 11, 2, 7));
    final text = chai.content.text;
    expect(text, startsWith('Chai\n\nBoil water with ginger\n\n• Tea\n• Milk'));
    expect(text, contains('#recipes'));
    final bold = text.indexOf('water');
    expect(
      chai.content.formats.any(
        (f) =>
            f.format == NoteFormat.bold && f.start == bold && f.end == bold + 5,
      ),
      isTrue,
    );
    final picture = chai.content.files.single;
    expect(text[picture.offset], NoteAttachmentRef.placeholder);
    expect(picture.file.mime, 'image/png');
    expect(picture.file.name, 'Picture.png');
    final bytes = await picture.file.read();
    expect(bytes.length, picture.file.size);
    expect(bytes.take(4), [0x89, 0x50, 0x4E, 0x47]);
  });

  test('locked notes and Recently Deleted stay behind, and a note whose '
      'files stayed in Notes is named', () async {
    _serve(_fixture());
    final read = await const AppleNotesSource().readHere();
    addTearDown(() => read.cleanUp?.call());

    expect(
      [for (final skip in read.skipped) (skip.reason, skip.name)],
      [
        (ImportSkipReason.filesStayed, 'Chai'),
        (ImportSkipReason.locked, 'Bank'),
        (ImportSkipReason.trashed, 'Deleted thing'),
      ],
    );
  });

  test('pictures wait in a temp folder that clean-up removes', () async {
    _serve(_fixture());
    final read = await const AppleNotesSource().readHere();
    final picture = read.notes.single.content.files.single.file;
    await read.cleanUp!();
    await expectLater(picture.read(), throwsA(isA<FileSystemException>()));
  });

  test('notes are read in pages, and the count moves with them', () async {
    final pages = <List<String>>[];
    _serve({
      'folders': [
        {'id': 'f', 'name': 'Notes', 'parent': null, 'account': 'iCloud'},
      ],
      'notes': [
        for (var i = 0; i < 120; i++) _note('n$i', 'f', '<div>Note $i</div>'),
      ],
    }, pages: pages);
    final seen = <(int, int)>[];
    final read = await const AppleNotesSource().readHere(
      progress: (done, total) => seen.add((done, total)),
    );

    expect([for (final page in pages) page.length], [50, 50, 20]);
    expect(seen, [(0, 120), (50, 120), (100, 120), (120, 120)]);
    expect(read.notes, hasLength(120));
    expect(read.notes.first.folder, ['Notes']);
  });

  test('with more than one account, each is the outer folder', () async {
    _serve({
      'folders': [
        {'id': 'a', 'name': 'Notes', 'parent': null, 'account': 'iCloud'},
        {'id': 'b', 'name': 'Notes', 'parent': null, 'account': 'On My Mac'},
        {'id': 'c', 'name': 'Work', 'parent': 'b', 'account': 'On My Mac'},
      ],
      'notes': [
        _note('one', 'a', '<div>One</div>'),
        _note('two', 'c', '<div>Two</div>'),
      ],
    });
    final read = await const AppleNotesSource().readHere();

    expect(
      {for (final note in read.notes) note.key: note.folder},
      {
        'applenotes:one': ['iCloud', 'Notes'],
        'applenotes:two': ['On My Mac', 'Notes', 'Work'],
      },
    );
  });

  test(
    'a note Notes won’t give is passed over and counted, and the rest come in',
    () async {
      _serve({
        'folders': [
          {'id': 'f', 'name': 'Notes', 'parent': null},
        ],
        'notes': [
          {'id': 'gone', 'error': 'Notes got an error: Can’t get note.'},
          _note('kept', 'f', '<div>Kept</div>'),
        ],
      });
      final read = await const AppleNotesSource().readHere();

      expect(read.notes.single.content.text, contains('Kept'));
      expect(read.skipped.single.reason, ImportSkipReason.unreadable);
      expect(read.skipped.single.name, isNull);
    },
  );

  test('an empty note is counted, not imported', () async {
    _serve({
      'folders': [
        {'id': 'f', 'name': 'Notes', 'parent': null},
      ],
      'notes': [
        {..._note('blank', 'f', '<div><br></div>'), 'name': null},
      ],
    });
    final read = await const AppleNotesSource().readHere();

    expect(read.notes, isEmpty);
    expect(read.skipped.single.reason, ImportSkipReason.empty);
  });

  test('a refusal and a Notes that can’t be reached say which', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          _channel,
          (call) async => throw PlatformException(code: 'denied'),
        );
    await expectLater(
      const AppleNotesSource().readHere(),
      throwsA(isA<ImportNotAllowed>()),
    );

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          _channel,
          (call) async => throw PlatformException(code: 'failed'),
        );
    await expectLater(
      const AppleNotesSource().readHere(),
      throwsA(isA<ImportUnreachable>()),
    );

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
    await expectLater(
      const AppleNotesSource().readHere(),
      throwsA(isA<ImportUnreachable>()),
    );
  });
}
