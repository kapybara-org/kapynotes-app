// The toolbar row's clicks reach the Flutter view on a real Mac. The row
// sits in the title bar's 64 pt band, which WindowButtons grows
// (MainFlutterWindow.swift), so this asks AppKit which views it finds under
// a tab and the date there, and checks they are the same views as under a
// control well below the band, with no title bar view among them.
// Debug builds only: the answer comes from a debug-only channel in the
// runner.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/title_bar_click_test.dart -d macos \
//     --dart-define=KAPYNOTES_SYNC=false
import 'dart:ui' show Offset, Size;

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart' show ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:window_manager/window_manager.dart';

import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'title-bar-click-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

const _clicks = MethodChannel('kapynotes/test_clicks');

void main() {
  offlineBinding();

  testWidgets('AppKit finds the Flutter view, not the title bar, under a tab '
      'and the date', (tester) async {
    await windowManager.ensureInitialized();
    await windowManager.setBounds(const Offset(80, 80) & const Size(1280, 800));
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final notes = NotesStore(store);
    final prefs = LayoutPrefs(store)..load();
    final shortcuts = ShortcutPrefs(store)..load();
    await notes.load();
    notes.create(body: 'Lisbon trip budget\nFlights 420');
    if (!prefs.sidebarVisible) prefs.toggleSidebar();
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: shortcuts,
      ),
    );
    await tester.pumpAndSettle(const Duration(seconds: 1));
    await screenshot('title-bar-click-row');

    Future<List<String>> viewsUnder(String key, {bool band = true}) async {
      final at = tester.getCenter(find.byKey(ValueKey(key)).first);
      if (band) expect(at.dy, lessThan(64), reason: '$key in the band');
      final views = await _clicks.invokeListMethod<String>('hitTest', {
        'x': at.dx,
        'y': at.dy,
      });
      // ignore: avoid_print
      print('VIEWS under $key at $at: ${views!.join(' < ')}');
      return views;
    }

    final control = await viewsUnder('rail-settings', band: false);
    expect(control, isNotEmpty);
    for (final key in ['note-tabs-new', 'day-strip-date', 'page-more']) {
      final views = await viewsUnder(key);
      expect(views, control, reason: key);
      expect(views.where((view) => view.contains('Titlebar')), isEmpty);
    }
  });
}
