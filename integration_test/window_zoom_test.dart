// The window's zoom on a real Mac once the menu bar panel has opened
// (KAP-1015): with the panel the app has two views, and the work area must
// still be read, so a zoomed window keeps within its screen.
//
// It runs on the Mac's CI runner (tool/ci/mac_tests.sh), whose screen is
// small enough that the largest zoom's smallest window doesn't fit it.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/desktop_integration.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/core/window_placement.dart';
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

import 'offline_binding.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'window-zoom-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;

  @override
  void putNow(String key, Object? value) => data[key] = value;
}

void main() {
  final binding = offlineBinding();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets(
    'after the panel has opened, the largest zoom keeps the window on its '
    'screen',
    (tester) async {
      MainWindowScreens.install();
      await windowManager.ensureInitialized();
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
      final integration = DesktopIntegration(layoutPrefs: prefs);
      final controller = integration.panel;
      addTearDown(() {
        integration.dispose();
        tasks.dispose();
        library.dispose();
      });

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
          child: const ColoredBox(color: Color(0xFFFFFFFF)),
        ),
      );

      expect(await controller.open(), isTrue);
      await tester.pumpAndSettle();
      await controller.close();
      expect(
        binding.platformDispatcher.views,
        hasLength(2),
        reason: 'the panel is a second view',
      );

      final area = await workAreaHolding(await windowManager.getBounds());
      expect(area, isNotNull, reason: 'the work area is read with two views');
      await windowManager.setBounds(
        area!.topLeft & LayoutPrefs.minimumWindowSize,
      );
      await tester.pumpAndSettle();

      prefs.zoom = LayoutPrefs.zoomLevels.last;
      await Future<void>.delayed(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      final bounds = await windowManager.getBounds();
      stdout.writeln('WINDOW_ZOOM area=$area bounds=$bounds');
      expect(
        bounds.height,
        lessThanOrEqualTo(area.height + 0.5),
        reason: 'the window is no taller than its screen',
      );
      expect(
        bounds.bottom,
        lessThanOrEqualTo(area.bottom + 0.5),
        reason: 'the window keeps on its screen',
      );
      expect(bounds.width, greaterThanOrEqualTo(800 - 0.5));
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
