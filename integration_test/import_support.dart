// The import dialog over notes kept in memory, for the integration tests
// that read Notes and Reminders on a real device.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/ui/import/import_notes.dart';
import 'package:material_ui/material_ui.dart';

import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'import-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// Where an import in the dialog [openImport] shows lands.
class ImportStores {
  ImportStores._(this.notes, this.folders, this.tags);

  final NotesStore notes;
  final FolderStore folders;
  final TagStore tags;
}

/// Shows Import over empty stores, in light or [dark].
Future<ImportStores> openImport(
  WidgetTester tester, {
  bool dark = false,
}) async {
  final store = _MemoryStore();
  final temp = await tester.runAsync(
    () => Directory.systemTemp.createTemp('kapy-import-integration'),
  );
  addTearDown(() => temp!.delete(recursive: true));
  final notes = NotesStore(store, blobs: BlobStore(directory: temp!));
  await tester.runAsync(notes.load);
  final stores = ImportStores._(notes, FolderStore(store), TagStore(store));
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: dark ? KapyTheme.dark() : KapyTheme.light(),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => showImportNotes(
                context,
                notes: stores.notes,
                folders: stores.folders,
                tags: stores.tags,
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
  return stores;
}

/// Picks [app]'s row, then its Read button.
Future<void> readHere(WidgetTester tester, String app) async {
  await tester.tap(find.byKey(ValueKey('import-app-$app')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('import-read')));
  await tester.pump();
}

/// Pumps on the real clock until [done], for at most [limit]: reading Notes
/// waits on Notes itself. [meanwhile], if given, runs between looks.
Future<void> waitFor(
  WidgetTester tester,
  bool Function() done, {
  Duration limit = const Duration(minutes: 3),
  Future<void> Function()? meanwhile,
}) async {
  final watch = Stopwatch()..start();
  while (!done()) {
    if (watch.elapsed > limit) fail('Nothing came after ${watch.elapsed}.');
    await meanwhile?.call();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
}

/// For [waitFor]'s meanwhile on an iPhone: once the read has waited a few
/// seconds, presses [button] on the system's question about Reminders, if it
/// is there, every few seconds. tool/ci/phone_screenshots.sh sets the app's
/// Reminders before the file starts, but on a slow simulator that has come
/// undone by the time the app asks, and a question nobody answers keeps the
/// read waiting and the app inactive for the rest of the run, through every
/// file after this one (KAP-703). The app is not told it went inactive while
/// the question is up, so the wait alone decides. Answered, it says so in the
/// run's log; with no question up, the log says the button wasn't there.
Future<void> Function() answerReminders(String button) {
  const every = Duration(seconds: 3);
  var tried = Duration.zero;
  final watch = Stopwatch()..start();
  return () async {
    if (watch.elapsed - tried < every) return;
    tried = watch.elapsed;
    if (await deviceAction('answer:$button') == null) {
      await deviceAction(
        'warn:the iPhone asked about Reminders although they were set before '
        'the test, so the test answered $button (KAP-703)',
      );
    }
  };
}

/// Whether the dialog is past reading: a preview, a problem, or nothing.
bool readDone() =>
    find.byKey(const ValueKey('import-confirm')).evaluate().isNotEmpty ||
    find.byKey(const ValueKey('import-problem')).evaluate().isNotEmpty ||
    find.text('Nothing to import here').evaluate().isNotEmpty;
