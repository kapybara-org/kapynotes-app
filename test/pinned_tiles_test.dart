import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/notes_list.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:material_ui/material_ui.dart';

import 'recaps/timeline_app_fixtures.dart';
import 'test_fonts.dart';

/// On a desktop's Home (KAP-1008) the pinned notes sit over the days as
/// tiles, two across; past six, View all opens the Pinned page with every
/// one of them, whose back arrow and Esc bring every note back.
void main() {
  setUpAll(loadTestFonts);

  final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

  final tiles = find.byType(NotePinTile);
  final viewAll = find.byKey(const ValueKey('sidebar-view-all-pinned'));
  final back = find.byKey(const ValueKey('sidebar-pinned-back'));
  final today = find.byKey(const ValueKey('day-heading-2026-11-19'));
  final yesterday = find.byKey(const ValueKey('day-heading-2026-11-18'));

  /// Pinned across four days: today, yesterday, Mon 16 and 8 Nov.
  const pins = ['arjun', 'standup', 'keys', 'week-8'];

  /// Seven, one more than the tiles show.
  const many = [...pins, 'morning', 'gym', 'launch'];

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

  Finder tile(String id) => find.byWidgetPredicate(
    (widget) => widget is NotePinTile && widget.note.id == id,
  );

  List<String> tiled(WidgetTester tester) => [
    for (final tile in tester.widgetList<NotePinTile>(tiles)) tile.note.id,
  ];

  List<String> rows(WidgetTester tester) => [
    for (final row in tester.widgetList<NoteRow>(find.byType(NoteRow)))
      if (row.style == NoteRowStyle.row) row.note.id,
  ];

  void expectHome(WidgetTester tester) {
    expect(back, findsNothing);
    expect(today, findsOneWidget);
  }

  Future<void> viewAllPinned(WidgetTester tester) async {
    await tester.tap(viewAll);
    await tester.pumpAndSettle();
  }

  testWidgets('the pinned notes are tiles two across over the days, and '
      'each stays in its day too, with its pin (KAP-820)', (tester) async {
    await home(tester);
    expect(tiled(tester), unorderedEquals(pins));
    expect(viewAll, findsNothing, reason: 'all four fit');
    // Each laid out in its day; 8 Nov's week is folded under its row.
    for (final id in ['arjun', 'standup', 'keys']) {
      expect(rows(tester), contains(id), reason: id);
    }
    final mark = find.byKey(const ValueKey('note-row-pin'));
    Finder row(String id) => find.byWidgetPredicate(
      (widget) =>
          widget is NoteRow &&
          widget.note.id == id &&
          widget.style == NoteRowStyle.row,
    );
    expect(find.descendant(of: row('arjun'), matching: mark), findsOneWidget);
    expect(find.descendant(of: row('morning'), matching: mark), findsNothing);
    expect(
      tester.getRect(row('arjun')).bottom,
      lessThan(tester.getRect(yesterday).top),
      reason: 'in its own day',
    );
    final first = tester.getRect(tiles.at(0));
    final second = tester.getRect(tiles.at(1));
    final third = tester.getRect(tiles.at(2));
    expect(second.top, first.top, reason: 'two across');
    expect(second.left - first.right, 4);
    expect(third.top - first.bottom, 4);
    expect(third.left, first.left);
    expect(first.height, 30);
    expect(
      tester.getRect(tiles.last).bottom,
      lessThan(tester.getRect(today).top),
    );
  }, variant: macOS);

  testWidgets('a tile is filled with the control grey, the open one with the '
      "selected grey, its name in the rows' type", (tester) async {
    await home(tester);
    final palette = Theme.of(
      tester.element(tiles.first),
    ).extension<CalcPalette>()!;
    Color? fill(String id) =>
        (tester
                    .widget<Container>(
                      find
                          .descendant(
                            of: tile(id),
                            matching: find.byType(Container),
                          )
                          .first,
                    )
                    .decoration!
                as BoxDecoration)
            .color;
    expect(fill('standup'), palette.desk.control);
    await tester.tap(tile('standup'));
    await tester.pumpAndSettle();
    expect(fill('standup'), palette.desk.selected);
    expect(
      tester
          .widget<Text>(
            find.descendant(
              of: tile('standup'),
              matching: find.text('Standup notes'),
            ),
          )
          .style!
          .fontSize,
      13,
    );
  }, variant: macOS);

  testWidgets('past six, View all with the count opens the Pinned page with '
      'every pinned note; its arrow comes back', (tester) async {
    await home(tester, pinned: many);
    expect(tiled(tester), hasLength(6));
    expect(viewAll, findsOneWidget);
    await viewAllPinned(tester);
    expect(back, findsOneWidget);
    expect(tiles, findsNothing);
    expect(rows(tester), unorderedEquals(many));
    expect(today, findsNothing, reason: 'no days on the Pinned page');
    expect(
      find.descendant(
        of: find.byType(SidebarWindowBar),
        matching: find.text('Pinned'),
      ),
      findsOneWidget,
    );
    await tester.tap(back);
    await tester.pumpAndSettle();
    expectHome(tester);
    expect(tiled(tester), hasLength(6));
  }, variant: macOS);

  testWidgets('Esc on the Pinned page, from a row or its arrow, brings every '
      'note back', (tester) async {
    await home(tester, pinned: many);
    await viewAllPinned(tester);
    await tester.tap(find.byKey(const ValueKey('keys')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expectHome(tester);

    await viewAllPinned(tester);
    Focus.of(
      tester.element(
        find.descendant(of: back, matching: find.byType(KapyIcon)),
      ),
    ).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expectHome(tester);
  }, variant: macOS);

  testWidgets('a screen reader hears View all with its count, and a tile as '
      'a pinned note', (tester) async {
    final semantics = tester.ensureSemantics();
    await home(tester, pinned: many);
    expect(find.bySemanticsLabel('View all 7 pinned notes'), findsOneWidget);
    expect(
      find.bySemanticsLabel(
        RegExp(r'^Call with Arjun.*\bpinned\b', caseSensitive: false),
      ),
      findsOneWidget,
    );
    semantics.dispose();
  }, variant: macOS);

  testWidgets('pinning a note makes it a tile and keeps it in its day; '
      'unpinning takes the tile away', (tester) async {
    final app = await home(tester);
    expect(rows(tester), contains('gym'));
    app.notes.pinAll(['gym'], pinned: true);
    await tester.pumpAndSettle();
    expect(tiled(tester), contains('gym'));
    expect(rows(tester), contains('gym'));
    app.notes.pinAll(['gym'], pinned: false);
    await tester.pumpAndSettle();
    expect(tiled(tester), isNot(contains('gym')));
    expect(rows(tester), contains('gym'));
  }, variant: macOS);

  testWidgets('with no pinned note there are no tiles, and the first pin '
      'brings one', (tester) async {
    final app = await home(tester, pinned: const []);
    expect(tiles, findsNothing);
    expect(find.byKey(const ValueKey('sidebar-pins')), findsNothing);
    app.notes.pinAll(['arjun'], pinned: true);
    await tester.pumpAndSettle();
    expect(tiled(tester), ['arjun']);
  }, variant: macOS);

  testWidgets('unpinning on the Pinned page takes the note off it, and '
      'unpinning the last goes back to Home', (tester) async {
    final app = await home(tester, pinned: many);
    await viewAllPinned(tester);
    app.notes.pinAll(['launch'], pinned: false);
    await tester.pumpAndSettle();
    expect(rows(tester), unorderedEquals(many.take(6)));
    app.notes.pinAll(many.take(6), pinned: false);
    await tester.pumpAndSettle();
    expectHome(tester);
    expect(tiles, findsNothing);
  }, variant: macOS);

  testWidgets('each launch starts on Home, whatever was showing', (
    tester,
  ) async {
    final app = await home(tester, pinned: many);
    await viewAllPinned(tester);
    expect(back, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    app.store.data['pinnedShown.v1'] = true;
    await home(tester, again: app);
    expectHome(tester);
    expect(tiled(tester), hasLength(6));
  }, variant: macOS);

  testWidgets('New note on the Pinned page goes back to Home with the new '
      'note in today', (tester) async {
    await home(tester, pinned: many);
    await viewAllPinned(tester);
    await tester.tap(find.byKey(const ValueKey('sidebar-new-note')));
    await tester.pumpAndSettle();
    expectHome(tester);
    final made = tester.widget<Sidebar>(find.byType(Sidebar)).selectedId;
    expect(rows(tester), contains(made));
    expect(many, isNot(contains(made)));
  }, variant: macOS);

  testWidgets('a day picked on the Pinned page goes back to Home', (
    tester,
  ) async {
    final app = await home(tester, pinned: many);
    await viewAllPinned(tester);
    app.ai.host!.openDay(DateTime(2026, 11, 16));
    await tester.pumpAndSettle();
    expect(back, findsNothing);
    expect(
      find.byKey(const ValueKey('day-heading-2026-11-16')),
      findsOneWidget,
    );
  }, variant: macOS);

  testWidgets('a View filter narrows the Pinned page, and one that leaves '
      'none says so', (tester) async {
    await home(tester, pinned: many);
    await viewAllPinned(tester);
    await tester.tap(find.byKey(const ValueKey('notes-view')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('media-filter-video')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(back, findsOneWidget);
    expect(rows(tester), isEmpty);
    expect(find.text('No matching pinned notes'), findsOneWidget);
  }, variant: macOS);

  testWidgets(
    "When's this week narrows the tiles to this week's pinned notes",
    (tester) async {
      await home(tester);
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
      expect(tiled(tester), unorderedEquals(['arjun', 'standup', 'keys']));
    },
    variant: macOS,
  );

  testWidgets('a pinned note opened at its tile walks from its row in its '
      'day, which shows it open too', (tester) async {
    await home(tester);
    String? selected() =>
        tester.widget<Sidebar>(find.byType(Sidebar)).selectedId;
    await tester.tap(tile('keys'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<NoteRow>(
            find.byWidgetPredicate(
              (widget) =>
                  widget is NoteRow &&
                  widget.style == NoteRowStyle.row &&
                  widget.note.id == 'keys',
            ),
          )
          .selected,
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(selected(), 'pricing');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(selected(), 'keys');
  }, variant: macOS);

  testWidgets('Archive and Recently deleted have no tiles', (tester) async {
    await home(tester);
    for (final show in ['archive', 'trash']) {
      await tester.tap(find.byKey(const ValueKey('notes-view')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(ValueKey('notes-filter-$show')));
      await tester.pumpAndSettle();
      expect(tiles, findsNothing, reason: show);
      await tester.tap(find.byKey(const ValueKey('notes-view')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('notes-filter-all')));
      await tester.pumpAndSettle();
      expect(tiled(tester), unorderedEquals(pins), reason: show);
    }
  }, variant: macOS);

  testWidgets("a tablet's tiles are 44 tall with 8 between them", (
    tester,
  ) async {
    final app = TimelineApp()..sample();
    app.store.data['pinnedNoteIds.v1'] = pins;
    await app.pump(tester, phone: false);
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    tester.view.physicalSize = const Size(1180, 820);
    tester.view.display.size = const Size(1180, 820);
    addTearDown(tester.view.display.reset);
    await tester.pumpAndSettle();
    expect(tiled(tester), unorderedEquals(pins));
    expect(tester.getSize(tiles.first).height, 44);
    expect(
      tester.getRect(tiles.at(1)).left - tester.getRect(tiles.at(0)).right,
      8,
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('a phone keeps its Pinned cards, with no tiles', (tester) async {
    final app = TimelineApp()..sample();
    app.store.data['pinnedNoteIds.v1'] = pins;
    await app.pump(tester, phone: true);
    expect(tiles, findsNothing);
    expect(find.byKey(const ValueKey('phone-pinned-cards')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('sidebar-pinned-heading')),
      findsOneWidget,
    );
  });
}
