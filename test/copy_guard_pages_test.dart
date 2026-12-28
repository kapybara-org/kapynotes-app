import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/copy_guard.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/data_version.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/export/archive_service.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/ui/copy_guard_pages.dart';
import 'package:kapy_notes/ui/hidden_notes_gate.dart';
import 'package:material_ui/material_ui.dart';

class _Gate implements HiddenNotesGate {
  _Gate({this.configured = true, this.unlocks = true});

  final bool configured;
  final bool unlocks;
  int unlockCalls = 0;

  @override
  Future<bool> isConfigured() async => configured;

  @override
  Future<bool> unlock(BuildContext context) async {
    unlockCalls++;
    return unlocks;
  }

  @override
  Future<bool> ensureConfigured(BuildContext context) =>
      throw StateError('a copy that changes nothing never sets a PIN');

  @override
  Future<bool> usesPin() async => true;

  @override
  Future<bool> changePin(BuildContext context) =>
      throw StateError('a copy that changes nothing never changes a PIN');
}

/// Every file under [directory], with its bytes, to show nothing changed.
Map<String, List<int>> _snapshot(Directory directory) => {
  for (final entity in directory.listSync(recursive: true))
    if (entity is File) entity.path: entity.readAsBytesSync(),
};

void main() {
  late Directory notes;

  setUp(() {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    notes = Directory.systemTemp.createTempSync('copy_guard');
    File('${notes.path}/kapy-notes.json').writeAsStringSync(
      jsonEncode({
        'notes.v2': {
          'notes': [
            {'id': 'a', 'body': 'Groceries', 'createdAt': 1, 'updatedAt': 2},
            {
              'id': 'b',
              'body': 'Diary',
              'createdAt': 1,
              'updatedAt': 2,
              'hiddenAt': 3,
            },
            {
              'id': 'c',
              'body': 'Old list',
              'createdAt': 1,
              'updatedAt': 2,
              'trashedAt': 3,
            },
            {
              'id': 'd',
              'body': 'Trip',
              'createdAt': 1,
              'updatedAt': 2,
              'aFieldFromLater': {'x': 1},
            },
          ],
          'tombstones': <Object?>[],
        },
        'aKeyFromLater.v1': true,
      }),
    );
    File('${notes.path}/${DataVersionMark.fileName}').writeAsStringSync(
      jsonEncode({'dataVersion': kDataVersion + 1, 'app': '1.44.0'}),
    );
    Directory('${notes.path}/images').createSync();
  });

  tearDown(() {
    AppPlatform.debugTargetPlatformOverride = null;
    AppPlatform.debugIsMicrosoftStoreOverride = null;
    notes.deleteSync(recursive: true);
  });

  /// Real file reads finish only outside the test's fake clock.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 200 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  bool shows(String key) => find.byKey(ValueKey(key)).evaluate().isNotEmpty;

  Future<void> pump(WidgetTester tester, Widget page) async {
    await tester.pumpWidget(MaterialApp(theme: KapyTheme.dark(), home: page));
    await tester.pumpAndSettle();
  }

  NewerDataPage newer({
    List<Uri>? opened,
    List<List<Note>>? saved,
    HiddenNotesGate? gate,
    bool opens = true,
  }) => NewerDataPage(
    newer: const DataVersionNewer(dataVersion: 2, app: '1.44.0'),
    current: '1.40.0',
    notes: () => readNotesForCopy(notes),
    images: Directory('${notes.path}/images'),
    openLink: (link) async {
      opened?.add(link);
      return opens;
    },
    save: (list, images) async {
      saved?.add(list);
      return ExportResult(ExportStatus.written, noteCount: list.length);
    },
    gate: gate ?? _Gate(configured: false),
  );

  testWidgets('another copy open: one sentence, and Quit', (tester) async {
    var quit = 0;
    await pump(tester, AlreadyOpenPage(quit: () => quit++));

    expect(find.text('Kapy Notes is already open'), findsOneWidget);
    expect(
      find.text(
        'Another copy of Kapy Notes already has your notes open, so this '
        'one won’t open them. Switch to that copy, or quit it and open Kapy '
        'Notes again.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('already-open-quit')));
    expect(quit, 1);
  });

  testWidgets('newer data: says which versions, and updates from our site', (
    tester,
  ) async {
    final opened = <Uri>[];
    await pump(tester, newer(opened: opened));

    expect(
      find.text('This copy of Kapy Notes needs an update'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Your notes were last opened in Kapy Notes 1.44.0. This copy is '
        '1.40.0, too old to open them without losing anything. Update it to '
        'carry on. Your notes are just as they were.',
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('newer-data-update')));
    await tester.pumpAndSettle();
    expect(opened, [Uri.parse('https://kapynotes.com/')]);
  });

  testWidgets(
    'at double-size text in the smallest window, nothing is cut off',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(420, 360);
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final opened = <Uri>[];
      await pump(tester, newer(opened: opened));

      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('newer-data-update')),
        100,
      );
      await tester.tap(find.byKey(const ValueKey('newer-data-update')));
      await tester.pumpAndSettle();
      expect(opened, [Uri.parse('https://kapynotes.com/')]);
    },
  );

  testWidgets('the Microsoft Store copy updates from the Store', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    AppPlatform.debugIsMicrosoftStoreOverride = true;
    final opened = <Uri>[];
    await pump(tester, newer(opened: opened, opens: false));

    await tester.tap(find.byKey(const ValueKey('newer-data-update')));
    await tester.pumpAndSettle();
    expect(opened, [Uri.parse('ms-windows-store://downloadsandupdates')]);
    expect(
      find.text('Kapy Notes couldn’t open the update page.'),
      findsOneWidget,
    );
  });

  testWidgets('a copy leaves hidden and trashed notes out, and changes '
      'nothing', (tester) async {
    final before = _snapshot(notes);
    final saved = <List<Note>>[];
    await pump(tester, newer(saved: saved));

    await tester.tap(find.byKey(const ValueKey('newer-data-save')));
    await until(tester, () => saved.isNotEmpty);

    expect(saved.single.map((note) => note.id), ['a', 'd']);
    expect(
      find.text('Saved 2 notes. 1 hidden note was left out.'),
      findsOneWidget,
    );
    expect(_snapshot(notes).keys, before.keys);
    for (final path in before.keys) {
      expect(_snapshot(notes)[path], before[path], reason: path);
    }
  });

  testWidgets('hidden notes go in only with the PIN', (tester) async {
    final gate = _Gate();
    final saved = <List<Note>>[];
    await pump(tester, newer(saved: saved, gate: gate));

    await tester.tap(find.byKey(const ValueKey('newer-data-save')));
    await until(tester, () => shows('newer-data-hidden'));
    expect(find.byKey(const ValueKey('newer-data-hidden')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('newer-data-hidden-include')));
    await until(tester, () => saved.isNotEmpty);

    expect(gate.unlockCalls, 1);
    expect(saved.single.map((note) => note.id), ['a', 'b', 'd']);
    expect(find.text('Saved 3 notes.'), findsOneWidget);
  });

  testWidgets('a wrong PIN leaves them out', (tester) async {
    final saved = <List<Note>>[];
    await pump(tester, newer(saved: saved, gate: _Gate(unlocks: false)));

    await tester.tap(find.byKey(const ValueKey('newer-data-save')));
    await until(tester, () => shows('newer-data-hidden'));
    await tester.tap(find.byKey(const ValueKey('newer-data-hidden-include')));
    await until(tester, () => saved.isNotEmpty);

    expect(saved.single.map((note) => note.id), ['a', 'd']);
  });

  test('the keychain is only read', () async {
    final inner = InMemorySecureStore();
    await inner.write('k', 'v');
    final store = ReadOnlySecureStore(inner);

    expect(await store.read('k'), 'v');
    await expectLater(store.write('k', 'w'), throwsUnsupportedError);
    await expectLater(store.delete('k'), throwsUnsupportedError);
    expect(await inner.read('k'), 'v');
  });

  test('pictures are read from where they are, and nothing is made', () async {
    final images = Directory('${notes.path}/images');
    images.deleteSync();
    final blobs = BlobStore(directory: images);
    expect(await blobs.read('ab12'), isNull);
    expect(images.existsSync(), isFalse);
  });
}
