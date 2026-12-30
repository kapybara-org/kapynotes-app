import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/export/archive.dart';
import 'package:kapy_notes/export/archive_service.dart';
import 'package:kapy_notes/import/apple_channel.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/import/sources/microsoft_todo.dart';
import 'package:kapy_notes/ui/import/import_drop_target.dart';
import 'package:kapy_notes/ui/import/import_notes.dart';
import 'package:kapy_notes/ui/import/import_parts.dart';
import 'package:material_ui/material_ui.dart';

import '../test_fonts.dart';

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

/// Hands over [lists] once signed in, or fails with [fault].
class _Todo implements TodoConnection {
  _Todo({this.lists = const [], this.fault});

  List<TodoList> lists;
  Exception? fault;
  int closed = 0;

  @override
  Future<TodoReader> open() async {
    if (fault case final fault?) throw fault;
    return _TodoReader(this);
  }

  @override
  Future<void> cancel() async {}
}

class _TodoReader implements TodoReader {
  _TodoReader(this.from);

  final _Todo from;

  @override
  Future<List<TodoList>> lists({
    void Function(int done, int total)? progress,
  }) async => from.lists;

  @override
  Future<void> close() async => from.closed++;
}

List<TodoList> _todoLists() => [
  const TodoList(
    id: 'tasks',
    name: 'Tasks',
    kind: TodoListKind.tasks,
    tasks: [
      TodoTask(title: 'Post a letter'),
      TodoTask(title: 'Renew passport', done: true),
    ],
  ),
  const TodoList(
    id: 'L1',
    name: 'Groceries',
    tasks: [
      TodoTask(title: 'Milk', steps: [TodoStep('Oat')]),
      TodoTask(title: 'Eggs'),
    ],
  ),
  const TodoList(
    id: 'mail',
    name: 'Flagged email',
    kind: TodoListKind.flaggedEmail,
    flagged: 1,
  ),
];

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

  /// Lets the import's real file reads, image work and writes finish, however
  /// long they take: Import shows 'Reading…' or its progress for as long as
  /// it works, so this gives real time to the event loop until neither shows.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump();
    bool busy() =>
        find.textContaining('Reading').evaluate().isNotEmpty ||
        find.byType(ImportProgress).evaluate().isNotEmpty;
    while (busy()) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester, {
    List<String> picks = const [],
    List<ImportInput> dropped = const [],
    ArchiveContents? backup,
    ValueChanged<String>? onShowFolder,
    List<ImportSource>? sources,
    bool evernote = false,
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
                  sources: sources,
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
    if (evernote) {
      await tester.tap(find.byKey(const ValueKey('import-app-evernote')));
      await tester.pumpAndSettle();
    }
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
    expect(find.textContaining('Request a copy of your data'), findsOneWidget);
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
      evernote: true,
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
      'They’ll go in My notes, because your notebooks already hold as many '
          'notes as an account can (25,000).',
      'They’re in My notes with their dates, tags and pictures, because your '
          'notebooks already hold as many notes as an account can (25,000).',
    ),
    (
      4,
      'They’ll go in From Evernote, with a notebook for each Evernote '
          'notebook. 1 note will go in My notes, because your notebooks '
          'already hold as many notes as an account can (25,000).',
      'They’re in From Evernote, with their dates, tags and pictures. 1 note '
          'is in My notes, because your notebooks already hold as many notes as '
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
        picks: ['$_evernote/Travel.enex', '$_evernote/Recipes.enex'],
        onShowFolder: (_) {},
        evernote: true,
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
    await open(tester, picks: ['$_evernote/Recipes.enex'], evernote: true);
    await tapKey(tester, 'import-choose');
    await tapKey(tester, 'import-confirm');
    await tapKey(tester, 'import-close');
    await tester.pumpAndSettle();

    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tapKey(tester, 'import-app-evernote');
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
      evernote: true,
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
      evernote: true,
    );
    await tapKey(tester, 'import-choose');
    expect(find.text('Part of broken.enex couldn’t be read'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
  });

  testWidgets('a file cut off before any note says so', (tester) async {
    await open(tester, picks: ['$_evernote/broken.enex'], evernote: true);
    await tapKey(tester, 'import-choose');
    expect(find.text('broken.enex couldn’t be read'), findsOneWidget);
  });

  testWidgets('a drop is read as the app that made it', (tester) async {
    await open(tester, dropped: [const ImportInput('$_evernote/Recipes.enex')]);
    await settle(tester);
    expect(find.text('Recipes.enex'), findsOneWidget);
    expect(find.byKey(const ValueKey('import-confirm')), findsOneWidget);
  });

  // KAP-1055: in the smallest window the steps beside the list were about
  // 40 wide, a letter a line; at 2x text in 600 wide they were cramped.
  group('in a window too narrow for the list beside the steps', () {
    final list = find.byKey(const ValueKey('import-app-keep'));
    final toApps = find.byKey(const ValueKey('import-to-apps'));
    final dialog = find.byKey(const ValueKey('import-dialog'));

    Future<void> narrow(WidgetTester tester, Size size, double text) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }

    for (final (size, text) in const [
      (Size(400, 520), 1.0),
      (Size(600, 520), 2.0),
    ]) {
      testWidgets('${size.width.toInt()} wide at ${text}x text, the apps take '
          'the whole of Import, and one chosen shows its steps in their '
          'place, with the way back', (tester) async {
        await narrow(tester, size, text);
        await open(tester);
        expect(list, findsOneWidget);
        expect(find.textContaining('Right-click a notebook'), findsNothing);
        expect(
          tester
              .getSize(find.byKey(const ValueKey('import-app-evernote')))
              .width,
          greaterThan(tester.getSize(dialog).width - 40),
          reason: 'the list is as wide as Import',
        );

        await tester.tap(find.byKey(const ValueKey('import-app-evernote')));
        await tester.pumpAndSettle();
        expect(list, findsNothing);
        expect(find.textContaining('Right-click a notebook'), findsOneWidget);
        expect(toApps, findsOneWidget);
        expect(find.text('Choose files…'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.tap(toApps);
        await tester.pumpAndSettle();
        expect(list, findsOneWidget);
        expect(toApps, findsNothing);

        await tester.ensureVisible(list);
        await tester.pumpAndSettle();
        await tester.tap(list);
        await tester.pumpAndSettle();
        expect(find.textContaining('Google Takeout'), findsWidgets);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(list, findsOneWidget, reason: 'Esc goes back to the apps');
        expect(dialog, findsOneWidget, reason: 'and leaves Import open');
      });
    }

    testWidgets('files dropped on the apps, or on an app’s steps, are read', (
      tester,
    ) async {
      await narrow(tester, const Size(400, 520), 1);
      await open(tester);
      void drop(String name) => tester
          .widget<ImportDropTarget>(find.byType(ImportDropTarget))
          .onFiles([ImportInput('$_evernote/$name')]);
      drop('Recipes.enex');
      await settle(tester);
      expect(find.text('Recipes.enex'), findsOneWidget);
      expect(find.byKey(const ValueKey('import-confirm')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('import-back')).last);
      await tester.pumpAndSettle();
      expect(toApps, findsOneWidget, reason: 'back to the app it read as');

      drop('Travel.enex');
      await settle(tester);
      expect(find.text('Travel.enex'), findsOneWidget);
    });

    testWidgets('where both fit, nothing changes: the list stays beside the '
        'steps', (tester) async {
      await narrow(tester, const Size(1000, 700), 1);
      await open(tester);
      expect(list, findsOneWidget);
      expect(find.text('Read from Notes'), findsOneWidget);
      expect(toApps, findsNothing);
    });
  });

  testWidgets('while it writes, Stop is the only way out', (tester) async {
    await open(tester, picks: ['$_evernote/Travel.enex'], evernote: true);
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

  group('Notes and Reminders, read on this device', () {
    const channel = MethodChannel(AppleImportChannel.channelName);

    void answer(Future<Object?> Function(MethodCall call) handler) =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, handler);

    Object? fixture(String path) => jsonDecode(File(path).readAsStringSync());

    setUpAll(loadTestFonts);

    tearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    testWidgets('a note Notes won’t give is counted as left out', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      answer(
        (call) async => switch (call.method) {
          'notesIndex' => {
            'folders': [
              {'id': 'f', 'name': 'Notes', 'parent': null},
            ],
            'notes': ['kept', 'gone'],
          },
          _ => [
            {
              'id': 'kept',
              'folder': 'f',
              'name': 'Kept',
              'locked': false,
              'body': '<div>Kept</div>',
              'attachments': <String>[],
            },
            {'id': 'gone', 'error': 'Notes got an error: Can’t get note.'},
          ],
        },
      );
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('import-app-appleNotes')));
      await tester.pumpAndSettle();
      await tapKey(tester, 'import-read');
      expect(find.text('1 note couldn’t be read from Notes'), findsOneWidget);
    });

    testWidgets('a Mac reads Notes itself, and names what stayed behind', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      final data =
          fixture('test/fixtures/import/apple-notes/apple-events.json')!
              as Map<String, Object?>;
      final all = (data['notes']! as List).cast<Map<String, Object?>>();
      answer(
        (call) async => switch (call.method) {
          'notesIndex' => {
            'folders': data['folders'],
            'notes': [for (final note in all) note['id']],
          },
          _ => [
            for (final note in all)
              if ((call.arguments as List).contains(note['id'])) note,
          ],
        },
      );
      await open(tester);
      expect(find.text('Read straight from Notes'), findsOneWidget);
      expect(find.text('Lists and due dates'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('import-app-appleNotes')));
      await tester.pumpAndSettle();
      expect(find.text('Read from Notes'), findsOneWidget);
      expect(find.text('Or drop the files on this window'), findsNothing);

      await tapKey(tester, 'import-read');
      expect(find.text('1 note and 1 picture'), findsOneWidget);
      expect(
        find.text('Pictures or files stayed in Notes for 1 note: Chai'),
        findsOneWidget,
      );
      expect(
        find.text(
          '1 locked note. Unlock it in Notes and import again to '
          'bring it.',
        ),
        findsOneWidget,
      );
      expect(find.text('1 note in Recently Deleted'), findsOneWidget);

      await tapKey(tester, 'import-confirm');
      expect(find.text('Imported 1 note'), findsOneWidget);
      expect(
        find.textContaining('From Apple Notes, with their dates and tags.'),
        findsOneWidget,
      );
      final chai = notes.allNotes.single;
      expect(chai.body, startsWith('Chai'));
      expect(
        folders.tree.folders.map((f) => f.name),
        containsAll(['From Apple Notes', 'Notes', 'Recipes']),
      );
    });

    testWidgets('when Notes isn’t allowed, it says where to allow it', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      answer((call) async => throw PlatformException(code: 'denied'));
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('import-app-appleNotes')));
      await tester.pumpAndSettle();
      await tapKey(tester, 'import-read');

      expect(find.text('Kapy Notes can’t open Notes'), findsOneWidget);
      expect(
        find.text(
          'Allow it in System Settings, under Privacy & Security, then '
          'Automation.',
        ),
        findsOneWidget,
      );
      expect(find.text('Open System Settings'), findsOneWidget);
      expect(find.text('Read from Notes'), findsNothing);
    });

    testWidgets('when Notes stops answering, it offers another go', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      answer((call) async => throw PlatformException(code: 'failed'));
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('import-app-appleNotes')));
      await tester.pumpAndSettle();
      await tapKey(tester, 'import-read');

      expect(find.text('Kapy Notes couldn’t read Notes'), findsOneWidget);
      expect(find.text('Read from Notes'), findsOneWidget);
    });

    testWidgets('a Mac imports Reminders, each list in a folder', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      answer(
        (call) async => fixture('test/fixtures/import/reminders/eventkit.json'),
      );
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('import-app-reminders')));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Each list becomes a notebook inside From Reminders. Tags '
          'and pictures in Reminders stay behind.',
        ),
        findsOneWidget,
      );
      await tapKey(tester, 'import-read');
      expect(find.text('2 notes and 4 tasks'), findsOneWidget);

      await tapKey(tester, 'import-confirm');
      expect(find.text('Imported 2 notes and 4 tasks'), findsOneWidget);
      expect(
        find.text(
          'They’re in From Reminders, with their tasks, dates and repeats.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('an iPhone that won’t share Reminders points to Settings', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      tester.view.physicalSize = const Size(393, 852) * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      answer((call) async => throw PlatformException(code: 'denied'));
      await open(tester);
      expect(find.text('Notes you saved as files'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('import-app-reminders')));
      await tester.pumpAndSettle();
      await tapKey(tester, 'import-read');

      expect(find.text('Kapy Notes can’t see your reminders'), findsOneWidget);
      expect(
        find.text(
          'Allow it in Settings, under Apps, then Kapy Notes. Your '
          'reminders stay as they are.',
        ),
        findsOneWidget,
      );
      expect(find.text('Open Settings'), findsOneWidget);
    });
  });

  group('Microsoft To Do, signed in to', () {
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    Future<void> openTodo(WidgetTester tester, _Todo todo) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await open(
        tester,
        onShowFolder: (_) {},
        sources: [MicrosoftTodoSource(todo, now: () => DateTime(2026, 12, 26))],
      );
      await tester.tap(find.byKey(const ValueKey('import-app-microsoftTodo')));
      await tester.pumpAndSettle();
    }

    testWidgets('signs in, shows the lists with their counts, and imports '
        'the ones picked', (tester) async {
      final todo = _Todo(lists: _todoLists());
      await openTodo(tester, todo);
      expect(find.text('Sign in with Microsoft'), findsOneWidget);
      expect(find.textContaining('Nothing in To Do changes.'), findsOneWidget);

      await tapKey(tester, 'import-read');
      expect(find.text('Tasks'), findsWidgets);
      expect(find.text('Groceries'), findsOneWidget);
      expect(find.text('Flagged email'), findsNothing);
      expect(find.text('1 task'), findsOneWidget);
      expect(find.text('3 tasks'), findsOneWidget);
      expect(find.text('2 notes and 4 tasks'), findsOneWidget);
      expect(
        find.text('1 flagged email, which stays in Outlook'),
        findsOneWidget,
      );
      expect(
        find.text('List groups, My Day, sharing and links to emails'),
        findsOneWidget,
      );
      expect(find.text('Import 2 notes'), findsOneWidget);

      await tapKey(tester, 'import-list-L1');
      expect(find.text('1 note and 1 task'), findsOneWidget);
      await tapKey(tester, 'import-finished');
      expect(find.text('2 tasks'), findsOneWidget);

      await tapKey(tester, 'import-confirm');
      expect(find.text('Imported 1 note and 2 tasks'), findsOneWidget);
      expect(
        find.text(
          'They’re in From Microsoft To Do, with their steps, dates, '
          'reminders and repeats. Your lists in To Do are just as they were.',
        ),
        findsOneWidget,
      );
      expect(todo.closed, 1, reason: 'the sign-in is let go after');
      final note = notes.notes.single;
      expect(note.body, 'Tasks\n☐ Post a letter\n☑ Renew passport');
    });

    testWidgets('the summary counts what the picker said, steps and finished '
        'tasks included', (tester) async {
      await openTodo(tester, _Todo(lists: _todoLists()));
      await tapKey(tester, 'import-read');
      await tapKey(tester, 'import-finished');
      expect(find.text('2 tasks'), findsOneWidget);
      expect(find.text('3 tasks'), findsOneWidget);
      expect(find.text('2 notes and 5 tasks'), findsOneWidget);

      await tapKey(tester, 'import-confirm');
      expect(find.text('Imported 2 notes and 5 tasks'), findsOneWidget);
    });

    testWidgets('lists brought before say so and start unpicked', (
      tester,
    ) async {
      final todo = _Todo(lists: _todoLists());
      await openTodo(tester, todo);
      await tapKey(tester, 'import-read');
      await tapKey(tester, 'import-list-L1');
      await tapKey(tester, 'import-confirm');
      await tapKey(tester, 'import-show-notes');

      await openTodo(tester, todo);
      await tapKey(tester, 'import-read');
      expect(find.text('Already here'), findsOneWidget);
      expect(find.text('Import 1 note'), findsOneWidget);
      await tapKey(tester, 'import-list-tasks');
      expect(find.text('Import 1 note'), findsOneWidget);
    });

    testWidgets('a work account its organisation hasn’t allowed says what '
        'to do', (tester) async {
      await openTodo(
        tester,
        _Todo(fault: const ImportNotAllowed(ImportApp.microsoftTodo)),
      );
      await tapKey(tester, 'import-read');
      expect(
        find.text('Your work or school account needs permission first'),
        findsOneWidget,
      );
      expect(
        find.text(
          'Ask whoever looks after that account to allow Kapy Notes, or sign '
          'in with a personal Microsoft account instead.',
        ),
        findsOneWidget,
      );
      expect(find.text('Sign in with Microsoft'), findsOneWidget);
      expect(find.byKey(const ValueKey('import-open-settings')), findsNothing);
    });

    testWidgets('an account with no lists says so and offers another', (
      tester,
    ) async {
      await openTodo(
        tester,
        _Todo(
          lists: [const TodoList(id: 'tasks', name: 'Tasks')],
        ),
      );
      await tapKey(tester, 'import-read');
      expect(find.text('No tasks to import'), findsOneWidget);
      expect(find.text('Use another account'), findsOneWidget);
    });

    testWidgets('a sign-in that runs out halfway asks for it again', (
      tester,
    ) async {
      final todo = _Todo(fault: const ImportSignedOut(ImportApp.microsoftTodo));
      await openTodo(tester, todo);
      await tapKey(tester, 'import-read');
      expect(
        find.text('Microsoft signed you out before your lists were read'),
        findsOneWidget,
      );
      expect(
        find.text('Sign in again to carry on. Nothing was imported.'),
        findsOneWidget,
      );

      todo.fault = const ImportUnreachable(ImportApp.microsoftTodo);
      await tapKey(tester, 'import-read');
      expect(find.text('Kapy Notes couldn’t reach Microsoft'), findsOneWidget);
    });

    testWidgets('a closed sign-in goes quietly back to the steps', (
      tester,
    ) async {
      await openTodo(
        tester,
        _Todo(fault: const ImportCancelled(ImportApp.microsoftTodo)),
      );
      await tapKey(tester, 'import-read');
      expect(find.text('Sign in with Microsoft'), findsOneWidget);
      expect(find.byKey(const ValueKey('import-problem')), findsNothing);
    });
  });

  group('Apple’s copy of iCloud Notes', () {
    String copy(String name, Map<String, String> files) {
      final archive = Archive();
      for (final MapEntry(key: path, value: text) in files.entries) {
        archive.addFile(ArchiveFile.string(path, text));
      }
      final file = File('${temp.path}/$name')
        ..writeAsBytesSync(ZipEncoder().encodeBytes(archive));
      return file.path;
    }

    Future<void> chooseCopy(WidgetTester tester, List<String> picks) async {
      await open(tester, picks: picks);
      await tester.tap(find.byKey(const ValueKey('import-app-appleCopy')));
      await tester.pumpAndSettle();
      await tapKey(tester, 'import-choose');
    }

    testWidgets('is offered first on every computer and phone, with how to '
        'ask Apple (KAP-1091)', (tester) async {
      for (final platform in [
        TargetPlatform.windows,
        TargetPlatform.linux,
        TargetPlatform.android,
      ]) {
        AppPlatform.debugTargetPlatformOverride = platform;
        expect(importAppsHere(const []).take(3), [
          ImportApp.appleCopy,
          ImportApp.evernote,
          ImportApp.keep,
        ]);
      }
      for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
        AppPlatform.debugTargetPlatformOverride = platform;
        expect(importAppsHere(const []).take(5), [
          ImportApp.appleNotes,
          ImportApp.appleCopy,
          ImportApp.evernote,
          ImportApp.reminders,
          ImportApp.keep,
        ]);
      }
      AppPlatform.debugTargetPlatformOverride = null;

      await open(tester);
      await tester.tap(find.byKey(const ValueKey('import-app-appleCopy')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Apple’s privacy page'), findsWidgets);
      expect(
        find.textContaining('Request a copy of your data'),
        findsOneWidget,
      );
      expect(find.textContaining('a few days'), findsOneWidget);
      expect(find.textContaining('“iCloud Notes”'), findsOneWidget);
      expect(find.byKey(const ValueKey('import-open-link')), findsOneWidget);
      expect(find.text('Choose files…'), findsOneWidget);
      expect(find.textContaining('Advanced Data Protection'), findsOneWidget);
    });

    testWidgets('on a Mac, the folders Safari unzipped the parts to can be '
        'dropped on the open window', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      for (final part in [1, 2]) {
        final root = Directory(
          '${temp.path}/iCloud Notes Part $part of 2/Notes/Plan $part',
        )..createSync(recursive: true);
        File('${root.path}/Plan $part.txt').writeAsStringSync('Plan $part');
      }
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('import-app-appleCopy')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          'If your Mac opened it into folders, drop them all here.',
        ),
        findsOneWidget,
      );
      expect(find.text('Choose a folder…'), findsNothing);
      tester.widget<ImportDropTarget>(find.byType(ImportDropTarget)).onFiles([
        for (final part in [1, 2])
          ImportInput('${temp.path}/iCloud Notes Part $part of 2'),
      ]);
      await settle(tester);
      expect(find.text('2 notes'), findsOneWidget);
      expect(find.textContaining('didn’t choose'), findsNothing);
    });

    testWidgets('counts the notes, imports them once and names what stayed', (
      tester,
    ) async {
      final path = copy('iCloud Notes.zip', {
        'iCloud Notes/Notes Details.csv':
            'Title, Created On, Modified On, Pinned, Deleted, '
            'Drawing/Handwriting, ContentHash at Import\n'
            'Recipes,01-02-2025 10:00:00,01-03-2025 10:00:00,No,No,No,a\n'
            'Garden plan,01-04-2025 10:00:00,01-05-2025 10:00:00,No,No,Yes,b',
        'iCloud Notes/Home/Recipes/Recipes.txt': 'Recipes\nSoup #cooking',
        'iCloud Notes/Home/Garden plan/Garden plan.txt': 'Garden plan\nBeds',
        'iCloud Notes/Recently Deleted/Old/Old.txt': 'Old',
      });
      await chooseCopy(tester, [path]);
      expect(find.text('2 notes'), findsOneWidget);
      expect(
        find.textContaining(
          'They’ll go in From Apple Notes, with a notebook '
          'for each folder.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Locked notes, tables'), findsOneWidget);
      expect(find.textContaining('1 note in Recently Deleted'), findsOneWidget);
      expect(
        find.textContaining('Drawings stayed in Notes for 1 note: Garden plan'),
        findsOneWidget,
      );

      await tapKey(tester, 'import-confirm');
      expect(find.text('Imported 2 notes'), findsOneWidget);
      expect(
        folders.tree.folders.map((f) => f.name),
        containsAll(['From Apple Notes', 'Home']),
      );
      expect(tags.tags.map((t) => t.name.v), contains('cooking'));
      await tapKey(tester, 'import-close');
      await tester.pumpAndSettle();

      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('import-app-appleCopy')));
      await tester.pumpAndSettle();
      await tapKey(tester, 'import-choose');
      expect(
        find.text('Everything here is already in Kapy Notes'),
        findsOneWidget,
      );
    });

    testWidgets('a copy with no notes says Advanced Data Protection may be '
        'why', (tester) async {
      final path = copy('iCloud Notes.zip', {
        'iCloud Notes/Notes Details.csv':
            'Title, Created On, Modified On, Pinned, Deleted, '
            'Drawing/Handwriting, ContentHash at Import\n',
      });
      await chooseCopy(tester, [path]);
      expect(find.text('Nothing to import here'), findsOneWidget);
      expect(
        find.text(
          'Apple’s copy has no notes to bring. With Advanced Data Protection '
          'on, it can’t include them.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a cut-off copy asks for it to be downloaded again', (
      tester,
    ) async {
      final path = copy('iCloud Notes.zip', {
        'iCloud Notes/Notes/Plans/Plans.txt':
            'Plans\n${'Paint the shed ' * 400}',
      });
      final bytes = File(path).readAsBytesSync();
      File(path).writeAsBytesSync(bytes.sublist(0, bytes.length ~/ 2));
      await chooseCopy(tester, [path]);
      expect(
        find.text('It may have been cut off, so try downloading it again.'),
        findsOneWidget,
      );
    });

    testWidgets('a copy laid out another way imports nothing and says so', (
      tester,
    ) async {
      final path = copy('iCloud Notes.zip', {
        'iCloud Notes/Notes/Paint.txt': 'Paint\nThe shed',
        'iCloud Notes/Notes/Bills.txt': 'Bills\nWater',
      });
      await chooseCopy(tester, [path]);
      expect(find.text('Kapy Notes can’t read this copy yet'), findsOneWidget);
      expect(
        find.text(
          'It’s laid out differently from the copies Kapy Notes knows, so '
          'nothing was imported.',
        ),
        findsOneWidget,
      );
      expect(notes.allNotes, isEmpty);
    });

    testWidgets('a part with nothing but pictures asks for every part', (
      tester,
    ) async {
      final path = copy('iCloud Notes Part 2 of 2.zip', {
        'iCloud Notes Part 2 of 2/Travel/Rome/Attachments/Forum.jpg': 'x',
      });
      await chooseCopy(tester, [path]);
      expect(find.text('Nothing to import here'), findsOneWidget);
      expect(
        find.text(
          'This is only part of Apple’s copy. Choose every part together to '
          'bring your notes.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('another part of Apple’s copy says which file to choose', (
      tester,
    ) async {
      final path = copy('iCloud Photos Part 1 of 2.zip', {
        'iCloud Photos Part 1 of 2/Photos/IMG_0001.HEIC': 'x',
      });
      await chooseCopy(tester, [path]);
      expect(
        find.text('This file holds your iCloud Photos, not your notes'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Choose the file named “iCloud Notes”'),
        findsOneWidget,
      );
    });

    testWidgets('a part left out is named before the import', (tester) async {
      final path = copy('iCloud Notes Part 1 of 2.zip', {
        'iCloud Notes Part 1 of 2/Notes/A/A.txt': 'A',
      });
      await chooseCopy(tester, [path]);
      expect(
        find.text(
          'Part 2 of 2 of Apple’s copy, which you didn’t choose: go back and '
          'choose every part',
        ),
        findsOneWidget,
      );
    });
  });
}
