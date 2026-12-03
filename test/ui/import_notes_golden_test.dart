import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/ui/import/import_notes.dart';
import 'package:material_ui/material_ui.dart';

import '../test_fonts.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'import-notes-golden-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

/// D2 on a Mac and P2 on an iPhone, the apps each lists with their logos,
/// in dark and light.
void main() {
  setUpAll(loadTestFonts);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  for (final (platform, size, board) in [
    (TargetPlatform.macOS, const Size(1280, 800), 'd2_macos'),
    (TargetPlatform.iOS, const Size(393, 852), 'p2_ios'),
  ]) {
    for (final dark in [true, false]) {
      final name = '${board}_${dark ? 'dark' : 'light'}';
      testWidgets('the apps to import from, $name', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        tester.view.physicalSize = size * 2;
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final temp = await tester.runAsync(
          () => Directory.systemTemp.createTemp('kapy-import-golden'),
        );
        addTearDown(() => temp!.delete(recursive: true));
        final notes = NotesStore(
          _MemoryStore(),
          blobs: BlobStore(directory: temp!),
        );
        await tester.runAsync(notes.load);

        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: dark ? KapyTheme.dark() : KapyTheme.light(),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => showImportNotes(context, notes: notes),
                    child: const Text('go'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('go'));
        await tester.pumpAndSettle();

        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/import_$name.png'),
        );
      });
    }
  }
}
