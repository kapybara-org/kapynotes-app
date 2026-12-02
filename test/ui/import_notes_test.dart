import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/export/archive.dart';
import 'package:kapy_notes/export/archive_service.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/ui/import/import_notes.dart';
import 'package:material_ui/material_ui.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'import-notes-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

class _Archives extends NoteArchiveService {
  _Archives(this.opens);

  final ArchiveContents? opens;

  @override
  Future<ArchiveContents?> openArchive() async => opens;
}

class _Picker extends ImportFilePicker {
  _Picker(this.paths);

  final List<String> paths;

  @override
  Future<List<ImportInput>> files(List<String> extensions) async => [
    for (final path in paths) ImportInput(path),
  ];

  @override
  Future<ImportInput?> folder() async =>
      paths.isEmpty ? null : ImportInput(paths.first);
}

const _evernote = 'test/fixtures/import/evernote';

Note _note(String id, String body) => Note(
  id: id,
  body: body,
  createdAt: DateTime.utc(2026, 8, 1),
  updatedAt: DateTime.utc(2026, 9, 1),
);

ArchiveContents _archive(List<Note> notes) => readExportArchive(
  buildExportArchive(
    notes: notes,
    appVersion: '1.6.0',
    exportedAt: DateTime.utc(2026, 9, 5, 10, 14),
  ),
);

