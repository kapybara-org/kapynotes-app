// KAP-1014, a second probe on a real Mac and never a check of its own: the
// scene the garble was first filmed in, on main. The panel holds its empty
// state ("No notes yet" and the key chips) with the caret in its field, over
// a main window that is hidden from the start and holds Settings › Calendars.
// It is opened and held again and again; with mac.yml's `film` input the run
// is filmed and every frame of the panel is read afterwards for text drawn
// wrong. MENUBAR_PROBE lines give each opening's time, to find it in the film.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/menu_bar_panel.dart';
import 'package:kapy_notes/core/permissions.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/calendars_pane.dart';
import 'package:kapy_notes/ui/menu_bar_panel.dart';
import 'package:kapy_notes/ui/settings_dialog.dart';
import 'package:kapy_notes/ui/tasks/tasks_controller.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../test/calendar/calendar_fakes.dart';
import 'offline_binding.dart';

const _openings = 24;

void main() {
  final binding = offlineBinding();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('the empty panel opened $_openings times over hidden Settings', (
    tester,
  ) async {
    void mark(String what) => stdout.writeln(
      'MENUBAR_PROBE $what at=${DateTime.now().millisecondsSinceEpoch}',
    );
    await windowManager.ensureInitialized();
    await windowManager.hide();

    final store = MemoryLocalStore();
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
    final controller = MenuBarPanelController(takesKey: false);
    expect(await controller.isSupported, isTrue);

    const work = CalendarInfo(
      kind: CalendarKind.apple,
      accountId: deviceAccountId,
      id: 'work',
      name: 'Work',
      color: Color(0xFF6D88BE),
      group: 'iCloud',
    );
    final device = FakeDeviceCalendar(access: PermissionState.allowed)
      ..list = [work];
    final source = fakeSource(keychain: MemorySecureStore(), device: device);
    source.prefs.deviceCalendarsOn = true;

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
            inWindow: (act) async {},
            isTaken: (_) => false,
            now: notes.now,
          ),
        ),
        child: CalendarScope(
          source: source,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: KapyTheme.light(),
            home: Scaffold(
              body: SettingsDialog(
                layoutPrefs: LayoutPrefs(store)
                  ..load()
                  ..keepRunningInBackground = true,
                shortcuts: shortcuts,
                rates: RatesRepository(store),
                notes: notes,
                section: SettingsSection.calendars,
              ),
            ),
          ),
        ),
      ),
    );
    mark('pumped');

    for (var i = 1; i <= _openings; i++) {
      expect(await controller.open(), isTrue, reason: 'opening $i');
      await tester.pumpAndSettle();
      expect(find.text('No notes yet'), findsOneWidget);
      mark('open $i');
      await Future<void>.delayed(const Duration(milliseconds: 2500));
      await controller.close();
      mark('closed $i');
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    // flutter_test draws once more after the test; only a window on screen
    // draws.
    await windowManager.show();
    await tester.pumpAndSettle();
    controller.dispose();
    tasks.dispose();
    library.dispose();
  }, timeout: const Timeout(Duration(minutes: 6)));
}
