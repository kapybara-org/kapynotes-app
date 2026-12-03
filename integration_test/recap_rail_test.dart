// The timeline's rail in the desktop list (KAP-598): an earlier month opens
// straight to its days, each under its day's title, with no week rows, and
// a day's recap popover reaches its week, and the week before by ‹. Shots
// of each, dark and light, for the design check.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/recap_rail_test.dart -d macos \
//     --dart-define=KAPYNOTES_SYNC=false
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_chat_book.dart';
import 'package:kapy_notes/ai/period_scope.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_board.dart';
import 'package:kapy_notes/ui/recaps/recap_rail.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../test/fake_kapy_ai.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'recap-rail-desktop-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

Finder _key(String key) => find.byKey(ValueKey(key));

/// The widgets whose string key starts with [prefix].
Finder _keyed(String prefix) => find.byWidgetPredicate(
  (widget) => switch (widget.key) {
    ValueKey<String>(:final value) => value.startsWith(prefix),
    _ => false,
  },
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  for (final appearance in [AppearanceMode.dark, AppearanceMode.light]) {
    testWidgets("an earlier month lists its days, and a day's recap reaches "
        'its week and the one before, ${appearance.name}', (tester) async {
      kapyAiAvailable = true;
      await windowManager.ensureInitialized();
      await windowManager.setBounds(Offset.zero & const Size(1100, 640));
      final today = DateTime.now();
      var clock = today;
      final store = _MemoryStore();
      store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
      final notes = NotesStore(store, now: () => clock);
      final tags = TagStore(store);
      final folders = FolderStore(store);
      final chats = KapyChatBook(_MemoryStore());
      final prefs = LayoutPrefs(store)..load();
      prefs.appearance = appearance;
      await notes.load();
      await tags.load();
      await folders.load();
      await chats.load();
      for (var back = 45; back > 0; back--) {
        for (final (hour, body) in [
          (9, 'Morning pages\nThree things for the day'),
          (18, 'Groceries\nMilk, eggs and rice'),
        ]) {
          final day = today.subtract(Duration(days: back));
          clock = DateTime(day.year, day.month, day.day, hour);
          notes.create(body: body);
        }
      }
      clock = today;
      notes.create(body: 'Call with Arjun\nPricing page by Friday');
      if (!prefs.sidebarVisible) prefs.toggleSidebar();
      final ai = FakeKapyAi(pro: true)..set(model: KapyModel.cloud);
      ai.periods = (period) => KapyPeriodRead.gather(
        period,
        store: notes,
        tasks: TaskBoard.read(
          entries: const [],
          notes: notes.notes,
          docOf: (_) => null,
        ),
        tags: tags,
        folders: folders.tree,
        displayTime: (instant) => instant.toLocal(),
      );

      await tester.pumpWidget(
        KapyNotesApp(
          store: store,
          notes: notes,
          rates: offlineRates(store),
          prefs: prefs,
          shortcuts: ShortcutPrefs(store)..load(),
          tags: tags,
          folders: folders,
          chats: chats,
          kapyAi: ai,
        ),
      );
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(find.byType(RecapRailLine), findsWidgets);

      final list = find
          .ancestor(
            of: find.byType(RecapRailLine).first,
            matching: find.byType(Scrollable),
          )
          .first;
      Future<void> reach(Finder target, {double step = 200}) async {
        await tester.scrollUntilVisible(target, step, scrollable: list);
        await tester.pumpAndSettle();
      }

      double down(Finder target) =>
          tester.getTopLeft(target).dy +
          tester.state<ScrollableState>(list).position.pixels;

      // Thirty-five days back is in an earlier month, under its year's card
      // when that is last year.
      final earlier = today.subtract(const Duration(days: 35));
      if (earlier.year != today.year) {
        final year = _key('recap-card-year-${earlier.year}-1-1');
        await reach(year);
        await tester.tap(year);
        await tester.pumpAndSettle();
      }
      final month = _key('recap-card-month-${earlier.year}-${earlier.month}-1');
      await reach(month);
      await tester.tap(month);
      await tester.pumpAndSettle();
      expect(_keyed('recap-card-week-'), findsNothing);
      final key = 'day-${earlier.year}-${earlier.month}-${earlier.day}';
      final day = _key('recap-heading-$key');
      final monthAt = down(month);
      await reach(day);
      expect(down(day), greaterThan(monthAt));
      await reach(month, step: -200);
      await screenshot('recap-month-open-${appearance.name}');

      await reach(day);
      await tester.tap(_key('recap-icon-$key'));
      await tester.pumpAndSettle();
      expect(_key('recap-drawer'), findsOneWidget);
      String weekShown() => tester
          .widget<Text>(
            find.descendant(
              of: _key('recap-period-week'),
              matching: find.byType(Text),
            ),
          )
          .data!;
      await tester.tap(_key('recap-period-week'));
      await tester.pumpAndSettle();
      final itsWeek = weekShown();
      expect(find.text('$itsWeek recap'), findsOneWidget);
      await screenshot('recap-drawer-week-desktop-${appearance.name}');
      await tester.tap(_key('recap-step-previous'));
      await tester.pumpAndSettle();
      expect(weekShown(), isNot(itsWeek));
      await screenshot('recap-drawer-week-before-desktop-${appearance.name}');
    });
  }
}
