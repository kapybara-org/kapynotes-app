import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/export/archive_service.dart';
import 'package:kapy_notes/ui/export_import.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:material_ui/material_ui.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'export-ui-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

/// Stands in for the file picker, which no widget test has.
class _FakeService extends NoteArchiveService {
  _FakeService({this.export});

  final ExportResult? export;

  List<Note>? exported;

  @override
  Future<ExportResult> exportNotes(
    List<Note> notes, {
    BlobStore? images,
  }) async {
    exported = notes;
    return export ??
        ExportResult(
          ExportStatus.written,
          path: '/tmp/KapyNotes-export-2026-09-05.zip',
          noteCount: notes.length,
        );
  }
}

Future<NotesStore> _emptyStore() async {
  final store = NotesStore(_MemoryStore());
  await store.load();
  return store;
}

/// Lets the toast's own dismissal timer run out.
///
/// A [Toast] is an overlay entry that removes itself after a moment. Leaving
/// that timer pending fails the test on a framework invariant rather than on
/// anything the test was about.
Future<void> settleToast(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 2));
  await tester.pumpAndSettle();
}

/// A screen with one button, so a flow that starts from a tap can be driven.
Widget _harness(Future<void> Function(BuildContext) run) => MaterialApp(
  theme: KapyTheme.dark(),
  home: Scaffold(
    body: Builder(
      builder: (context) => Center(
        child: TextButton(
          onPressed: () => run(context),
          child: const Text('go'),
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets('export hands the picker every note it holds', (tester) async {
    final notes = await _emptyStore();
    notes.create(body: 'One');
    notes.create(body: 'Two');
    final service = _FakeService();

    await tester.pumpWidget(
      _harness((context) => runExport(context, notes, service: service)),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();

    expect(service.exported, hasLength(2));
    expect(find.text('Exported 2 notes'), findsOneWidget);
    await settleToast(tester);
  });

  testWidgets('an export that could not be written says so', (tester) async {
    final notes = await _emptyStore();
    final service = _FakeService(
      export: const ExportResult(
        ExportStatus.failed,
        error: 'Kapy Notes could not write the export.',
      ),
    );

    await tester.pumpWidget(
      _harness((context) => runExport(context, notes, service: service)),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();

    expect(find.textContaining('could not write the export'), findsOneWidget);
    await settleToast(tester);
  });

  testWidgets('a cancelled export says nothing at all', (tester) async {
    final notes = await _emptyStore();
    final service = _FakeService(
      export: const ExportResult(ExportStatus.cancelled),
    );

    await tester.pumpWidget(
      _harness((context) => runExport(context, notes, service: service)),
    );
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Exported'), findsNothing);
  });

  testWidgets('the settings pane offers both, and says the export is open', (
    tester,
  ) async {
    final backing = _MemoryStore();
    final notes = NotesStore(backing);
    await notes.load();

    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: SettingsDialog(
            layoutPrefs: LayoutPrefs(backing),
            shortcuts: ShortcutPrefs(backing),
            rates: RatesRepository(backing),
            notes: notes,
            section: SettingsSection.privacy,
            onImportNotes: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final key in ['export-notes', 'import-notes']) {
      expect(find.byKey(ValueKey(key), skipOffstage: false), findsOneWidget);
    }
    // The plaintext warning is where the action is, not buried in a help page.
    expect(
      find.textContaining('It isn’t locked', skipOffstage: false),
      findsOneWidget,
    );
  });

  // Apple Notes reads on every platform now, from the copy Apple sends, yet
  // Windows, Linux and Android named only Evernote and Google Keep.
  for (final platform in const [
    TargetPlatform.windows,
    TargetPlatform.linux,
    TargetPlatform.android,
    TargetPlatform.macOS,
    TargetPlatform.iOS,
  ]) {
    testWidgets('on ${platform.name}, Import names Apple Notes first', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final backing = _MemoryStore();
      final notes = NotesStore(backing);
      await notes.load();
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: SettingsDialog(
              layoutPrefs: LayoutPrefs(backing),
              shortcuts: ShortcutPrefs(backing),
              rates: RatesRepository(backing),
              notes: notes,
              section: SettingsSection.privacy,
              onImportNotes: () {},
              asSheet: !AppPlatform.hasPointer,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          'Import from Apple Notes, Evernote, Google Keep and more.',
          skipOffstage: false,
        ),
        findsOneWidget,
      );
      // And so does what a search finds for it, where a section shows the
      // search field.
      if (AppPlatform.hasPointer) {
        await tester.enterText(
          find.byKey(const ValueKey('settings-search')),
          'import',
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byKey(
              const ValueKey('settings-search-result-import-notes'),
            ),
            matching: find.textContaining(
              'from Apple Notes, Evernote, Google Keep and more',
            ),
          ),
          findsOneWidget,
        );
      }
    });
  }
}
