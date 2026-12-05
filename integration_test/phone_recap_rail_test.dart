// The timeline's rail on Home on a real phone or simulator: the whole app
// over notes kept in memory, with a Kapy AI that answers from the test and
// never from a model or the network.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/phone_recap_rail_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
//
// Home lists this week and this month by day and folds earlier months into
// cards on the rail. An earlier day's recap icon opens its recap drawer as a
// sheet, where the week switch and ‹ › reach any week, and its Ask Kapy AI
// closes the drawer and opens Kapy AI about that week. Home and the drawer
// are shots, dark and light.
import 'package:flutter_test/flutter_test.dart';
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

import '../test/fake_kapy_ai.dart';
import '../test/support/store_updates.dart';
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'recap-rail-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// The widgets whose string key starts with [prefix].
Finder _keyed(String prefix) => find.byWidgetPredicate(
  (widget) => switch (widget.key) {
    ValueKey<String>(:final value) => value.startsWith(prefix),
    _ => false,
  },
);

void main() {
  final binding = offlineBinding();

  for (final appearance in [AppearanceMode.dark, AppearanceMode.light]) {
    testWidgets("an earlier day's recap drawer reaches its week and the one "
        'before, ${appearance.name}', (tester) async {
      kapyAiAvailable = true;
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
      for (var back = 20; back > 0; back--) {
        for (final (hour, body) in [
          (9, 'Morning pages\nThree things for the day'),
          (13, 'Lunch with Nadia\nTalked about the launch'),
          (18, 'Groceries\nMilk, eggs and rice'),
        ]) {
          final day = today.subtract(Duration(days: back));
          clock = DateTime(day.year, day.month, day.day, hour);
          notes.create(body: body);
        }
      }
      clock = today;
      notes.create(body: 'Call with Arjun\nPricing page by Friday');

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
          storeUpdates: quietStoreUpdates(store),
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
      final back = find.byKey(const ValueKey('note-back'));
      if (back.evaluate().isNotEmpty) {
        await tester.tap(back);
        await tester.pumpAndSettle();
      }

      expect(find.byType(RecapRailLine), findsWidgets);
      expect(
        find.byKey(
          ValueKey(
            'recap-heading-day-${today.year}-${today.month}-${today.day}',
          ),
        ),
        findsOneWidget,
      );
      await screenshot('recap-rail-${appearance.name}');

      final list = find
          .ancestor(
            of: find.byType(RecapRailLine).first,
            matching: find.byType(Scrollable),
          )
          .first;

      /// Scrolls Home down until a row keyed [prefix] is built, and brings
      /// the first into view.
      Future<Finder> reach(String prefix) async {
        final rows = _keyed(prefix);
        for (var i = 0; i < 40 && rows.evaluate().isEmpty; i++) {
          await tester.drag(list, const Offset(0, -240));
          await tester.pumpAndSettle();
        }
        expect(rows, findsWidgets, reason: 'no row keyed $prefix');
        await tester.ensureVisible(rows.first);
        await tester.pumpAndSettle();
        return rows.first;
      }

      // Eight days back is before this week: a day under this month's
      // heading, or in the month before's card, which opens straight to its
      // days. Weeks have no row.
      final earlier = today.subtract(const Duration(days: 8));
      final key = 'day-${earlier.year}-${earlier.month}-${earlier.day}';
      if (earlier.month != today.month) {
        await tester.tap(
          await reach('recap-card-month-${earlier.year}-${earlier.month}-1'),
        );
        await tester.pumpAndSettle();
      }
      await reach('recap-heading-$key');
      expect(_keyed('recap-card-week-'), findsNothing);
      final icon = find.byKey(ValueKey('recap-icon-$key'));
      expect(icon, findsOneWidget);
      expect(tester.getSize(icon), const Size(44, 44));

      // The sheet's route cancels the press it opens under, and the live
      // binding hands that cancel to its finder printer unless device pointer
      // events reach the app.
      binding.shouldPropagateDevicePointerEvents = true;
      addTearDown(() => binding.shouldPropagateDevicePointerEvents = false);
      await tester.tap(icon);
      await tester.pumpAndSettle();
      binding.shouldPropagateDevicePointerEvents = false;
      final drawer = find.byKey(const ValueKey('recap-drawer'));
      expect(drawer, findsOneWidget);
      expect(
        find.ancestor(of: drawer, matching: find.byType(BottomSheet)),
        findsOneWidget,
      );

      // Its week, then the week before by ‹ and back by ›.
      String weekShown() => tester
          .widget<Text>(
            find.descendant(
              of: find.byKey(const ValueKey('recap-period-week')),
              matching: find.byType(Text),
            ),
          )
          .data!;
      await tester.tap(find.byKey(const ValueKey('recap-period-week')));
      await tester.pumpAndSettle();
      final itsWeek = weekShown();
      expect(find.text('$itsWeek recap'), findsOneWidget);
      expect(find.byKey(const ValueKey('recap-create')), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const ValueKey('recap-step-previous'))),
        const Size(44, 44),
      );
      await tester.tap(find.byKey(const ValueKey('recap-step-previous')));
      await tester.pumpAndSettle();
      expect(weekShown(), isNot(itsWeek));
      await tester.tap(find.byKey(const ValueKey('recap-step-next')));
      await tester.pumpAndSettle();
      expect(weekShown(), itsWeek);
      await screenshot('recap-drawer-week-${appearance.name}');

      await tester.tap(find.byKey(const ValueKey('recap-ask')));
      await tester.pumpAndSettle();
      expect(drawer, findsNothing);
      expect(ai.calls, contains('newChat'));
      expect(find.byKey(const ValueKey('kapy-ai-sheet')), findsOneWidget);
    });
  }
}
