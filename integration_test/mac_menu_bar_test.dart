// The Mac's menu bar on a real Mac (KAP-1035): File, View, Note and Window
// with a note open, each opened in turn and read off the whole screen as
// build/screenshots/mac-menu-<menu>-device.png, with its items as the menu
// bar holds them printed as MAC_MENU lines.
//
//   KAPYNOTES_DEVICE_SHOTS=macos flutter drive \
//     --driver test_driver/integration_test.dart \
//     --target integration_test/mac_menu_bar_test.dart -d macos \
//     --dart-define=KAPYNOTES_SYNC=false \
//     --dart-define=KAPYNOTES_DEVICE_SHOTS=macos
//
// The host opens each menu as a click on the menu bar does, so it needs the
// permission to control the computer, which GitHub's macOS runners give.
// Without a host that reads the screen, or off a Mac, it is skipped.
import 'dart:io' show Platform;
import 'dart:ui' show Offset, Size;

import 'package:flutter/widgets.dart' show ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow;
import 'package:window_manager/window_manager.dart';

import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'mac-menu-bar-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  offlineBinding();

  testWidgets('each of the menu bar\'s menus, open over a note', (
    tester,
  ) async {
    await windowManager.ensureInitialized();
    await windowManager.setBounds(const Offset(0, 40) & const Size(1100, 640));
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data[Onboarding.setupKey] = true;
    final notes = NotesStore(store);
    final prefs = LayoutPrefs(store)..load();
    final shortcuts = ShortcutPrefs(store)..load();
    await notes.load();
    notes.create(
      body:
          'Lisbon trip budget\n'
          'tram = 12 eur\n'
          'lunch = 14 eur\n'
          'tram + lunch',
    );
    if (!prefs.sidebarVisible) prefs.toggleSidebar();
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: shortcuts,
        tags: TagStore(store),
        folders: FolderStore(store),
        days: NoteDayStore(store),
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await tester.tap(find.widgetWithText(NoteRow, 'Lisbon trip budget'));
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.byKey(const ValueKey('page-more')), findsOneWidget);

    for (final menu in ['File', 'View', 'Note', 'Window']) {
      expect(await deviceAction('menu:$menu'), isNull, reason: menu);
      await tester.pump(const Duration(milliseconds: 300));
      await deviceShot('mac-menu-${menu.toLowerCase()}', screen: true);
      expect(await deviceAction('menu-close'), isNull, reason: menu);
      await tester.pumpAndSettle();
    }
  }, skip: !Platform.isMacOS || !hostReadsScreens);
}
