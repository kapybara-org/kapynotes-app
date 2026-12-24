import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/ui/compact_icon_button.dart';
import 'package:kapy_notes/ui/notes_list.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show MemoryStore;
import 'recaps/timeline_app_fixtures.dart';
import 'test_fonts.dart';

/// On a desktop the pin beside the notes filter swaps the list for the
/// pinned notes alone, under Pinned and All notes, and back; All notes has
/// every note in its day, a pinned one with its pin.
void main() {
  setUpAll(loadTestFonts);

  final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

  final toggle = find.byKey(const ValueKey('notes-pinned-toggle'));
  final bar = find.byKey(const ValueKey('notes-pinned-bar'));
  final allNotes = find.byKey(const ValueKey('notes-all-notes'));
  final filter = find.byKey(const ValueKey('notes-view'));
  final mark = find.byKey(const ValueKey('note-row-pin'));
  final today = find.byKey(const ValueKey('day-date-day-2026-11-19'));
  final yesterday = find.byKey(const ValueKey('day-date-day-2026-11-18'));
  final lit = find.byWidgetPredicate(
    (widget) =>
        widget is CompactIconButton &&
        widget.selected &&
        widget.tooltip == 'Show all notes',
  );

  /// Pinned across four days: today, yesterday, Mon 16 and 8 Nov.
  const pins = ['arjun', 'standup', 'keys', 'week-8'];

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

  List<String> rows(WidgetTester tester) => [
    for (final row in tester.widgetList<NoteRow>(find.byType(NoteRow)))
      row.note.id,
  ];

  Future<void> pinOn(WidgetTester tester) async {
    await tester.tap(toggle);
    await tester.pumpAndSettle();
  }

  /// Pinned's count on its bar.
  int barCount(WidgetTester tester) => tester
      .widget<CountBadge>(find.byKey(const ValueKey('notes-pinned-count')))
      .count;

  void expectAllNotes(WidgetTester tester) {
    expect(bar, findsNothing);
    expect(today, findsOneWidget);
    expect(lit, findsNothing);
  }

  testWidgets('All notes holds every note: a pinned one sits in its day with '
      'its pin, and nothing sits over the days', (tester) async {
    await home(tester);
    expect(bar, findsNothing);
    expect(find.byKey(const ValueKey('sidebar-pinned-heading')), findsNothing);
    expect(find.byType(NoteCardFace), findsNothing);
    // Today's three, the pinned one leading them as the list orders it.
    expect(rows(tester).take(3), ['arjun', 'morning', 'quote']);
    final arjun = find.byKey(const ValueKey('arjun'));
    expect(find.descendant(of: arjun, matching: mark), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('morning')),
        matching: mark,
      ),
      findsNothing,
    );
    expect(
      tester.getRect(arjun).bottom,
      lessThan(tester.getRect(yesterday).top),
      reason: 'it sits in its own day',
    );
    expect(
      tester.getRect(arjun).top,
      greaterThan(tester.getRect(today).top - 1),
    );
  }, variant: macOS);

  testWidgets('the pin sits right after the filter, the same size, with how '
      'many notes are pinned', (tester) async {
    await home(tester);
    final filterRect = tester.getRect(filter);
    final toggleRect = tester.getRect(toggle);
    expect(toggleRect.size, filterRect.size);
    expect(toggleRect.left - filterRect.right, lessThan(8));
    expect(toggleRect.left, greaterThan(filterRect.right - 1));
    expect(toggleRect.center.dy, filterRect.center.dy);
    final count = find.descendant(
      of: find.byType(PinnedToggle),
      matching: find.byType(CountBadge),
    );
    expect(tester.widget<CountBadge>(count).count, 4);
  }, variant: macOS);

  testWidgets('the pin swaps the whole list for every pinned note at once, '
      'under Pinned with its count, and stays lit', (tester) async {
    await home(tester);
    await pinOn(tester);
    expect(bar, findsOneWidget);
    expect(lit, findsOneWidget);
    expect(rows(tester), unorderedEquals(pins));
    expect(barCount(tester), 4);
    expect(
      find.descendant(of: bar, matching: find.text('Pinned')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: allNotes, matching: find.text('All notes')),
      findsOneWidget,
    );
    expect(today, findsNothing, reason: 'no days while Pinned shows');
    expect(mark, findsNothing, reason: 'every row there is pinned');
    expect(
      find.descendant(
        of: find.byType(PinnedToggle),
        matching: find.byType(CountBadge),
      ),
      findsNothing,
      reason: 'the bar says how many',
    );
    // All notes at the far end of the bar, level with Pinned.
    final title = tester.getRect(
      find.byKey(const ValueKey('notes-pinned-title')),
    );
    final button = tester.getRect(allNotes);
    expect(button.left, greaterThan(title.right));
    expect((button.center.dy - title.center.dy).abs(), lessThan(1));
  }, variant: macOS);

  testWidgets('All notes on the bar brings every note back', (tester) async {
    await home(tester);
    await pinOn(tester);
    await tester.tap(allNotes);
    await tester.pumpAndSettle();
    expectAllNotes(tester);
    expect(rows(tester).length, greaterThan(pins.length));
  }, variant: macOS);

  testWidgets('the pin again brings every note back', (tester) async {
    await home(tester);
    await pinOn(tester);
    await pinOn(tester);
    expectAllNotes(tester);
  }, variant: macOS);

  testWidgets('Esc brings every note back, from a row, the pin or All notes', (
    tester,
  ) async {
    await home(tester);
    Future<void> escapeFrom(Finder focused) async {
      await pinOn(tester);
      expect(bar, findsOneWidget);
      Focus.of(tester.element(focused)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expectAllNotes(tester);
    }

    await escapeFrom(
      find.descendant(of: toggle, matching: find.byType(KapyIcon)),
    );
    await escapeFrom(
      find.descendant(of: allNotes, matching: find.byType(Text)),
    );
    await pinOn(tester);
    await tester.tap(find.byKey(const ValueKey('keys')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expectAllNotes(tester);
  }, variant: macOS);

  testWidgets('the pin and All notes take Tab, and Enter and Space work them', (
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
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(bar, findsOneWidget);
    expect(focus.hasPrimaryFocus, isTrue, reason: 'the pin keeps the focus');

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    final button = Focus.of(
      tester.element(
        find.descendant(of: allNotes, matching: find.byType(Text)),
      ),
    );
    expect(button.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expectAllNotes(tester);

    focus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(bar, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expectAllNotes(tester);
  }, variant: macOS);

  testWidgets('a screen reader hears the pin, Pinned with its count, All notes '
      'as a button and a pinned row as pinned', (tester) async {
    final semantics = tester.ensureSemantics();
    await home(tester);
    expect(
      find.bySemanticsLabel('Show only pinned notes, 4 pinned'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel(RegExp(r'\bPinned\b')), findsWidgets);
    await pinOn(tester);
    expect(find.bySemanticsLabel('Show all notes'), findsOneWidget);
    expect(find.bySemanticsLabel('Pinned, 4 notes'), findsOneWidget);
    expect(
      tester.getSemantics(find.byKey(const ValueKey('notes-all-notes'))),
      matchesSemantics(label: 'All notes', isButton: true, hasTapAction: true),
    );
    semantics.dispose();
  }, variant: macOS);

  testWidgets('pinning a note opens nothing over the list: its pin and the '
      "pin's count show it", (tester) async {
    final app = await home(tester);
    final count = find.descendant(
      of: find.byType(PinnedToggle),
      matching: find.byType(CountBadge),
    );
    final morning = find.byKey(const ValueKey('morning'));
    expect(find.descendant(of: morning, matching: mark), findsNothing);

    app.notes.pinAll(['morning'], pinned: true);
    await tester.pumpAndSettle();
    expectAllNotes(tester);
    expect(find.descendant(of: morning, matching: mark), findsOneWidget);
    expect(
      tester.getRect(morning).bottom,
      lessThan(tester.getRect(yesterday).top),
      reason: 'it stays in its day',
    );
    expect(tester.widget<CountBadge>(count).count, 5);
  }, variant: macOS);

  testWidgets('with no pinned note there is no pin, and the first pin brings '
      'it, with All notes still showing', (tester) async {
    final app = await home(tester, pinned: const []);
    expect(toggle, findsNothing);

    app.notes.pinAll(['arjun'], pinned: true);
    await tester.pumpAndSettle();
    expect(toggle, findsOneWidget);
    expectAllNotes(tester);
  }, variant: macOS);

  testWidgets('unpinning the last pinned note in Pinned goes back to All '
      'notes, and the next pin opens nothing', (tester) async {
    final app = await home(tester, pinned: ['arjun']);
    await pinOn(tester);
    expect(rows(tester), ['arjun']);

    app.notes.pinAll(['arjun'], pinned: false);
    await tester.pumpAndSettle();
    expect(toggle, findsNothing);
    expectAllNotes(tester);

    app.notes.pinAll(['quote'], pinned: true);
    await tester.pumpAndSettle();
    expectAllNotes(tester);
    expect(toggle, findsOneWidget);
  }, variant: macOS);

  testWidgets(
    'unpinning one of several in Pinned takes it off the list there',
    (tester) async {
      final app = await home(tester);
      await pinOn(tester);
      app.notes.pinAll(['keys'], pinned: false);
      await tester.pumpAndSettle();
      expect(rows(tester), unorderedEquals(['arjun', 'standup', 'week-8']));
      expect(barCount(tester), 3);
    },
    variant: macOS,
  );

  testWidgets('each launch starts on All notes, whatever was showing, and the '
      'old saved Pinned row is ignored', (tester) async {
    final app = await home(tester);
    await pinOn(tester);
    expect(bar, findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    app.store.data['pinnedShown.v1'] = true;
    await home(tester, again: app);
    expectAllNotes(tester);
    expect(toggle, findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar-pinned-heading')), findsNothing);
  }, variant: macOS);

  testWidgets('New note while Pinned shows goes back to All notes, with the '
      'new note in today', (tester) async {
    await home(tester);
    await pinOn(tester);
    final before = rows(tester).length;
    await tester.tap(find.byKey(const ValueKey('sidebar-new-note')));
    await tester.pumpAndSettle();
    expectAllNotes(tester);
    expect(rows(tester).length, greaterThan(before));
  }, variant: macOS);

  testWidgets('the tab row\'s + while Pinned shows goes back to All notes, '
      'with the new note in today', (tester) async {
    await home(tester);
    await pinOn(tester);
    final before = rows(tester).length;
    await tester.tap(find.byKey(const ValueKey('note-tabs-new')));
    await tester.pumpAndSettle();
    expectAllNotes(tester);
    expect(rows(tester).length, greaterThan(before));
  }, variant: macOS);

  testWidgets('a day picked while Pinned shows goes back to All notes, with '
      'that day brought to the top', (tester) async {
    final app = await home(tester);
    await pinOn(tester);
    app.ai.host!.openDay(DateTime(2026, 11, 18));
    await tester.pumpAndSettle();
    expect(bar, findsNothing);
    final day = find.byKey(const ValueKey('day-date-day-2026-11-18'));
    final list = tester.getRect(
      find.ancestor(of: day, matching: find.byType(Scrollable)).first,
    );
    expect(tester.getRect(day).top - list.top, moreOrLessEquals(3, epsilon: 1));
  }, variant: macOS);

  testWidgets('a day picked in All notes opens its pinned note among the '
      "day's own", (tester) async {
    final app = await home(tester);
    app.ai.host!.openDay(DateTime(2026, 11, 18));
    await tester.pumpAndSettle();
    expect(tester.widget<Sidebar>(find.byType(Sidebar)).revealId, isNotNull);
    expect(
      find.byKey(const ValueKey('standup')),
      findsOneWidget,
      reason: 'the pinned Standup notes is one of that day\'s',
    );
  }, variant: macOS);

  testWidgets('a View filter narrows Pinned, and one that leaves no pinned '
      'note says so under the bar, whose All notes still goes back', (
    tester,
  ) async {
    await home(tester);
    await pinOn(tester);
    final menu = find.byKey(const ValueKey('notes-filter-menu'));
    await tester.tap(filter);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('media-filter-video')));
    await tester.pumpAndSettle();
    expect(menu, findsOneWidget);
    expect(toggle, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(menu, findsNothing);

    expect(bar, findsOneWidget);
    expect(rows(tester), isEmpty);
    expect(find.text('No matching pinned notes'), findsOneWidget);
    expect(find.byKey(const ValueKey('notes-filter-chip')), findsOneWidget);
    expect(barCount(tester), 0);

    await tester.tap(allNotes);
    await tester.pumpAndSettle();
    expect(bar, findsNothing);
    expect(lit, findsNothing);
  }, variant: macOS);

  testWidgets("When's this week narrows Pinned to this week's pinned notes", (
    tester,
  ) async {
    await home(tester);
    await pinOn(tester);
    for (final key in [
      'notes-view',
      'notes-filter-when',
      'notes-filter-when-thisWeek',
    ]) {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(bar, findsOneWidget);
    expect(rows(tester), unorderedEquals(['arjun', 'standup', 'keys']));
    expect(barCount(tester), 3);
  }, variant: macOS);

  testWidgets('the arrows walk every note in All notes, pinned ones too, and '
      'only the pinned notes in Pinned', (tester) async {
    await home(tester);
    String? selected() =>
        tester.widget<Sidebar>(find.byType(Sidebar)).selectedId;
    await tester.tap(find.byKey(const ValueKey('morning')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(selected(), 'arjun');

    await pinOn(tester);
    await tester.tap(find.byKey(ValueKey(pins.first)));
    await tester.pumpAndSettle();
    final seen = {selected()};
    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      seen.add(selected());
    }
    expect(seen, unorderedEquals(pins));
  }, variant: macOS);

  testWidgets('Quick find still finds every note while Pinned shows', (
    tester,
  ) async {
    await home(tester);
    await pinOn(tester);
    await tester.tap(find.byKey(const ValueKey('sidebar-search-box')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('command-menu-field')),
      'Morning',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('command-menu-row-Morning pages')),
      findsOneWidget,
    );
  }, variant: macOS);

  testWidgets('Archive and Recently deleted have no pin, and choosing one '
      'from Pinned leaves it', (tester) async {
    await home(tester);
    await pinOn(tester);
    for (final show in ['archive', 'trash']) {
      await tester.tap(filter);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('notes-filter-$show')));
      await tester.pumpAndSettle();
      expect(toggle, findsNothing, reason: show);
      expect(bar, findsNothing, reason: show);
      await tester.tap(filter);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('notes-filter-all')));
      await tester.pumpAndSettle();
      expect(toggle, findsOneWidget, reason: show);
      expectAllNotes(tester);
    }
  }, variant: macOS);

  testWidgets('a pin that comes or goes while the View menu is open leaves '
      'the menu open', (tester) async {
    final app = await home(tester, pinned: const []);
    final menu = find.byKey(const ValueKey('notes-filter-menu'));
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

  Future<NotesStore> twoPinned() async {
    final notes = NotesStore(MemoryStore());
    await notes.load();
    for (final body in [
      'Lisbon trip budget\nFlights for two',
      'Reading list\nPiranesi',
    ]) {
      notes.togglePinned(notes.create(body: body).id);
    }
    notes.create(body: 'Groceries\nMilk');
    return notes;
  }

  Future<void> pumpList(
    WidgetTester tester,
    NotesStore notes,
    List<Note> shown, {
    bool listed = true,
    bool pinnedOnly = false,
    double width = 320,
    double scale = 1,
  }) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: Sidebar(
                  width: width,
                  notes: shown,
                  pinnedNoteIds: notes.pinnedNoteIds,
                  selectedId: null,
                  query: '',
                  displayTime: (time) => time,
                  onSearch: () {},
                  onSelect: (_) {},
                  windowBar: const SizedBox(),
                  pinnedOnly: pinnedOnly,
                  onPinnedOnlyChanged: (_) {},
                  pinFilter: true,
                  pinnedListed: listed,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the count on the pin is the pinned notes the filters leave, '
      'and the pin stays while the list holds any', (tester) async {
    final notes = await twoPinned();
    final pinned = notes.notes.where(
      (note) => notes.pinnedNoteIds.contains(note.id),
    );
    final count = find.descendant(
      of: find.byType(PinnedToggle),
      matching: find.byType(CountBadge),
    );
    await pumpList(tester, notes, notes.notes);
    expect(tester.widget<CountBadge>(count).count, 2);
    await pumpList(tester, notes, [pinned.first]);
    expect(tester.widget<CountBadge>(count).count, 1);
    await pumpList(tester, notes, const []);
    expect(toggle, findsOneWidget);
    expect(count, findsNothing);
    await pumpList(tester, notes, const [], listed: false);
    expect(toggle, findsNothing);
  }, variant: macOS);

  for (final (name, width, scale) in [
    ('the narrowest list', 150.0, 1.0),
    ('a list at 2× text', 260.0, 2.0),
  ]) {
    testWidgets('in $name All notes keeps its words, under Pinned where the '
        'line is short of room', (tester) async {
      final notes = await twoPinned();
      await pumpList(
        tester,
        notes,
        [
          for (final note in notes.notes)
            if (notes.pinnedNoteIds.contains(note.id)) note,
        ],
        pinnedOnly: true,
        width: width,
        scale: scale,
      );
      expect(tester.takeException(), isNull);
      final words = tester.renderObject<RenderParagraph>(
        find.descendant(of: allNotes, matching: find.text('All notes')),
      );
      expect(words.didExceedMaxLines, isFalse);
      final button = tester.getRect(allNotes);
      expect(button.right, lessThanOrEqualTo(width));
      final title = tester.getRect(
        find.byKey(const ValueKey('notes-pinned-title')),
      );
      expect(button.top, greaterThanOrEqualTo(title.bottom));
    }, variant: macOS);
  }

  for (final (name, size, padding) in const [
    ('upright', Size(393, 852), FakeViewPadding(top: 59, bottom: 34)),
    ('on its side', Size(956, 440), FakeViewPadding(left: 62, right: 62)),
  ]) {
    testWidgets('an iPhone $name has no pin, and keeps Pinned with View all', (
      tester,
    ) async {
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
      expect(bar, findsNothing);
      expect(
        find.byKey(const ValueKey('sidebar-pinned-heading')),
        findsOneWidget,
      );
    });
  }

  testWidgets('a phone keeps its Pinned cards and has no pin', (tester) async {
    final app = TimelineApp()..sample();
    app.store.data['pinnedNoteIds.v1'] = pins;
    await app.pump(tester, phone: true);
    expect(toggle, findsNothing);
    expect(find.byKey(const ValueKey('phone-pinned-cards')), findsOneWidget);
    expect(mark, findsNothing);
  });
}
