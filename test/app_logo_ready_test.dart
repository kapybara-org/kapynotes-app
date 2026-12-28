import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/ui/app_logo.dart';
import 'package:kapy_notes/ui/notebook_cover.dart';
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show MemoryStore;
import 'test_fonts.dart';

/// The app's mark and Kapy's drawings are read when the home page is up, so
/// the Notebooks sidebar, About, the covers and the empty pages draw them on
/// their first frame, not a moment after (KAP-1018).
void main() {
  setUpAll(loadTestFonts);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  Future<BuildContext> pumpHome(WidgetTester tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    tester.view
      ..physicalSize = const Size(1170, 2532)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    PaintingBinding.instance.imageCache.clear();
    final store = MemoryStore()
      ..data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final notes = NotesStore(store);
    final prefs = LayoutPrefs(store);
    final tags = TagStore(store);
    await tags.load();
    final folders = FolderStore(store);
    await folders.load();
    final days = NoteDayStore(store);
    await days.load();
    await notes.load();
    prefs.load();
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: RatesRepository(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
        tags: tags,
        folders: folders,
        days: days,
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();
    return tester.element(find.byType(Scaffold).first);
  }

  Future<bool> cached(
    WidgetTester tester,
    BuildContext context,
    ImageProvider provider,
  ) async {
    final key = await tester.runAsync(
      () => provider.obtainKey(createLocalImageConfiguration(context)),
    );
    return PaintingBinding.instance.imageCache.containsKey(key!);
  }

  testWidgets('the home page has the mark ready at the sidebar and About '
      'sizes before either opens', (tester) async {
    final context = await pumpHome(tester);
    for (final size in [AppLogo.sidebarSize, AppLogo.aboutSize]) {
      final pixels = (size * 3).ceil();
      expect(
        await cached(
          tester,
          context,
          ResizeImage(
            const AssetImage(AppLogo.assetPath),
            width: pixels,
            height: pixels,
          ),
        ),
        isTrue,
        reason: '$size pt, $pixels px',
      );
    }
  });

  testWidgets("the home page has Kapy's drawings ready before the sidebar's "
      'foot, a cover, an empty chat or a recap draws one', (tester) async {
    final context = await pumpHome(tester);
    for (final asset in NotebookCover.kapyAssets.values) {
      expect(
        await cached(tester, context, AssetImage(asset)),
        isTrue,
        reason: asset,
      );
    }
  });
}
