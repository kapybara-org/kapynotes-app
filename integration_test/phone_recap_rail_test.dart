// The timeline's rail on Home on a real phone or simulator: the whole app
// over notes kept in memory, with a Kapy AI that answers from the test and
// never from a model or the network.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/phone_recap_rail_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
//
// Home lists this week and this month by day and folds earlier months into
// cards on the rail. An earlier month opens straight to its days, which have
// no recap icon, and the month's own icon opens its recap drawer as a sheet,
// where ‹ › reach the month before and back, and its Ask Kapy AI closes the
// drawer and opens Kapy AI about that month. Home and the drawer are shots,
// dark and light.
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
import 'package:kapy_notes/ui/sidebar_timestamp.dart';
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
    testWidgets("an earlier month's recap drawer reaches the month before, "
        'and its days have no recap icon, ${appearance.name}', (tester) async {
      kapyAiAvailable = true;
      await logLine('recap-rail ${appearance.name}: starting');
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
      for (var back = 70; back > 0; back--) {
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
      await logLine('recap-rail ${appearance.name}: notes ready');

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
      await logLine('recap-rail ${appearance.name}: home');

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

      // Thirty-five days back is in an earlier month, under its year's card
      // when that is last year. The month's card opens straight to its days,
      // with no week rows and no recap icon on a day.
      final earlier = today.subtract(const Duration(days: 35));
      if (earlier.year != today.year) {
        await tester.tap(await reach('recap-card-year-${earlier.year}-1-1'));
        await tester.pumpAndSettle();
      }
      final month = 'month-${earlier.year}-${earlier.month}-1';
      await tester.tap(await reach('recap-card-$month'));
      await tester.pumpAndSettle();
      expect(
        _keyed('recap-heading-day-${earlier.year}-${earlier.month}-'),
        findsWidgets,
      );
      expect(_keyed('recap-card-week-'), findsNothing);
      expect(_keyed('recap-icon-day-'), findsNothing);
      expect(_keyed('recap-icon-week-'), findsNothing);
      final icon = await reach('recap-icon-$month');
      expect(tester.getSize(icon), const Size(44, 44));
      await logLine('recap-rail ${appearance.name}: month open');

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
      expect(find.byKey(const ValueKey('recap-period-week')), findsNothing);
      expect(find.byKey(const ValueKey('recap-period-day')), findsNothing);

      // Its month, then the month before by ‹ and back by ›.
      String named(DateTime month) =>
          '${SidebarTimestamp.monthName(month)} recap';
      final before = DateTime(earlier.year, earlier.month - 1);
      await tester.tap(find.byKey(const ValueKey('recap-period-month')));
      await tester.pumpAndSettle();
      expect(find.textContaining(named(earlier)), findsWidgets);
      expect(find.byKey(const ValueKey('recap-create')), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const ValueKey('recap-step-previous'))),
        const Size(44, 44),
      );
      await tester.tap(find.byKey(const ValueKey('recap-step-previous')));
      await tester.pumpAndSettle();
      expect(find.textContaining(named(before)), findsWidgets);
      await tester.tap(find.byKey(const ValueKey('recap-step-next')));
      await tester.pumpAndSettle();
      expect(find.textContaining(named(earlier)), findsWidgets);
      await screenshot('recap-drawer-month-${appearance.name}');
      await logLine('recap-rail ${appearance.name}: drawer');

      // A phone asks about the month from the ask bar's box, the month
      // chosen (KAP-1000 B9); the answer rises once a question is sent.
      await tester.tap(find.byKey(const ValueKey('recap-ask')));
      await tester.pumpAndSettle();
      expect(drawer, findsNothing);
      expect(find.byKey(const ValueKey('kapy-ask-period')), findsOneWidget);
      expect(
        ai.calls.where((call) => call.startsWith('ask')),
        isEmpty,
        reason: 'nothing is asked until it is sent',
      );
      await tester.enterText(
        find.byKey(const ValueKey('kapy-ask-field')),
        'What did I finish?',
      );
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      expect(ai.calls, contains('newChat'));
      expect(find.byKey(const ValueKey('kapy-ai-sheet')), findsOneWidget);
      await logLine('recap-rail ${appearance.name}: asked');
    });
  }
}
