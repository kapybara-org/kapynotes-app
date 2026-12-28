// The menu bar panel as the app wires it, on in-memory stores, for the Mac's
// integration tests: integration_test/menu_bar_panel_test.dart and
// integration_test/menu_bar_meetings_test.dart, each of which pumps it in one
// test only.
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/next_meetings.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/menu_bar_panel.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/menu_bar_panel.dart';
import 'package:kapy_notes/ui/tasks/tasks_controller.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'menu-bar-panel-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;

  @override
  void putNow(String key, Object? value) => data[key] = value;
}

typedef MenuBarPanelParts = ({
  NotesStore notes,
  TasksController tasks,
  LayoutPrefs prefs,
  MenuBarPanelController controller,
  List<String> opened,
});

/// The panel as the app wires it, on in-memory stores, with the main window
/// hidden so that nothing but the panel is ever on screen: listing [meetings]
/// when given, with [window] drawn in the main window for when it shows.
/// [handedOn] is for a test that gives the controller to a
/// DesktopIntegration, whose dispose disposes it.
Future<MenuBarPanelParts> pumpMenuBarPanel(
  WidgetTester tester, {
  required bool takesKey,
  NextMeetings? meetings,
  Widget window = const SizedBox.shrink(),
  bool handedOn = false,
}) async {
  await windowManager.ensureInitialized();
  await windowManager.hide();

  final store = _MemoryStore();
  final notes = NotesStore(store);
  await notes.load();
  final library = TaskLibrary(
    notes: notes,
    store: store,
    storage: MemoryDocStorage(),
  );
  await library.load();
  final tasks = TasksController(
    notes: notes,
    library: library,
    canEdit: (_) => true,
  );
  final prefs = LayoutPrefs(store)..load();
  final shortcuts = ShortcutPrefs(store)..load();
  final controller = MenuBarPanelController(takesKey: takesKey);
  final opened = <String>[];
  addTearDown(() async {
    if (!handedOn) {
      await controller.close();
      controller.dispose();
    }
    tasks.dispose();
    library.dispose();
  });

  expect(await controller.isSupported, isTrue);

  await tester.pumpWidget(
    ViewAnchor(
      view: MenuBarPanelView(
        controller: controller,
        look: ({ratio}) => (
          light: KapyTheme.light(ratio: ratio),
          dark: KapyTheme.dark(ratio: ratio),
          mode: prefs.appearance.themeMode,
        ),
        lookChanges: prefs.appearanceListenable,
        panel: (context) => MenuBarPanel(
          controller: controller,
          notes: notes,
          tasks: tasks,
          prefs: prefs,
          shortcuts: shortcuts,
          canEdit: (_) => true,
          inWindow: (act) async => act((
            openNote: (id) => opened.add('note $id'),
            openNewNote: (id) => opened.add('new note $id'),
            openTasks: () => opened.add('tasks'),
            openTask: (id) => opened.add('task $id'),
            openMeeting: (id) => opened.add('meeting $id'),
            openDayEntry: (_) => opened.add('day entry'),
            showMeeting: (event) => opened.add('show meeting ${event.title}'),
            find: () => opened.add('find'),
            newTask: () => opened.add('new task'),
            openSettings: () => opened.add('settings'),
            openKeepRunning: () => opened.add('keep running'),
            openMenuBarSettings: () => opened.add('menu bar settings'),
            openSpeechLanguage: () => opened.add('speech language'),
            explainNoteLimit: () => opened.add('limit'),
          )),
          isTaken: (_) => false,
          meetings: meetings,
          openLink: (link) async {
            opened.add('link $link');
            return true;
          },
          now: notes.now,
        ),
      ),
      child: window,
    ),
  );
  return (
    notes: notes,
    tasks: tasks,
    prefs: prefs,
    controller: controller,
    opened: opened,
  );
}
