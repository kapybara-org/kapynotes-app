// KAP-1014, a probe on a real Mac and never a check of its own: whether text
// first drawn while another view is on screen, or while the window is hidden,
// stays drawn wrong. The whole app; a note opened in a new tab, its title new
// to the tab's size, in one of three scenes. With mac.yml's `film` input the
// run is filmed and the window's bar read afterwards. GLYPH_PROBE lines give
// each step's time. Each *_test.dart file beside this one is one launch.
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

enum GlyphScene {
  /// The window in sight the whole time: the panel opened and closed three
  /// times, then a new note opened in a tab.
  visible,

  /// The window hidden, as when it's closed to the menu bar: the panel
  /// opened and closed three times, then opened again and the new note
  /// opened in a tab under it; the window comes back at the end.
  hidden,

  /// No panel at all: the new note opened in a tab of the window in sight.
  plain,
}

/// A note's title no earlier frame of the run has drawn at the tab's size.
const probeTitle = 'Quixotic zebra jumps 4:02 AM';

void run(GlyphScene scene) {
  final binding = offlineBinding();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  kapyAiAvailable = true;

  testWidgets('a note opened in a tab, ${scene.name}', (tester) async {
    void mark(String what) => stdout.writeln(
      'GLYPH_PROBE ${scene.name} $what at=${DateTime.now().millisecondsSinceEpoch}',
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
    for (var i = 1; i <= 6; i++) {
      notes.create(
        body: 'Note $i about the week\nThe plan, the list, the rest.',
      );
    }
    final first = notes.create(body: 'Welcome to Kapy Notes\nA first note.');
    store.data[EditorWorkspace.storeKey] = {
      'tabs': [
        {
          'panes': [first.id],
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

    void openProbeNote() {
      final made = notes.create(
        body: '$probeTitle\nWritten while the panel was open.',
      );
      integration.window!.openNewNote(made.id);
      mark('tab');
    }

    if (scene == GlyphScene.plain) {
      openProbeNote();
    } else {
      if (scene == GlyphScene.hidden) {
        await windowManager.hide();
        mark('hidden');
      }
      for (var i = 1; i <= 3; i++) {
        expect(await panel.open(), isTrue, reason: 'opening $i');
        mark('open $i');
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        await panel.close();
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      if (scene == GlyphScene.visible) {
        openProbeNote();
      } else {
        expect(await panel.open(), isTrue);
        mark('open 4');
        await Future<void>.delayed(const Duration(milliseconds: 600));
        openProbeNote();
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        await panel.close();
        await windowManager.show();
        mark('shown');
      }
    }
    await Future<void>.delayed(const Duration(seconds: 3));
    mark('check');
    await Future<void>.delayed(const Duration(seconds: 2));
  }, timeout: const Timeout(Duration(minutes: 4)));
}
