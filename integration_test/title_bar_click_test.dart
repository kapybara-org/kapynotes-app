// Clicks on the toolbar row reach the app on a real Mac. The row sits in
// the title bar's 64 pt band, where AppKit's own title bar view lies over
// the Flutter view (WindowButtons in MainFlutterWindow.swift), so this
// clicks a tab and the date there through macOS itself, once through the
// system's event queue and once through AppKit's dispatch, and checks the
// tab switched and the navigator opened. Screenshots land in
// build/screenshots. Debug builds only: the click comes from a debug-only
// channel in the runner.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/title_bar_click_test.dart -d macos \
//     --dart-define=KAPYNOTES_SYNC=false
import 'dart:ui' show Offset, Size;

import 'package:flutter/services.dart' show LogicalKeyboardKey, MethodChannel;
import 'package:flutter/widgets.dart' show ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/day_strip.dart';
import 'package:kapy_notes/ui/note_tabs.dart';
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
  final binding = offlineBinding();
  // The clicks come from macOS, so they reach the app, not the test.
  binding.shouldPropagateDevicePointerEvents = true;

  testWidgets('a tab and the date take clicks in the title bar band', (
    tester,
  ) async {
    binding.shouldPropagateDevicePointerEvents = true;
    await windowManager.ensureInitialized();
    await windowManager.setBounds(const Offset(80, 80) & const Size(1280, 800));
    await windowManager.focus();
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final notes = NotesStore(store);
    final prefs = LayoutPrefs(store)..load();
    final shortcuts = ShortcutPrefs(store)..load();
    await notes.load();
    final lisbon = notes.create(body: 'Lisbon trip budget\nFlights 420');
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
    await tester.tap(find.byKey(ValueKey(lisbon.id)).first);
    await tester.pumpAndSettle();
    String? active() =>
        tester.widget<NoteTabRow>(find.byType(NoteTabRow)).activeId;
    // A tab goes by its own id, not its note's.
    final first = active();
    await tester.tap(find.byKey(const ValueKey('note-tabs-new')));
    await tester.pumpAndSettle();

    final other = active();
    expect(other, isNot(first));
    final tab = find.byKey(ValueKey('note-tab-$first'));
    final date = find.byKey(const ValueKey('day-strip-date'));
    final month = find.byKey(const ValueKey('day-strip-month'));

    Future<String?> click(Finder target, String via, {bool band = true}) async {
      final at = tester.getCenter(target);
      if (band) expect(at.dy, lessThan(64), reason: 'in the title bar band');
      final found = await _clicks.invokeMethod<String>('click', {
        'x': at.dx,
        'y': at.dy,
        'via': via,
      });
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await tester.pump(DayNavigator.openDelay);
      await tester.pumpAndSettle();
      return found;
    }

    final results = <String, bool>{};
    final settings = find.byKey(const ValueKey('rail-settings'));
    final done = find.byKey(const ValueKey('settings-done'));
    for (final via in ['cg', 'appkit']) {
      // A click well below the band first, to show the click itself
      // reaches the app.
      final onSettings = await click(settings, via, band: false);
      results['$via control'] = done.evaluate().isNotEmpty;
      // ignore: avoid_print
      print(
        'CLICK $via control: AppKit finds $onSettings; Settings open '
        '${done.evaluate().isNotEmpty}',
      );
      if (done.evaluate().isNotEmpty) {
        await tester.tap(done);
        await tester.pumpAndSettle();
      }

      await tester.tap(find.byKey(ValueKey('note-tab-$other')));
      await tester.pumpAndSettle();
      expect(active(), other);

      final onTab = await click(tab, via);
      results['$via tab'] = active() == first;
      // ignore: avoid_print
      print(
        'CLICK $via tab: AppKit finds $onTab; switched ${active() == first}',
      );
      await screenshot('title-bar-click-$via-tab');

      final onDate = await click(date, via);
      results['$via date'] = month.evaluate().isNotEmpty;
      // ignore: avoid_print
      print(
        'CLICK $via date: AppKit finds $onDate; navigator open '
        '${month.evaluate().isNotEmpty}',
      );
      await screenshot('title-bar-click-$via-date');
      expect(onTab, isNot(contains('Titlebar')));
      expect(onDate, isNot(contains('Titlebar')));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }
    // AppKit's dispatch needs no permission; the event queue may need the
    // runner's Accessibility grant, so its result is printed above.
    expect(results['appkit tab'], isTrue);
    expect(results['appkit date'], isTrue);
  });
}
