import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/ui/compact_icon_button.dart';
import 'package:kapy_notes/ui/notes_list.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show MemoryStore;
import 'recaps/timeline_app_fixtures.dart';
import 'test_fonts.dart';

/// The Pinned row is put away until the pin beside the notes filter opens it.
void main() {
  setUpAll(loadTestFonts);

  final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

  final toggle = find.byKey(const ValueKey('notes-pinned-toggle'));
  final heading = find.byKey(const ValueKey('sidebar-pinned-heading'));
  final row = find.byKey(const ValueKey('desktop-pinned-row'));
  final filter = find.byKey(const ValueKey('notes-view'));
  final on = find.byWidgetPredicate(
    (widget) =>
        widget is CompactIconButton &&
        widget.selected &&
        widget.tooltip == 'Hide pinned',
  );

  const pins = ['arjun', 'morning', 'quote', 'keys'];

  Future<TimelineApp> home(
    WidgetTester tester, {
    List<String> pinned = pins,
    TimelineApp? again,
  }) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final app = again ?? (TimelineApp()..sample());
    if (again == null) app.store.data['pinnedNoteIds.v1'] = pinned;
    await app.pump(tester, phone: false);
    return app;
  }

  test('Pinned is put away on a fresh install, and kept once opened', () {
    final store = MemoryStore();
    final prefs = LayoutPrefs(store)..load();
    expect(prefs.pinnedShown, isFalse);

    prefs.pinnedShown = true;
    expect((LayoutPrefs(store)..load()).pinnedShown, isTrue);

    prefs.pinnedShown = false;
    expect((LayoutPrefs(store)..load()).pinnedShown, isFalse);
  });

  testWidgets('Home starts with Pinned put away, whoever has pinned notes', (
    tester,
  ) async {
    await home(tester);
    expect(toggle, findsOneWidget);
    expect(heading, findsNothing);
    expect(row, findsNothing);
    expect(find.byType(NoteCardFace), findsNothing);
  }, variant: macOS);

  testWidgets('the pin sits right after the filter, the same size, and shows '
      'Pinned while it is on', (tester) async {
    await home(tester);
    final filterRect = tester.getRect(filter);
    final toggleRect = tester.getRect(toggle);
    expect(toggleRect.size, filterRect.size);
    expect(toggleRect.left - filterRect.right, lessThan(8));
    expect(toggleRect.left, greaterThan(filterRect.right - 1));
    expect(toggleRect.center.dy, filterRect.center.dy);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(heading, findsOneWidget);
    expect(row, findsOneWidget);
    expect(find.byType(NoteCardFace), findsWidgets);
    expect(on, findsOneWidget);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(heading, findsNothing);
    expect(row, findsNothing);
    expect(on, findsNothing);
  }, variant: macOS);

  testWidgets('its tooltip and its name say Show pinned, then Hide pinned', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await home(tester);
    expect(tester.widget<CompactIconButton>(toggle).tooltip, 'Show pinned');
    expect(find.bySemanticsLabel('Show pinned'), findsOneWidget);
    expect(find.bySemanticsLabel('Hide pinned'), findsNothing);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<CompactIconButton>(toggle).tooltip, 'Hide pinned');
    expect(find.bySemanticsLabel('Hide pinned'), findsOneWidget);
    expect(find.bySemanticsLabel('Show pinned'), findsNothing);
    semantics.dispose();
  }, variant: macOS);

  testWidgets('the count is on the pin while the row is put away, follows '
      'how many notes are pinned, and goes while the row shows', (
    tester,
  ) async {
    final app = await home(tester, pinned: ['arjun', 'morning']);
    final count = find.descendant(
      of: find.byType(PinnedToggle),
      matching: find.byType(CountBadge),
    );
    expect(tester.widget<CountBadge>(count).count, 2);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(count, findsNothing);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    app.notes.pinAll(['quote'], pinned: true);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(count, findsNothing);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<CountBadge>(count).count, 3);
  }, variant: macOS);

  testWidgets('with no pinned note there is no pin, and the first pin brings '
      'it, with the row open', (tester) async {
    final app = await home(tester, pinned: const []);
    expect(toggle, findsNothing);
    expect(heading, findsNothing);

    app.notes.pinAll(['arjun'], pinned: true);
    await tester.pumpAndSettle();
    expect(toggle, findsOneWidget);
    expect(heading, findsOneWidget);
    expect(find.byType(NoteCardFace), findsOneWidget);

    app.notes.pinAll(['arjun'], pinned: false);
    await tester.pumpAndSettle();
    expect(toggle, findsNothing);
    expect(heading, findsNothing);
  }, variant: macOS);

  testWidgets('pinning a note opens the row once, and closing it keeps it '
      'closed until the next pin', (tester) async {
    final app = await home(tester);
    expect(row, findsNothing);

    app.notes.pinAll(['standup'], pinned: true);
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(row, findsNothing);

    app.notes.pinAll(['standup'], pinned: false);
    await tester.pumpAndSettle();
    app.notes.create();
    await tester.pumpAndSettle();
    expect(row, findsNothing);

    app.notes.pinAll(['gym'], pinned: true);
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);
  }, variant: macOS);

  testWidgets('open stays open after a restart, and closed stays closed', (
    tester,
  ) async {
    final app = await home(tester);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await home(tester, again: app);
    expect(row, findsOneWidget);
    expect(on, findsOneWidget);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await home(tester, again: app);
    expect(row, findsNothing);
    expect(toggle, findsOneWidget);
  }, variant: macOS);

  testWidgets('the pin takes focus, and Enter and Space work it', (
    tester,
  ) async {
    await home(tester);
    final focus = Focus.of(
      tester.element(
        find.descendant(of: toggle, matching: find.byType(KapyIcon)),
      ),
    );
    focus.requestFocus();
    await tester.pump();
    expect(focus.hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(row, findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(row, findsNothing);
  }, variant: macOS);

  testWidgets('View all, with the row open, still opens every pinned note', (
    tester,
  ) async {
    await home(tester);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sidebar-view-all-pinned')));
    await tester.pumpAndSettle();
    expect(find.byType(NoteListRowFace), findsNWidgets(4));
    expect(toggle, findsNothing);
  }, variant: macOS);

  /// Pinned's heading, with View all on it, in full sight above the cards.
  void expectHeadingInView(WidgetTester tester) {
    expect(heading, findsOneWidget);
    expect(
      find.byKey(const ValueKey('sidebar-view-all-pinned')),
      findsOneWidget,
    );
    final list = tester.getRect(
      find.ancestor(of: heading, matching: find.byType(Scrollable)).first,
    );
    final top = tester.getRect(heading);
    expect(top.top, greaterThanOrEqualTo(list.top));
    expect(top.bottom, lessThanOrEqualTo(tester.getRect(row).top));
  }

  testWidgets('a day picked before its first note was pinned never scrolls '
      'Pinned away, and View all still lists every pinned note', (
    tester,
  ) async {
    final app = await home(tester, pinned: ['quote', 'keys']);
    final list = find.byType(Scrollable).hitTestable();
    await tester.tap(find.byKey(const ValueKey('day-date-day-2026-11-18')));
    await tester.pumpAndSettle();
    await tester.drag(list.first, const Offset(0, 600));
    await tester.pumpAndSettle();

    app.notes.pinAll(['standup'], pinned: true);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('standup')), findsOneWidget);
    expectHeadingInView(tester);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expectHeadingInView(tester);

    await tester.tap(find.byKey(const ValueKey('sidebar-view-all-pinned')));
    await tester.pumpAndSettle();
    expect(find.byType(NoteListRowFace), findsNWidgets(3));
  }, variant: macOS);

  testWidgets('turning Pinned on with the list scrolled opens it at its top, '
      'under Pinned', (tester) async {
    await home(tester);
    await tester.tap(find.byKey(const ValueKey('day-date-day-2026-11-18')));
    await tester.pumpAndSettle();
    expect(heading, findsNothing);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expectHeadingInView(tester);
  }, variant: macOS);

  testWidgets('pinning or unpinning a note keeps the list where it was', (
    tester,
  ) async {
    final app = TimelineApp()..sample();
    app.store.data['pinnedNoteIds.v1'] = ['quote'];
    app.store.data['pinnedShown.v1'] = true;
    await home(tester, again: app);
    final list = find
        .ancestor(of: heading, matching: find.byType(Scrollable))
        .first;
    final scrollable = tester.state<ScrollableState>(list);
    await tester.drag(list, const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(scrollable.position.pixels, greaterThan(0));

    app.notes.pinAll(['quote'], pinned: false);
    await tester.pumpAndSettle();
    expect(scrollable.mounted, isTrue);
    expect(scrollable.position.pixels, greaterThan(0));
    app.notes.pinAll(['quote'], pinned: true);
    await tester.pumpAndSettle();
    expect(scrollable.mounted, isTrue);
    expect(scrollable.position.pixels, greaterThan(0));
  }, variant: macOS);

  testWidgets('Kapy AI opening a day whose earliest note is pinned brings '
      'the day to the top, with Pinned and its heading left above', (
    tester,
  ) async {
    final app = TimelineApp()..sample();
    app.store.data['pinnedNoteIds.v1'] = ['quote', 'keys', 'launch'];
    app.store.data['pinnedShown.v1'] = true;
    await home(tester, again: app);
    expectHeadingInView(tester);

    app.ai.host!.openDay(DateTime(2026, 11, 18));
    await tester.pumpAndSettle();
    final day = find.byKey(const ValueKey('day-date-day-2026-11-18'));
    final list = tester.getRect(
      find.ancestor(of: day, matching: find.byType(Scrollable)).first,
    );
    expect(tester.getRect(day).top - list.top, moreOrLessEquals(3, epsilon: 1));
    expect(tester.widget<Sidebar>(find.byType(Sidebar)).revealId, 'gym');
  }, variant: macOS);

  testWidgets('a search of the list shows the pinned notes it matches while '
      'Pinned is put away', (tester) async {
    final notes = NotesStore(MemoryStore());
    await notes.load();
    final lisbon = notes.create(body: 'Lisbon trip budget\nFlights for two');
    notes.togglePinned(lisbon.id);
    Future<void> pump(String query) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Sidebar(
              notes: notes.search(query),
              pinnedNoteIds: notes.pinnedNoteIds,
              selectedId: null,
              query: query,
              displayTime: (time) => time,
              onSearch: () {},
              onSelect: (_) {},
              windowBar: const SizedBox(),
              onPinnedOnlyChanged: (_) {},
              pinnedShown: false,
              onPinnedShownChanged: (_) {},
              pinnedListed: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pump('');
    expect(find.text('Lisbon trip budget'), findsNothing);
    await pump('Lisbon');
    expect(find.text('Lisbon trip budget'), findsWidgets);
  }, variant: macOS);

  for (final (name, size, padding) in const [
    ('upright', Size(393, 852), FakeViewPadding(top: 59, bottom: 34)),
    ('on its side', Size(956, 440), FakeViewPadding(left: 62, right: 62)),
  ]) {
    testWidgets('an iPhone $name has no pin, and shows Pinned as it always '
        'did', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('kapynotes/window_material'),
            (call) async => false,
          );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      tester.view.padding = padding;
      tester.view.viewPadding = padding;
      addTearDown(tester.view.reset);
      final app = TimelineApp()..sample();
      app.store.data['pinnedNoteIds.v1'] = pins;
      await tester.pumpWidget(await app.app(phone: true));
      await tester.pumpAndSettle();
      await TimelineApp.home(tester);
      expect(toggle, findsNothing);
      expect(
        find.byKey(const ValueKey('sidebar-pinned-heading')),
        findsOneWidget,
      );
    });
  }

  testWidgets('a change that pins nothing leaves Pinned put away', (
    tester,
  ) async {
    final app = await home(tester);
    app.notes.create(body: 'Not a pin');
    await tester.pumpAndSettle();
    expect(row, findsNothing);
    expect(app.store.data['pinnedShown.v1'], isNot(true));
  }, variant: macOS);

  testWidgets('the arrows walk past pinned notes put away', (tester) async {
    await home(tester);
    final rows = find.byType(NoteRow);
    await tester.tap(rows.first);
    await tester.pumpAndSettle();
    String? selected() =>
        tester.widget<Sidebar>(find.byType(Sidebar)).selectedId;
    final seen = {selected()};
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      seen.add(selected());
    }
    expect(seen.where(pins.contains), isEmpty);
  }, variant: macOS);

  testWidgets('a phone keeps its Pinned cards and has no pin', (tester) async {
    final app = TimelineApp()..sample();
    app.store.data['pinnedNoteIds.v1'] = pins;
    await app.pump(tester, phone: true);
    expect(toggle, findsNothing);
    expect(find.byKey(const ValueKey('phone-pinned-cards')), findsOneWidget);
  });

  testWidgets('Quick find still finds a pinned note while Pinned is put '
      'away', (tester) async {
    await home(tester);
    expect(row, findsNothing);
    await tester.tap(find.byKey(const ValueKey('sidebar-search-box')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('command-menu-field')),
      'Arjun',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('command-menu-row-Call with Arjun')),
      findsOneWidget,
    );
  }, variant: macOS);

  testWidgets('ticking a View filter that leaves no pinned note in view keeps '
      'the View menu open, and the pin where it was', (tester) async {
    await home(tester);
    final menu = find.byKey(const ValueKey('notes-filter-menu'));
    await tester.tap(filter);
    await tester.pumpAndSettle();
    expect(menu, findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('media-filter-video')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('notes-filter-chip')), findsOneWidget);
    expect(menu, findsOneWidget);
    expect(toggle, findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('media-filter-all')));
    await tester.pumpAndSettle();
    expect(menu, findsOneWidget);
    expect(toggle, findsOneWidget);
  }, variant: macOS);

  testWidgets('the count is the pinned notes the row would show under the '
      'filters, and goes at none', (tester) async {
    final notes = NotesStore(MemoryStore());
    await notes.load();
    final first = notes.create(body: 'Lisbon trip budget\nFlights for two');
    final second = notes.create(body: 'Reading list\nPiranesi');
    notes
      ..togglePinned(first.id)
      ..togglePinned(second.id);
    final count = find.descendant(
      of: find.byType(PinnedToggle),
      matching: find.byType(CountBadge),
    );
    Future<void> pump(List<Note> shown, {bool listed = true}) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Sidebar(
              notes: shown,
              pinnedNoteIds: notes.pinnedNoteIds,
              selectedId: null,
              query: '',
              displayTime: (time) => time,
              onSearch: () {},
              onSelect: (_) {},
              windowBar: const SizedBox(),
              onPinnedOnlyChanged: (_) {},
              pinnedShown: false,
              onPinnedShownChanged: (_) {},
              pinnedListed: listed,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pump([first, second]);
    expect(tester.widget<CountBadge>(count).count, 2);
    await pump([first]);
    expect(tester.widget<CountBadge>(count).count, 1);
    await pump(const []);
    expect(toggle, findsOneWidget);
    expect(count, findsNothing);
    await pump(const [], listed: false);
    expect(toggle, findsNothing);
  }, variant: macOS);

  testWidgets('a pin that comes or goes while the View menu is open leaves '
      'the menu open', (tester) async {
    final app = await home(tester, pinned: const []);
    final menu = find.byKey(const ValueKey('notes-filter-menu'));
    expect(toggle, findsNothing);
    await tester.tap(filter);
    await tester.pumpAndSettle();
    expect(menu, findsOneWidget);

    app.notes.pinAll(['arjun'], pinned: true);
    await tester.pumpAndSettle();
    expect(toggle, findsOneWidget);
    expect(menu, findsOneWidget);

    app.notes.pinAll(['arjun'], pinned: false);
    await tester.pumpAndSettle();
    expect(toggle, findsNothing);
    expect(menu, findsOneWidget);
  }, variant: macOS);

  testWidgets('Archive and Recently deleted have no pin', (tester) async {
    await home(tester);
    expect(toggle, findsOneWidget);
    for (final show in ['archive', 'trash']) {
      await tester.tap(filter);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('notes-filter-$show')));
      await tester.pumpAndSettle();
      expect(toggle, findsNothing, reason: show);
      await tester.tap(filter);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('notes-filter-all')));
      await tester.pumpAndSettle();
      expect(toggle, findsOneWidget, reason: show);
    }
  }, variant: macOS);

  testWidgets('with the row open and a filter that leaves no pinned note, the '
      'list says so in its place', (tester) async {
    final notes = NotesStore(MemoryStore());
    await notes.load();
    final pinned = notes.create(body: 'Lisbon trip budget\nFlights for two');
    final other = notes.create(body: 'Reading list\nPiranesi');
    notes.togglePinned(pinned.id);
    final none = find.byKey(const ValueKey('sidebar-pinned-empty'));
    Future<void> pump(List<Note> shown, {required bool open}) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Sidebar(
              notes: shown,
              pinnedNoteIds: notes.pinnedNoteIds,
              selectedId: null,
              query: '',
              displayTime: (time) => time,
              onSearch: () {},
              onSelect: (_) {},
              windowBar: const SizedBox(),
              onPinnedOnlyChanged: (_) {},
              pinnedShown: open,
              onPinnedShownChanged: (_) {},
              pinnedListed: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await pump([other], open: true);
    expect(
      find.descendant(of: none, matching: find.text('No pinned notes here')),
      findsOneWidget,
    );
    await pump([other], open: false);
    expect(none, findsNothing);
    await pump([pinned, other], open: true);
    expect(none, findsNothing);
  }, variant: macOS);
}
