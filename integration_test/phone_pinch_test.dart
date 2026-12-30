// Words selected in a note stay so while it scrolls (KAP-1106), and two
// fingers make its writing, and nothing else, bigger (KAP-1107): the whole app
// on a real phone, tablet or simulator, over a note kept in memory.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/phone_pinch_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/iconography.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:material_ui/material_ui.dart';

import '../test/support/note_driver.dart';
import '../test/support/store_updates.dart';
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'phone-pinch-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

final _body = [
  'Trip to Goa',
  for (var i = 1; i <= 120; i++) 'Line $i has words',
].join('\n');

void main() {
  offlineBinding();

  testWidgets('selected words stay so through a scroll, and a pinch changes '
      'the size of the writing alone', (tester) async {
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final prefs = LayoutPrefs(store)..load();
    prefs.appearance = AppearanceMode.dark;
    final notes = NotesStore(store);
    await notes.load();
    notes.create(body: _body);

    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        storeUpdates: quietStoreUpdates(store),
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    if (find.byType(NoteEditor).evaluate().isEmpty) {
      await tester.tap(find.text('Trip to Goa').first);
      await tester.pumpAndSettle(const Duration(seconds: 1));
    }
    final note = NoteDriver(tester);
    final scroll = note.state.widget.scrollController;

    Rect box(String words) {
      final start = note.value.text.indexOf(words);
      final box = note
          .boxesFor(
            TextSelection(
              baseOffset: start,
              extentOffset: start + words.length,
            ),
          )
          .first
          .toRect();
      return note.toGlobal(box.topLeft) & box.size;
    }

    // The menu comes back a moment after the note stops moving, as it does
    // once the keyboard is up, and nothing is drawn until then.
    Future<void> menuBack() async {
      for (var i = 0; i < 50 && find.text('Copy').evaluate().isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsOneWidget);
    }

    // Two taps select a word on every phone. A long press on an iPhone moves
    // the cursor instead when the note already has the keyboard. The keyboard
    // is up before the two, as a simulator can take longer to raise it than
    // two taps may be apart.
    Offset word() => box('Line 9 ').centerLeft + const Offset(12, 0);
    await tester.tapAt(word());
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    final twice = word();
    await tester.tapAt(twice);
    await tester.tapAt(twice);
    await tester.pumpAndSettle();
    final selected = note.value.selection;
    expect(selected.isCollapsed, isFalse);
    await menuBack();
    await screenshot('pinch-words-selected', device: true);

    final before = scroll.offset;
    // The finger moves as it lands: a slow simulator can take so long over the
    // first frame that a still finger counts as a long press.
    final finger = await tester.startGesture(box('Line 5 ').centerRight);
    for (var i = 0; i < 20; i++) {
      await finger.moveBy(Offset(0, i == 0 ? -24 : -note.rowHeight / 5));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(before));
    expect(note.value.selection, selected);
    expect(note.state.widget.focusNode.hasFocus, isTrue);
    expect(note.selectionColor, isNotNull);
    await menuBack();
    await screenshot('pinch-words-selected-scrolled', device: true);

    // Everything drawn round the note, by its icons.
    List<Rect> around() => [
      for (final icon in find.byType(KapyIcon).evaluate())
        if (icon.findAncestorWidgetOfExactType<NoteEditor>() == null)
          tester.getRect(find.byWidget(icon.widget)),
    ];
    final chrome = around();
    expect(chrome, isNotEmpty);
    // Side by side on a line clear of the menu and the handles.
    final between = Offset(
      tester.getCenter(find.byType(NoteEditor)).dx,
      box('Line 12 ').center.dy,
    );
    final height = box('Line 12 ').height;
    final keyboard = tester.view.viewInsets.bottom;

    final first = await tester.createGesture(pointer: 71);
    final second = await tester.createGesture(pointer: 72);
    await first.down(between - const Offset(50, 0));
    await second.down(between + const Offset(50, 0));
    for (var i = 1; i <= 20; i++) {
      await first.moveTo(between - Offset(50 + i * 2, 0));
      await second.moveTo(between + Offset(50 + i * 2, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    final held = box('Line 12 ');
    expect(held.height, greaterThan(height * 1.3));
    expect((held.center.dy - between.dy).abs(), lessThan(5));
    await tester.pump(const Duration(milliseconds: 200));
    await first.up();
    await second.up();
    await tester.pumpAndSettle();
    await menuBack();

    expect(box('Line 12 ').height, closeTo(held.height, 0.5));
    expect((box('Line 12 ').center.dy - held.center.dy).abs(), lessThan(1));
    expect(around(), chrome);
    expect(tester.view.viewInsets.bottom, keyboard);
    expect(note.value.selection, selected);
    expect(note.value.text, _body);
    expect(prefs.editorTextScale, greaterThan(1.3));
    expect(
      (LayoutPrefs(store)..load()).editorTextScale,
      prefs.editorTextScale,
      reason: 'the size is kept',
    );
    expect(tester.takeException(), isNull);
    await screenshot('pinch-writing-bigger', device: true);
  });
}
