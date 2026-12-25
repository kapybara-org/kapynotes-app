import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_drawing.dart' show NoteDrawing;
import 'package:kapy_notes/data/tags.dart' show TagStore;
import 'package:kapy_notes/ui/hugged_text.dart';
import 'package:kapy_notes/ui/notes_list.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:kapy_notes/ui/sidebar_days.dart';
import 'package:kapy_notes/ui/tag_colours.dart';
import 'package:kapy_notes/ui/tag_ui.dart' show TagDot;
import 'package:material_ui/material_ui.dart';

import 'recaps/timeline_app_fixtures.dart';
import 'test_fonts.dart';

/// Desktop Home's one list layout, the board's (KAP-526): every group is one
/// card of 54 high rows, and on a phone on its side, which has that layout,
/// Pinned is one row of cards over them.
void main() {
  setUpAll(loadTestFonts);

  final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

  Finder key(String name) => find.byKey(ValueKey(name));
  Finder row(String title) => find.byWidgetPredicate(
    (widget) => widget is NoteListRowFace && widget.note.title == title,
  );
  Finder card(String title) => find.byWidgetPredicate(
    (widget) => widget is NoteCardFace && widget.note.title == title,
  );
  Finder inside(Finder of, Finder matching) =>
      find.descendant(of: of, matching: matching);
  final pinnedCards = inside(
    key('desktop-pinned-row'),
    find.byType(NoteCardFace),
  );
  final viewAll = key('sidebar-view-all-pinned');

  const pinnable = ['arjun', 'morning', 'quote', 'keys'];

  /// Home at 1440 x 900 on the sample notes, with two more that hold an
  /// amount, [pin] pinned and the column [width] wide.
  Future<TimelineApp> home(
    WidgetTester tester, {
    List<String> pin = const [],
    double? width,
    void Function(TagStore tags)? tag,
  }) async {
    // Pinned's row of cards is a phone's on its side, which has the desktop
    // layout; a desktop's own list has each pinned note in its day.
    final sideways = pin.isNotEmpty;
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final app = TimelineApp()..sample();
    app.note('lisbon', DateTime(2026, 11, 19, 8), 'Lisbon budget\n412.00 EUR');
    app.note('hotel', DateTime(2026, 11, 19, 7), 'Lisbon hotel\n412.00 EUR');
    if (width != null) app.store.data['sidebar.v1'] = width;
    tag?.call(app.tags);
    await app.pump(tester, phone: sideways, sideways: sideways);
    app.notes.pinAll(pin, pinned: true);
    await tester.pumpAndSettle();
    return app;
  }

  testWidgets(
    "Drawings is cards two to a row, 160 by 140 in a 344 list, 8 apart and 8 "
    "in from its edges, as board 1UHJ-0 draws them (KAP-526)",
    (tester) async {
      final app = await home(tester);
      for (final title in ['Deck flow', 'Shelf plan', 'Logo ideas']) {
        final drawing = app.notes.create(drawing: true);
        app.notes.updateDrawing(drawing.id, NoteDrawing.empty, title: title);
      }
      await tester.tap(key('rail-drawings'));
      await tester.pumpAndSettle();

      final cards = inside(find.byType(Sidebar), find.byType(DrawingCardFace));
      expect(cards, findsNWidgets(3));
      final list = tester.getRect(find.byType(Sidebar));
      final rects =
          [
            for (final each in cards.evaluate())
              tester.getRect(find.byWidget(each.widget)),
          ]..sort(
            (a, b) => a.top == b.top
                ? a.left.compareTo(b.left)
                : a.top.compareTo(b.top),
          );
      expect(list.width, 344);
      expect(rects[0].size, const Size(160, 140));
      expect(rects[0].left, list.left + 8);
      expect(rects[1].left - rects[0].right, 8);
      expect(rects[1].top, rects[0].top);
      expect(rects[2].left, rects[0].left);
      expect(rects[2].top - rects[0].bottom, 8);
      final title = tester.widget<Text>(inside(cards, find.text('Deck flow')));
      expect(title.style?.fontSize, 13);
      expect(title.style?.fontWeight, FontWeight.w400);
    },
    variant: macOS,
  );

  for (final pinned in [1, 2, 3, 4]) {
    testWidgets('with $pinned pinned, Home shows ${pinned > 2 ? 2 : pinned} '
        'card${pinned == 1 ? '' : 's'} and View all only when some do not fit '
        '(KAP-523)', (tester) async {
      await home(tester, pin: pinnable.take(pinned).toList());
      expect(pinnedCards, findsNWidgets(pinned > 2 ? 2 : pinned));
      expect(viewAll, pinned > 2 ? findsOneWidget : findsNothing);
      if (pinned > 2) {
        expect(inside(viewAll, find.text('$pinned')), findsOneWidget);
      }
    }, variant: macOS);
  }

  testWidgets(
    'a narrow column shows one card, and View all with two or more pinned',
    (tester) async {
      await home(tester, pin: ['arjun'], width: 268);
      expect(pinnedCards, findsOneWidget);
      expect(viewAll, findsNothing);
    },
    variant: macOS,
  );

  testWidgets(
    'in a narrow column two pinned notes show one card and View all with 2',
    (tester) async {
      await home(tester, pin: ['arjun', 'morning'], width: 268);
      expect(pinnedCards, findsOneWidget);
      expect(viewAll, findsOneWidget);
      expect(inside(viewAll, find.text('2')), findsOneWidget);
    },
    variant: macOS,
  );

  testWidgets(
    "Pinned is the pin 16 in from the list's margin, its word 34 in, and the "
    'cards at the margin, 22 under its top and 108 high, their titles 14 in',
    (tester) async {
      await home(tester, pin: ['arjun', 'morning']);
      // In from the phone's side as the list's own room is.
      final list = find.byType(Sidebar);
      final margin =
          tester.getTopLeft(list).dx +
          MediaQuery.paddingOf(tester.element(list)).left +
          16;
      final heading = key('sidebar-pinned-heading');
      final word = tester.getTopLeft(inside(heading, find.text('Pinned')));
      final pin = tester.getTopLeft(inside(heading, find.byType(KapyIcon)));
      final cards = tester.getRect(key('desktop-pinned-row'));

      expect(pin.dx, margin + 16);
      expect(word.dx, margin + 34);
      expect(cards.left, margin);
      expect(cards.top - tester.getTopLeft(heading).dy, 22);
      expect(cards.height, 108);
      expect(pinnedCards, findsWidgets);
      for (final title in [
        for (final face in tester.widgetList<NoteCardFace>(pinnedCards))
          face.note.title,
      ]) {
        final at = tester.getRect(card(title));
        expect(at.height, 108, reason: title);
        expect(
          tester
              .getTopLeft(inside(card(title), find.byType(HuggedText)).first)
              .dx,
          at.left + 14,
          reason: title,
        );
      }
    },
    variant: macOS,
  );

  testWidgets(
    'each day on the rail is one card of 54 high rows, the title 16 in from '
    "the card's edge, the row itself 4 in from it",
    (tester) async {
      await home(tester);
      final titles = ['Morning pages', 'Call with Arjun', 'Quote for the deck'];
      final rows = [for (final title in titles) tester.getRect(row(title))];

      expect(NoteListRowFace.textStart, 16);
      for (final (at, rect) in rows.indexed) {
        expect(rect.height, 54, reason: titles[at]);
        expect(rect.left, rows.first.left, reason: titles[at]);
        expect(rect.width, rows.first.width, reason: titles[at]);
        if (at > 0) expect(rect.top, rows[at - 1].bottom, reason: titles[at]);
        expect(
          tester.getTopLeft(inside(row(titles[at]), find.text(titles[at]))).dx,
          rect.left - NoteListRowFace.inset + 16,
          reason: titles[at],
        );
      }
    },
    variant: macOS,
  );

  testWidgets('the View menu has no Layout group', (tester) async {
    await home(tester);
    await tester.tap(key('notes-view'));
    await tester.pumpAndSettle();
    expect(key('notes-filter-menu'), findsOneWidget);
    expect(find.text('Group by'), findsOneWidget);
    expect(find.text('Layout'), findsNothing);
    expect(key('notes-layout-list'), findsNothing);
    expect(key('notes-layout-grid'), findsNothing);
  }, variant: macOS);

  testWidgets(
    "a row's time is its clock on every day, the day's date standing beside "
    'its card (E3)',
    (tester) async {
      await home(tester);
      String date(String title) =>
          tester.widget<NoteListRowFace>(row(title)).date;

      expect(date('Call with Arjun'), '8:55');
      expect(date('Standup notes'), '17:05');
      expect(date('Pricing ideas'), '12:00');
      expect(key('day-date-day-2026-11-18'), findsOneWidget);
      expect(key('day-date-day-2026-11-16'), findsOneWidget);
    },
    variant: macOS,
  );

  /// Where the 18th's date stands against its first row, 'Standup notes'.
  ({Rect date, Rect row}) dated(WidgetTester tester) => (
    date: tester.getRect(key('day-date-day-2026-11-18')),
    row: tester.getRect(row('Standup notes')),
  );

  testWidgets(
    'a list whose cards have 240 beside the dates keeps each date beside its '
    'card; one a point narrower puts it over its card, on one line',
    (tester) async {
      // 16 in, 17 short of the edge, and the 44 column with its 8.
      await home(tester, width: 16 + 52 + 240 + 17);
      var (:date, row: first) = dated(tester);
      expect(date.right, lessThan(first.left));
      expect(date.top, closeTo(first.top, 8));
      expect(date.width, 44);

      await home(tester, width: 16 + 52 + 239 + 17);
      (:date, row: first) = dated(tester);
      expect(date.bottom, lessThanOrEqualTo(first.top));
      expect(date.height, lessThan(32));
      expect(tester.getTopLeft(find.text('Wed').first).dy, lessThan(first.top));
      expect(
        first.left,
        lessThan(date.right),
        reason: 'the card takes the width the dates had',
      );
    },
    variant: macOS,
  );

  testWidgets(
    'in a 400 wide window the list over the page puts each date over its card',
    (tester) async {
      await home(tester);
      tester.view.physicalSize = const Size(400, 900);
      await tester.pumpAndSettle();
      if (row('Standup notes').evaluate().isEmpty) {
        await tester.tap(
          find
              .byWidgetPredicate(
                (widget) =>
                    widget is Tooltip &&
                    (widget.message ?? '').startsWith('Show notes'),
              )
              .first,
        );
        await tester.pumpAndSettle();
      }
      final (:date, row: first) = dated(tester);
      expect(date.bottom, lessThanOrEqualTo(first.top));
      expect(date.height, lessThan(32));
    },
    variant: macOS,
  );

  testWidgets(
    "a note's tag dots, up to three, sit right of its title before its time, "
    'with no column at the left',
    (tester) async {
      await home(
        tester,
        tag: (tags) {
          for (final name in ['Work', 'Money', 'Home', 'Ideas']) {
            tags.addTag('arjun', tags.create(name)!.id);
          }
        },
      );
      Rect rect(String title, Finder matching) =>
          tester.getRect(inside(row(title), matching));

      const arjun = 'Call with Arjun';
      final title = rect(arjun, find.text(arjun));
      final dots = rect(arjun, find.byType(TagDots));
      final time = rect(arjun, find.text('8:55'));
      expect(inside(row(arjun), find.byType(TagDot)), findsNWidgets(3));
      expect(dots.left, greaterThanOrEqualTo(title.right));
      expect(dots.right, lessThan(time.left));
      expect(dots.width, 3 * TagDots.size + 2 * 6, reason: 'spaced 6 apart');
      expect(
        title.left,
        tester.getRect(row(arjun)).left - NoteListRowFace.inset + 16,
      );
      expect(inside(row('Morning pages'), find.byType(TagDot)), findsNothing);
    },
    variant: macOS,
  );

  testWidgets(
    'an amount line shows as written, 412.00 EUR, on a pinned card and on a '
    'row',
    (tester) async {
      await home(tester, pin: ['lisbon']);
      expect(inside(card('Lisbon budget'), find.text('412.00 EUR')), findsOne);
      await home(tester);
      expect(inside(row('Lisbon hotel'), find.text('412.00 EUR')), findsOne);
    },
    variant: macOS,
  );

  testWidgets(
    "away from the list, as on a day's page or a folder's, a row runs the "
    'width it is given, its title 16 in and its time 14 from the end; in the '
    "list's card it is a slip 4 in, its text the same 16 from the card",
    (tester) async {
      final now = DateTime(2026, 11, 19, 9, 12);
      final note = Note(
        id: 'arjun',
        body: 'Call with Arjun\nPricing page by Friday',
        createdAt: now,
        updatedAt: now,
      );
      Future<Rect> pump({required bool carded}) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: KapyTheme.dark(),
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 320,
                  child: NoteListRowFace(
                    note: note,
                    glance: NoteGlance.of(note, null),
                    date: '09:12',
                    selected: true,
                    hovering: false,
                    carded: carded,
                  ),
                ),
              ),
            ),
          ),
        );
        return tester.getRect(find.byType(NoteListRowFace));
      }

      final away = await pump(carded: false);
      expect(
        tester.getTopLeft(find.text('Call with Arjun')).dx - away.left,
        NoteListRowFace.textStart,
      );
      expect(away.right - tester.getTopRight(find.text('09:12')).dx, 14);
      final fill = tester.widget<Container>(
        find
            .descendant(
              of: find.byType(NoteListRowFace),
              matching: find.byType(Container),
            )
            .first,
      );
      expect((fill.decoration! as BoxDecoration).borderRadius, isNull);

      final carded = await pump(carded: true);
      expect(
        tester.getTopLeft(find.text('Call with Arjun')).dx -
            carded.left +
            NoteListRowFace.inset,
        NoteListRowFace.textStart,
      );
    },
  );

  testWidgets(
    "a list too narrow for the dates beside the cards puts each day's date "
    "over its card on the rows' text edge, with the month's and the week's "
    'labels, and every day the same 6 over its card (KAP-958)',
    (tester) async {
      await home(tester, width: 290);
      final dates = find.byType(SidebarDateBlock);
      expect(dates, findsWidgets);
      final rows = find.byType(NoteListRowFace);
      final firstRow = tester.widget<NoteListRowFace>(rows.first);
      final edge = tester
          .getRect(inside(rows.first, find.text(firstRow.note.title)))
          .left;
      final cards = [
        for (final element in rows.evaluate())
          tester.getRect(find.byWidget(element.widget)),
      ];
      var spaced = 0;
      for (final element in dates.evaluate()) {
        final date = find.byWidget(element.widget);
        final words = tester.getRect(inside(date, find.byType(Text)).first);
        expect(words.left, edge);
        final block = tester.getRect(date);
        expect(block.height, 20);
        // The last day's label can sit at the list's bottom edge with its
        // card scrolled out of view under the Notes and Folders tabs.
        final under = cards.where((card) => card.top > block.bottom);
        if (under.isEmpty) continue;
        final below = under
            .map((card) => card.top)
            .reduce((a, b) => a < b ? a : b);
        // The card's top is 4 over its first row's.
        expect(below - 4 - block.bottom, 6);
        spaced++;
      }
      expect(spaced, greaterThanOrEqualTo(3));
      final labels = find.byType(SidebarSectionLabel);
      expect(labels, findsWidgets);
      for (final element in labels.evaluate()) {
        final words = tester.getRect(
          inside(find.byWidget(element.widget), find.byType(Text)).first,
        );
        expect(words.left, edge);
      }
    },
    variant: macOS,
  );
}
