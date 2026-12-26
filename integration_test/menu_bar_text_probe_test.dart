// KAP-1014, a probe on a real Mac and never a check of its own: the menu bar
// panel opened and closed again and again over the whole app, with the main
// window hidden as when it's closed to the menu bar, holding the home page
// with a full list and a long note. With mac.yml's `film` input the run is
// filmed, and every frame of the panel is read afterwards for text drawn
// wrong. MENUBAR_PROBE lines give each opening's time, to find it in the
// film.
import 'dart:io';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/desktop_integration.dart';
import 'package:kapy_notes/data/editor_workspace.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:window_manager/window_manager.dart';

import '../test/fake_kapy_ai.dart';
import 'offline_binding.dart';
import 'rates_support.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'menu-bar-text-probe.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;

  @override
  void putNow(String key, Object? value) => data[key] = value;
}

const _openings = 24;

void main() {
  final binding = offlineBinding();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  kapyAiAvailable = true;

  testWidgets('the panel opened $_openings times over the hidden home page', (
    tester,
  ) async {
    void mark(String what) => stdout.writeln(
      'MENUBAR_PROBE $what at=${DateTime.now().millisecondsSinceEpoch}',
    );
    await windowManager.ensureInitialized();
    await windowManager.setBounds(const Rect.fromLTWH(0, 30, 1000, 680));
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final notes = NotesStore(store);
    final tags = TagStore(store);
    final days = NoteDayStore(store);
    final prefs = LayoutPrefs(store)..load();
    final shortcuts = ShortcutPrefs(store)..load();
    await notes.load();
    await tags.load();
    await days.load();
    const words =
        'The quarterly plan, the hiring notes and the long list of what '
        'the design review asked for: spacing, colour, the empty states, '
        'the menu bar, the panel, the countdown and every word in it.';
    for (var i = 1; i <= 40; i++) {
      notes.create(body: 'Note $i about the week\n$words');
    }
    final long = notes.create(
      body: [
        'A long note to read',
        for (var i = 1; i <= 60; i++) '$i. $words',
      ].join('\n'),
    );
    store.data[EditorWorkspace.storeKey] = {
      'tabs': [
        {
          'panes': [long.id],
        },
      ],
      'tab': 0,
    };
    final tasks = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
    );
    await tasks.load();
    if (!prefs.sidebarVisible) prefs.toggleSidebar();
    final integration = DesktopIntegration(layoutPrefs: prefs);
    final panel = integration.panel;

    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: shortcuts,
        tags: tags,
        days: days,
        tasks: tasks,
        kapyAi: FakeKapyAi(),
        desktopIntegration: integration,
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    mark('home');
    await Future<void>.delayed(const Duration(seconds: 2));

    // Closed to the menu bar: the window goes, the app and its page stay.
    await windowManager.hide();
    for (var i = 1; i <= _openings; i++) {
      expect(await panel.open(), isTrue, reason: 'opening $i');
      mark('open $i');
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      await panel.close();
      mark('closed $i');
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    // flutter_test draws once more after the test; only a window on screen
    // draws.
    await windowManager.show();
  }, timeout: const Timeout(Duration(minutes: 6)));
}
