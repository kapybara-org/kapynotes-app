// ⌘H hides Kapy Notes on a real Mac, as it hides every Mac app, and Hidden
// Notes answers to ⌃⌘H instead. This presses ⌘H with the caret in a note,
// sees the app hidden, brings it back with the caret where it was, opens
// Hidden Notes with ⌃⌘H, and hides the app again from Hidden Notes, which
// then locks as it does when the app goes out of sight any other way.
//
// The keys go through AppKit from NSApp.sendEvent down, as the keyboard's
// do, menus and key equivalents included. Debug builds only: they come from
// a debug-only channel in the runner.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/hide_app_test.dart -d macos \
//     --dart-define=KAPYNOTES_SYNC=false

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/editor/note_editor.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/hidden_notes_gate.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'hide-app-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// Opens at once: the gate has its own tests.
class _OpenGate implements HiddenNotesGate {
  @override
  Future<bool> ensureConfigured(BuildContext context) async => true;

  @override
  Future<bool> unlock(BuildContext context) async => true;

  @override
  Future<bool> isConfigured() async => true;

  @override
  Future<bool> usesPin() async => false;

  @override
  Future<bool> changePin(BuildContext context) async => false;
}

const _keys = MethodChannel('kapynotes/test_keys');

/// The macOS key code of H.
const _keyH = 4;

void main() {
  offlineBinding();

  testWidgets('⌘H hides the app and brings it back as it was, and ⌃⌘H opens '
      'Hidden Notes', (tester) async {
    await windowManager.ensureInitialized();
    await windowManager.setBounds(const Offset(80, 80) & const Size(1280, 800));
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final notes = NotesStore(store);
    final prefs = LayoutPrefs(store)..load();
    final shortcuts = ShortcutPrefs(store)..load();
    await notes.load();
    final private = notes.create(body: 'Private note');
    notes.hide(private.id);
    const written = 'Hide check\nThe caret stays here';
    final check = notes.create(body: written);
    if (!prefs.sidebarVisible) prefs.toggleSidebar();
    expect(
      shortcuts.bindingFor(ShortcutAction.toggleHiddenFolder)!.keycapLabel,
      '⌃⌘H',
    );
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: shortcuts,
        hiddenNotesGate: _OpenGate(),
      ),
    );

    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
    }

    /// Pumps until [done], for up to 4 seconds.
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 40 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
    }

    /// Says what comes next, so a test that stops names its place.
    void step(String what) {
      // ignore: avoid_print
      print('HIDE $what');
    }

    var hidden = false;
    // A test that stops while the app is hidden would leave the teardown
    // pumping for a frame that never comes.
    addTearDown(() => _keys.invokeMethod<void>('unhide'));

    /// Asks AppKit until the app is hidden or not, as [want] says, for up to
    /// 4 seconds. A hidden app draws no frames, and a pump waits for one, so
    /// this pumps only once the app is back.
    Future<void> untilHidden(bool want) async {
      for (var i = 0; i < 40; i++) {
        hidden = (await _keys.invokeMethod<bool>('hidden'))!;
        if (hidden == want) break;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      // ignore: avoid_print
      print('HIDE hidden $hidden');
      if (!hidden) await settle();
    }

    Future<void> press({bool control = false}) =>
        _keys.invokeMethod<void>('press', {
          'characters': 'h',
          'keyCode': _keyH,
          'command': true,
          'control': control,
        });

    NoteField field() => tester.widget<NoteField>(
      find.descendant(
        of: find.byType(NoteEditor),
        matching: find.byType(NoteField),
      ),
    );
    String? space() => tester
        .widget<Text>(find.byKey(const ValueKey('sidebar-space-title')))
        .data;

    await settle();
    await _keys.invokeMethod<void>('activate', {'on': true});
    await settle();
    // ignore: avoid_print
    print('HIDE ${await _keys.invokeMethod<String>('active')}');

    // The note open, from its row in the list, and the caret in it, mid-line.
    // The page draws its lines itself, so no text finder sees them.
    step('opening the note');
    await tester.tap(find.textContaining('Hide check').first);
    final page = find.byType(NoteEditor);
    await until(() => page.evaluate().isNotEmpty);
    await tester.tap(page.first);
    await settle();
    final at = field().controller.text.indexOf('stays');
    field().controller.selection = TextSelection.collapsed(offset: at);
    await settle();
    expect(field().focusNode.hasFocus, isTrue);
    final body = field().controller.text;

    step('⌘H');
    await press();
    await untilHidden(true);
    expect(hidden, isTrue, reason: '⌘H hides the app');

    step('back');
    await _keys.invokeMethod<void>('unhide');
    await untilHidden(false);
    await until(() => field().focusNode.hasFocus);
    await screenshot('hide-app-back');
    expect(hidden, isFalse);
    expect(field().focusNode.hasFocus, isTrue, reason: 'the caret came back');
    expect(field().controller.selection, TextSelection.collapsed(offset: at));
    expect(field().controller.text, body, reason: '⌘H typed nothing');

    step('⌃⌘H');
    await press(control: true);
    await until(() => space() == 'Hidden');
    await screenshot('hide-app-hidden-notes');
    expect(space(), 'Hidden', reason: '⌃⌘H opens Hidden Notes');
    expect(await _keys.invokeMethod<bool>('hidden'), isFalse);
    final stored = notes.notes.firstWhere((note) => note.id == check.id).body;
    // ignore: avoid_print
    print('HIDE after ⌃⌘H the note holds "${stored.replaceAll('\n', r'\n')}"');
    expect(stored, written, reason: '⌃⌘H typed and deleted nothing');

    // Out of sight with ⌘H, Hidden Notes locks, as it does when the app is
    // hidden from its menu or another app comes in front.
    step('⌘H from Hidden Notes');
    await press();
    await untilHidden(true);
    expect(hidden, isTrue);
    step('back again');
    await _keys.invokeMethod<void>('unhide');
    await untilHidden(false);
    await until(() => space() != 'Hidden');
    await screenshot('hide-app-locked');
    expect(space(), isNot('Hidden'), reason: 'Hidden Notes locked');
  });
}
