// Import reading Notes and Reminders on a Mac, through the app's own
// channel and the system's own permission records. Run only on a CI runner,
// after tool/ci/mac_apple_import.sh has let the app use Notes and Reminders
// and put the test library in both (it refuses to run anywhere else):
//
//   gh workflow run mac.yml --ref <branch> \
//     -f tests='integration_test/apple_import_test.dart'
//
// Without KAPYNOTES_APPLE_IMPORT_SEEDED, which mac_tests.sh passes only after
// that script, it skips, so it never reads a person's own Notes or Reminders.
//
// Screenshots, for the design check: each app's steps, its preview and its
// summary.
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kapy_notes/import/apple_channel.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import 'import_support.dart';
import 'screenshot.dart';

const _seeded = bool.fromEnvironment('KAPYNOTES_APPLE_IMPORT_SEEDED');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await windowManager.ensureInitialized();
    await windowManager.setBounds(Offset.zero & const Size(1100, 720));
  });

  testWidgets('Reminders come in, each list in a folder', (tester) async {
    if (!AppPlatform.isMacOS || !_seeded) {
      markTestSkipped('Needs tool/ci/mac_apple_import.sh on a CI runner.');
      return;
    }
    final stores = await openImport(tester);
    await tester.tap(find.byKey(const ValueKey('import-app-reminders')));
    await tester.pumpAndSettle();
    await screenshot('import-reminders-steps');

    await tester.tap(find.byKey(const ValueKey('import-read')));
    await waitFor(tester, readDone);
    await screenshot('import-reminders-preview');
    expect(find.byKey(const ValueKey('import-problem')), findsNothing);
    expect(find.textContaining('4 tasks'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('import-confirm')));
    await waitFor(
      tester,
      () => find.byKey(const ValueKey('import-undo')).evaluate().isNotEmpty,
    );
    await screenshot('import-reminders-done');
    final folders = stores.folders.tree.folders.map((f) => f.name);
    expect(folders, containsAll(['From Reminders', 'Groceries', 'Family']));
    final groceries = stores.notes.allNotes.firstWhere(
      (n) => n.body.startsWith('Groceries'),
    );
    expect(groceries.body, contains('☐ Bananas'));
    expect(groceries.body, contains('☑ Rice'));
    expect(groceries.body, contains('the 5 kg bag'));
    expect(
      stores.notes.allNotes.where((n) => n.body.contains('Call Mum')),
      hasLength(1),
    );
  });

  testWidgets('Notes come in with their folders, words and tags, and what '
      'stayed behind is named', (tester) async {
    if (!AppPlatform.isMacOS || !_seeded) {
      markTestSkipped('Needs tool/ci/mac_apple_import.sh on a CI runner.');
      return;
    }
    // What Notes gives the app, straight from the channel, so a failure
    // below says which step lost the notes.
    const channel = AppleImportChannel();
    final index = await channel.notesIndex();
    final ids = [for (final id in (index['notes'] as List?) ?? const []) '$id'];
    final names = appleMaps(index['folders']).map((f) => f['name']);
    debugPrint('Notes folders: ${names.toList()}; ${ids.length} notes');
    for (final note in await channel.notesPage(ids)) {
      final body = '${note['body'] ?? ''}';
      final img = RegExp(r'<img[^>]{0,80}').firstMatch(body)?.group(0);
      debugPrint(
        'Notes gave ${note['name']} in ${note['folder']}, '
        'attachments ${note['attachments']}, picture ${img ?? 'none'}'
        '${note['error'] == null ? '' : ', error: ${note['error']}'}',
      );
    }

    final stores = await openImport(tester);
    await tester.tap(find.byKey(const ValueKey('import-app-appleNotes')));
    await tester.pumpAndSettle();
    await screenshot('import-notes-steps');

    await tester.tap(find.byKey(const ValueKey('import-read')));
    await waitFor(tester, readDone);
    await screenshot('import-notes-preview');
    expect(find.byKey(const ValueKey('import-problem')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('import-confirm')));
    await waitFor(
      tester,
      () => find.byKey(const ValueKey('import-undo')).evaluate().isNotEmpty,
    );
    await screenshot('import-notes-done');
    final folders = stores.folders.tree.folders.map((f) => f.name);
    expect(folders, containsAll(['From Apple Notes', 'Recipes']));
    final chai = stores.notes.allNotes.firstWhere(
      (n) => n.body.startsWith('Chai'),
    );
    expect(chai.body, contains('Boil water with ginger'));
    expect(chai.body, contains('Milk'));
    expect(stores.tags.named('recipes'), isNotNull);
    expect(
      stores.notes.allNotes.where((n) => n.body.contains('Gone already')),
      isEmpty,
    );
  });
}