void main() {
  late Directory temp;
  late _MemoryStore store;
  late NotesStore notes;
  late FolderStore folders;
  late TagStore tags;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('kapy-import-notes');
    store = _MemoryStore();
    notes = NotesStore(store, blobs: BlobStore(directory: temp));
    await notes.load();
    folders = FolderStore(store);
    tags = TagStore(store);
  });

  tearDown(() => temp.delete(recursive: true));

  /// Lets real file reads and writes finish between frames.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 60; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> open(
    WidgetTester tester, {
    List<String> picks = const [],
    List<ImportInput> dropped = const [],
    ArchiveContents? backup,
    ValueChanged<String>? onShowFolder,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => showImportNotes(
                  context,
                  notes: notes,
                  folders: folders,
                  tags: tags,
                  dropped: dropped,
                  onShowFolder: onShowFolder,
                  archives: _Archives(backup),
                  picker: _Picker(picks),
                ),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
  }

  Future<void> tapKey(WidgetTester tester, String key) async {
    await tester.tap(find.byKey(ValueKey(key)));
    await settle(tester);
  }

  testWidgets('opens on the apps, with each one’s steps beside them', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('Import notes'), findsOneWidget);
    expect(find.byKey(const ValueKey('import-app-keep')), findsOneWidget);
    expect(find.textContaining('Right-click a notebook'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('import-app-keep')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Google Takeout'), findsWidgets);
    expect(find.text('Choose the file…'), findsOneWidget);
  });

  testWidgets('previews, imports, undoes and puts back an Evernote export', (
    tester,
  ) async {
    String? shown;
    await open(
      tester,
      picks: ['$_evernote/Travel.enex', '$_evernote/Recipes.enex'],
      onShowFolder: (id) => shown = id,
    );
    await tapKey(tester, 'import-choose');

    expect(find.text('Travel.enex and Recipes.enex'), findsOneWidget);
    expect(find.textContaining('They’ll go in From Evernote'), findsOneWidget);
    expect(notes.notes, isEmpty, reason: 'nothing is written before Import');

    await tapKey(tester, 'import-confirm');
    expect(find.textContaining('Imported '), findsOneWidget);
    final made = notes.notes.length;
    expect(made, greaterThan(0));
    expect(folders.tree.folders.map((f) => f.name), contains('From Evernote'));

    await tapKey(tester, 'import-undo');
    expect(find.text('Import undone'), findsOneWidget);
    expect(notes.notes.where((n) => !n.isTrashed), isEmpty);

    await tapKey(tester, 'import-put-back');
    expect(notes.notes.where((n) => !n.isTrashed), hasLength(made));

    await tapKey(tester, 'import-show-notes');
    await tester.pumpAndSettle();
    expect(shown, isNotNull);
    expect(find.text('Import notes'), findsNothing);
  });

  for (final (room, preview, done) in [
    (
      1,
      'They’ll go in My notes, because your folders already hold as many '
          'notes as an account can (25,000).',
      'They’re in My notes with their dates, tags and pictures, because your '
          'folders already hold as many notes as an account can (25,000).',
    ),
    (
      3,
      'They’ll go in From Evernote, with a folder for each notebook. 1 note '
          'will go in My notes, because your folders already hold as many '
          'notes as an account can (25,000).',
      'They’re in From Evernote, with their dates, tags and pictures. 1 note '
          'is in My notes, because your folders already hold as many notes as '
          'an account can (25,000).',
    ),
  ]) {
    testWidgets('with room for $room more folder records, the preview and the '
        'summary say where the notes wait', (tester) async {
      final full = folders.create('Full')!;
      folders.file([
        for (var i = 0; i < folderRecordsMax - 1 - room; i++) 'filed-$i',
      ], full.id);
      await open(
        tester,
        picks: ['$_evernote/Travel.enex'],
        onShowFolder: (_) {},
      );
      await tapKey(tester, 'import-choose');
      expect(find.textContaining(preview), findsOneWidget);

      await tapKey(tester, 'import-confirm');
      expect(find.textContaining(done), findsOneWidget);
      expect(
        find.byKey(const ValueKey('import-show-notes')),
        room == 1 ? findsNothing : findsOneWidget,
        reason: 'an empty From Evernote is no place to show',
      );
      expect(
        find.byKey(const ValueKey('import-done')),
        room == 1 ? findsOneWidget : findsNothing,
        reason: 'the dialog still ends on a way out that keeps the import',
      );
    });
  }

  testWidgets('importing the same files again adds nothing', (tester) async {
    await open(tester, picks: ['$_evernote/Recipes.enex']);
    await tapKey(tester, 'import-choose');
    await tapKey(tester, 'import-confirm');
    await tapKey(tester, 'import-close');
    await tester.pumpAndSettle();

    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tapKey(tester, 'import-choose');
    expect(
      find.text('Everything here is already in Kapy Notes'),
      findsOneWidget,
    );
    expect(find.text('Nothing new to add.'), findsOneWidget);
  });

  testWidgets('the wrong file for the app says which file to choose', (
    tester,
  ) async {
    await open(
      tester,
      picks: ['test/fixtures/import/ticktick/TickTick-backup-2026-12-01.csv'],
    );
    await tapKey(tester, 'import-choose');
    expect(find.text('This file isn’t an Evernote export'), findsOneWidget);
    expect(find.textContaining('“.enex”'), findsOneWidget);
  });

  testWidgets('a cut-off file offers the notes before the break', (
    tester,
  ) async {
    await open(
      tester,
      picks: ['$_evernote/Recipes.enex', '$_evernote/broken.enex'],
    );
    await tapKey(tester, 'import-choose');
    expect(find.text('Part of broken.enex couldn’t be read'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
  });

  testWidgets('a file cut off before any note says so', (tester) async {
    await open(tester, picks: ['$_evernote/broken.enex']);
    await tapKey(tester, 'import-choose');
    expect(find.text('broken.enex couldn’t be read'), findsOneWidget);
  });

  testWidgets('a drop is read as the app that made it', (tester) async {
    await open(tester, dropped: [const ImportInput('$_evernote/Recipes.enex')]);
    await settle(tester);
    expect(find.text('Recipes.enex'), findsOneWidget);
    expect(find.byKey(const ValueKey('import-confirm')), findsOneWidget);
  });

  testWidgets('while it writes, Stop is the only way out', (tester) async {
    await open(tester, picks: ['$_evernote/Travel.enex']);
    await tapKey(tester, 'import-choose');
    await tester.tap(find.byKey(const ValueKey('import-confirm')));
    await tester.pump();
    expect(find.byKey(const ValueKey('import-stop')), findsOneWidget);
    expect(find.byKey(const ValueKey('import-close')), findsNothing);
    await settle(tester);
  });

  group('a Kapy Notes backup', () {
    Future<void> chooseBackup(
      WidgetTester tester,
      ArchiveContents backup,
    ) async {
      await open(tester, backup: backup);
      await tester.tap(find.byKey(const ValueKey('import-app-kapyBackup')));
      await tester.pumpAndSettle();
      await tapKey(tester, 'import-choose');
    }

    testWidgets('says what it will do, then does it', (tester) async {
      await chooseBackup(
        tester,
        _archive([_note('a1', 'Weekly review'), _note('b2', 'Groceries')]),
      );
      expect(find.textContaining('2 notes will be written'), findsOneWidget);
      expect(notes.notes, isEmpty);
      await tapKey(tester, 'import-confirm');
      expect(notes.notes.map((n) => n.id), containsAll(['a1', 'b2']));
      expect(find.text('Imported 2 notes'), findsOneWidget);
    });

    testWidgets('going back writes nothing', (tester) async {
      await chooseBackup(tester, _archive([_note('a1', 'Weekly review')]));
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(notes.notes, isEmpty);
    });

    testWidgets('a device with notes chooses restore or copies', (
      tester,
    ) async {
      notes.create(body: 'Something already here');
      await chooseBackup(tester, _archive([_note('a1', 'Weekly review')]));
      expect(find.byKey(const ValueKey('import-mode-restore')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('import-mode-copies')));
      await tester.pumpAndSettle();
      expect(find.textContaining('added as copies'), findsOneWidget);
      await tapKey(tester, 'import-confirm');
      expect(notes.notes, hasLength(2));
      expect(notes.notes.map((n) => n.id), isNot(contains('a1')));
    });

    testWidgets('a second time reads as up to date', (tester) async {
      notes.importNotes([_note('a1', 'Weekly review')]);
      await chooseBackup(tester, _archive([_note('a1', 'Weekly review')]));
      expect(find.textContaining('1 note already up to date'), findsOneWidget);
      expect(find.text('Nothing to import'), findsOneWidget);
    });

    testWidgets('a file that isn’t one says so', (tester) async {
      await chooseBackup(
        tester,
        readExportArchive(Uint8List.fromList(List.filled(32, 9))),
      );
      expect(find.text('This backup couldn’t be read'), findsOneWidget);
    });
  });
}
