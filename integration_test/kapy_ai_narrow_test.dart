// Kapy AI in a narrow window on the Mac: the whole app in a window 400, 520
// and 860 points wide, dark and light, over notes kept in memory and a Kapy
// AI that answers from the test and never from a model or the network.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/kapy_ai_narrow_test.dart -d macos \
//     --dart-define=KAPYNOTES_SYNC=false
//
// The panel opens from the page's sparkle, or at 400, where the toolbar
// keeps Kapy AI under More (KAP-900), from More. Under 760 it lies over the
// note:
// it checks that the panel sits inside the page with its margins and leads
// with the way back to the note. At 860 it stands beside the narrowed page,
// with the toolbar's sparkle and × in sight. Everywhere nothing overflows and
// Esc closes it after a click on its header. Each width is a screenshot open
// and another once Esc has closed it, in build/screenshots, for a person to
// look at.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_panel.dart';
import 'package:kapy_notes/ui/window_pane.dart';
import 'package:material_ui/material_ui.dart';

import '../test/fake_kapy_ai.dart';
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'kapy-ai-narrow-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  offlineBinding();

  const question = 'What is left on Call with Arjun?';
  const answer =
      'One task: send the deck this morning. The pricing page is due Friday.';

  for (final look in [AppearanceMode.dark, AppearanceMode.light]) {
    for (final width in [400.0, 520.0, 860.0]) {
      final name = 'kapy-ai-narrow-${width.toInt()}-${look.name}';
      testWidgets('the panel in a window ${width.toInt()} wide, ${look.name}', (
        tester,
      ) async {
        kapyAiAvailable = true;
        final ratio = tester.view.devicePixelRatio;
        tester.view.physicalSize = Size(width, 700) * ratio;
        addTearDown(tester.view.resetPhysicalSize);

        final asked = DateTime.now();
        final store = _MemoryStore();
        store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
        final notes = NotesStore(store);
        final tags = TagStore(store);
        final prefs = LayoutPrefs(store)..load();
        prefs.appearance = look;
        await notes.load();
        await tags.load();
        notes.create(
          body:
              'Call with Arjun\n'
              'Acme renewal, 40 seats from January\n'
              '☐ Send the deck this morning\n'
              'Pricing page due Friday',
        );
        final ai = FakeKapyAi(pro: true)
          ..set(
            model: KapyModel.cloud,
            current: KapyChat(
              id: 'c',
              title: question,
              createdAt: asked,
              updatedAt: asked,
              model: KapyModel.cloud,
              messages: [
                KapyMessage(
                  id: 'q',
                  role: KapyRole.user,
                  text: question,
                  at: asked,
                ),
                KapyMessage(
                  id: 'a',
                  role: KapyRole.assistant,
                  text: answer,
                  at: asked,
                  model: KapyModel.cloud,
                ),
              ],
            ),
          );

        await tester.pumpWidget(
          KapyNotesApp(
            store: store,
            notes: notes,
            rates: offlineRates(store),
            prefs: prefs,
            shortcuts: ShortcutPrefs(store)..load(),
            tags: tags,
            kapyAi: ai,
          ),
        );
        await tester.pumpAndSettle(const Duration(seconds: 1));

        final sparkle = find.byKey(const ValueKey('page-kapy-ai'));
        if (width == 400) {
          expect(sparkle, findsNothing, reason: 'Kapy AI waits in More');
          await tester.tap(find.byKey(const ValueKey('page-more')));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('page-more-kapy-ai')));
        } else {
          await tester.tap(sparkle);
        }
        await tester.pumpAndSettle();
        final panel = find.byKey(const ValueKey('kapy-ai-panel'));
        expect(panel, findsOneWidget);
        expect(tester.takeException(), isNull);
        final over = tester.getRect(panel);
        final page = tester.getRect(find.byType(KapyAiDock));
        if (page.width < kapyAiTakesPageBelow) {
          // Over the whole page, in from its edges as a pane is, leading with
          // the way back to the note.
          expect(
            over.left >= page.left + WindowPane.inset - 1 &&
                over.right <= page.right - WindowPane.inset + 1,
            isTrue,
            reason: 'the panel $over sits inside the page $page',
          );
          expect(find.byTooltip('Back to note'), findsOneWidget);
        } else {
          // Beside the narrowed page, with the toolbar's sparkle in sight.
          expect(find.byKey(const ValueKey('kapy-ai-overlay')), findsNothing);
          expect(
            tester.getRect(find.byKey(const ValueKey('page-kapy-ai'))).right,
            lessThanOrEqualTo(over.left),
          );
          expect(find.byTooltip('Close'), findsOneWidget);
          expect(find.byTooltip('Back to note'), findsNothing);
        }
        expect(find.textContaining(answer, findRichText: true), findsOneWidget);
        await screenshot(name);

        await tester.tap(
          find.descendant(of: panel, matching: find.text('Kapy AI')).first,
        );
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(panel, findsNothing, reason: 'Esc closes it');
        await screenshot('$name-esc');
      });
    }
  }
}
