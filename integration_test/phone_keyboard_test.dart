// The ask bar's box (KAP-1000) in the whole app on a real phone or
// simulator, over notes kept in memory, with a Kapy AI that never reaches a
// model or the network:
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/phone_keyboard_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
//
// The bar opens its box with the field ready and the keyboard up over the
// tabs; a tap on the page behind puts the box and the keyboard away, so the
// bar takes a tap again (KAP-337). Each state is a shot, the keyboard
// included where tool/ci/phone_screenshots.sh names the device.
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:material_ui/material_ui.dart';

import '../test/fake_kapy_ai.dart';
import '../test/support/store_updates.dart';
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'phone-keyboard-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  offlineBinding();

  /// The app in [mode] on Notes, with the ask bar's box open.
  Future<FakeKapyAi> openAskBox(
    WidgetTester tester,
    AppearanceMode mode,
  ) async {
    kapyAiAvailable = true;
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final notes = NotesStore(store);
    final prefs = LayoutPrefs(store)..load();
    prefs.appearance = mode;
    await notes.load();
    notes.create(body: 'Call with Arjun\nSend the deck this morning');
    final ai = FakeKapyAi(pro: true)..set(model: KapyModel.cloud);

    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        storeUpdates: quietStoreUpdates(store),
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
        kapyAi: ai,
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    final back = find.byKey(const ValueKey('note-back'));
    if (back.evaluate().isNotEmpty) {
      await tester.tap(back);
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const ValueKey('kapy-ask-bar')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('kapy-ask-box')), findsOneWidget);
    return ai;
  }

  /// Pumps frames until [ready], and fails naming [what] if it never is.
  Future<void> until(
    WidgetTester tester,
    bool Function() ready,
    String what,
  ) async {
    for (var i = 0; i < 100 && !ready(); i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(ready(), isTrue, reason: 'waited 10 s for $what');
    await tester.pumpAndSettle();
  }

  bool focused(WidgetTester tester, Finder field) => tester
      .widget<EditableText>(
        find.descendant(of: field, matching: find.byType(EditableText)),
      )
      .focusNode
      .hasFocus;

  for (final mode in [AppearanceMode.dark, AppearanceMode.light]) {
    testWidgets('the box opens ready to type, and a tap on the page behind '
        'puts it and the keyboard away, ${mode.name}', (tester) async {
      final ai = await openAskBox(tester, mode);
      final field = find.byKey(const ValueKey('kapy-ask-field'));
      // A device with a hardware keyboard attached raises no software one,
      // so this reads the field's focus rather than viewInsets.
      expect(focused(tester, field), isTrue, reason: 'ready to type');
      await tester.pumpAndSettle(const Duration(milliseconds: 500));
      await screenshot('kapy-ask-box-keyboard-up-${mode.name}', device: true);

      await tester.tapAt(const Offset(200, 140));
      await until(
        tester,
        () => find.byKey(const ValueKey('kapy-ask-box')).evaluate().isEmpty,
        'the box to go',
      );
      await until(
        tester,
        () => tester.view.viewInsets.bottom == 0,
        'the keyboard to go down',
      );
      expect(ai.calls, isNot(contains(startsWith('ask:'))));
      expect(tester.takeException(), isNull);
      await screenshot(
        'kapy-ask-box-keyboard-closed-${mode.name}',
        device: true,
      );

      await tester.tap(find.byKey(const ValueKey('kapy-ask-bar')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('kapy-ask-box')),
        findsOneWidget,
        reason: 'the bar takes a tap again',
      );
    });
  }
}
