// The desktop list's timeline (KAP-598, E3): an earlier month opens
// straight to its days, each beside its date, with no week rows, and the
// month's recap popover reaches its month, and the month before by ‹. Shots
// of each, dark and light, for the design check.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/recap_rail_test.dart -d macos \
//     --dart-define=KAPYNOTES_SYNC=false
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
import 'package:kapy_notes/ui/notes_list.dart' show NotesGroupHeading;
import 'package:kapy_notes/ui/sidebar_timestamp.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../test/fake_kapy_ai.dart';
import 'offline_binding.dart';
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

/// How far down a row held at the list's top reaches, or null when none is.
double? _pinFoot(WidgetTester tester) {
  final held = _keyed('recap-held-card-');
  if (held.evaluate().isEmpty) return null;
  return tester.getRect(held.first).bottom;
}

/// Scrolls [target] down from under a row the list keeps pinned at its top.
/// Reaching a month stops with its card at that top, so a tap can land on
/// the pin instead of the icon. A person scrolls a little further, whether
/// or not a year is open, and this does too.
Future<void> _clearOfPin(
  WidgetTester tester,
  Finder list,
  Finder target,
) async {
  for (var i = 0; i < 6; i++) {
    final foot = _pinFoot(tester);
    if (foot == null || tester.getCenter(target).dy > foot + 4) return;
    await tester.drag(list, const Offset(0, 40));
    await tester.pumpAndSettle();
  }
  final foot = _pinFoot(tester);
  expect(
    foot == null || tester.getCenter(target).dy > foot + 4,
    isTrue,
    reason: 'the month recap stays under the pinned row',
  );
}

void main() {
  offlineBinding();

  for (final appearance in [AppearanceMode.dark, AppearanceMode.light]) {
    testWidgets("an earlier month lists its days, and the month's recap "
        'reaches it and the month before, ${appearance.name}', (tester) async {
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
      for (var back = 70; back > 0; back--) {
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
      expect(find.byType(NotesGroupHeading), findsWidgets);

      final list = find
          .ancestor(
            of: find.byType(NotesGroupHeading).first,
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
      final day = _key(
        'day-heading-${earlier.year}-${earlier.month}-${earlier.day}',
      );
      final monthAt = down(month);
      await reach(day);
      expect(down(day), greaterThan(monthAt));
      await reach(month, step: -200);
      await screenshot('recap-month-open-${appearance.name}');

      final icon = _key('recap-icon-month-${earlier.year}-${earlier.month}-1');
      await _clearOfPin(tester, list, icon);
      await tester.tap(icon);
      await tester.pumpAndSettle();
      expect(_key('recap-drawer'), findsOneWidget);
      expect(_key('recap-period-week'), findsNothing);
      expect(_key('recap-period-day'), findsNothing);
      String named(DateTime month) =>
          '${SidebarTimestamp.monthName(month)} recap';
      expect(find.textContaining(named(earlier)), findsWidgets);
      await screenshot('recap-drawer-month-desktop-${appearance.name}');
      await tester.tap(_key('recap-step-previous'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining(named(DateTime(earlier.year, earlier.month - 1))),
        findsWidgets,
      );
      await screenshot('recap-drawer-month-before-desktop-${appearance.name}');
    });
  }
}
