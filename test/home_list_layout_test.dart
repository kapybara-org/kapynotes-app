import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_drawing.dart' show NoteDrawing;
import 'package:kapy_notes/data/tags.dart' show TagStore;
import 'package:kapy_notes/ui/notes_list.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:kapy_notes/ui/tag_colours.dart';
import 'package:kapy_notes/ui/tag_ui.dart' show TagDot;
import 'package:material_ui/material_ui.dart';

import 'recaps/timeline_app_fixtures.dart';
import 'test_fonts.dart';

/// Desktop Home's notes list as one surface (KAP-1008): grey headings over
/// one-line rows straight on the list, the pinned notes as tiles over them;
/// and on a phone on its side, which lays out as a tablet does, the same at
/// the tablet's sizes.
void main() {
  setUpAll(loadTestFonts);

  final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

  Finder key(String name) => find.byKey(ValueKey(name));
  Finder row(String title) => find.byWidgetPredicate(
    (widget) => widget is NoteListRowFace && widget.note.title == title,
  );
  Finder inside(Finder of, Finder matching) =>
      find.descendant(of: of, matching: matching);
  final tiles = find.byType(NotePinTile);
  final viewAll = key('sidebar-view-all-pinned');

  /// Home at 1440 x 900 on the sample notes, with two more that hold an
  /// amount, [pin] pinned and the column [width] wide; on an iPhone on its
  /// side when [sideways].
  Future<TimelineApp> home(
    WidgetTester tester, {
    List<String> pin = const [],
    double? width,
    bool sideways = false,
    bool? previews,
    void Function(TagStore tags)? tag,
  }) async {
    debugDefaultTargetPlatformOverride = sideways
        ? TargetPlatform.iOS
        : TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final app = TimelineApp()..sample();
    app.note('lisbon', DateTime(2026, 11, 19, 8), 'Lisbon budget\n412.00 EUR');
    app.note('hotel', DateTime(2026, 11, 19, 7), 'Lisbon hotel\n412.00 EUR');
    if (width != null) app.store.data['sidebar.v1'] = width;
    if (previews != null) app.store.data['notesPreviews.v1'] = previews;
    tag?.call(app.tags);
    await app.pump(tester, phone: sideways, sideways: sideways);
    app.notes.pinAll(pin, pinned: true);
    await tester.pumpAndSettle();
    return app;
  }

  testWidgets(
    "Drawings is cards two to a row, 160 by 110 in a 344 list, 8 apart and 8 "
    "in from its edges, 16 between rows, as board 4 draws them (KAP-1008)",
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
      expect(rects[0].size, const Size(160, 110));
      expect(rects[0].left, list.left + 8);
      expect(rects[1].left - rects[0].right, 8);
      expect(rects[1].top, rects[0].top);
      expect(rects[2].left, rects[0].left);
      expect(rects[2].top - rects[0].bottom, 16);
      expect(
        tester
            .getSize(
              inside(
                cards,
                find.byKey(const ValueKey('drawing-card-thumbnail')),
              ).first,
            )
            .height,
        88,
      );
      final title = tester.widget<Text>(inside(cards, find.text('Deck flow')));
      expect(title.style?.fontSize, 13);
      expect(title.style?.fontWeight, FontWeight.w400);
    },
    variant: macOS,
  );

  testWidgets(
    'each day is a grey heading on the rows\' marks, 8 in, over one-line '
    'rows 30 high straight on the list, each name 32 in from its row\'s edge',
    (tester) async {
      await home(tester);
      final titles = ['Morning pages', 'Call with Arjun', 'Quote for the deck'];
      final rows = [for (final title in titles) tester.getRect(row(title))];
      final today = tester.getRect(key('day-heading-2026-11-19'));
      for (final (at, rect) in rows.indexed) {
        expect(rect.height, 30, reason: titles[at]);
        expect(rect.left, today.left, reason: titles[at]);
        expect(rect.width, rows.first.width, reason: titles[at]);
        if (at > 0) expect(rect.top, rows[at - 1].bottom, reason: titles[at]);
        expect(
          tester.getTopLeft(inside(row(titles[at]), find.text(titles[at]))).dx,
          rect.left + 8 + 16 + 8,
          reason: titles[at],
        );
        expect(
          inside(
            row(titles[at]),
            find.byKey(const ValueKey('note-row-preview')),
          ),
          findsNothing,
          reason: 'one line while previews are off',
        );
      }
      expect(rows.first.top - today.bottom, 4, reason: '4 under its heading');
      expect(
        tester
            .getTopLeft(
              inside(key('day-heading-2026-11-19'), find.text('Today')),
            )
            .dx,
        today.left + 8,
      );
      final month = tester.getRect(key('recap-heading-month-2026-11-1'));
      expect(
        month.top - tester.getRect(row('Lisbon hotel')).bottom,
        24,
        reason: '24 over a section',
      );
      expect(
        tester.getRect(key('day-heading-2026-11-16')).top -
            tester.getRect(row('Launch checklist')).bottom,
        12,
        reason: '12 over a day',
      );
      expect(
        find.ancestor(of: row('Morning pages'), matching: find.byType(Card)),
        findsNothing,
      );
    },
    variant: macOS,
  );

  testWidgets(
    'with no pointer to rest on a row the list starts with previews on '
    '(KAP-1008)',
    (tester) async {
      await home(tester, sideways: true);
      expect(
        inside(
          row('Call with Arjun'),
          find.byKey(const ValueKey('note-row-preview')),
        ),
        findsOneWidget,
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );

  testWidgets(
    'beside a pointer the list starts with previews off, one line a row',
    (tester) async {
      await home(tester);
      expect(find.byKey(const ValueKey('note-row-preview')), findsNothing);
      expect(tester.getSize(row('Call with Arjun')).height, 30);
    },
    variant: macOS,
  );

  testWidgets(
    'Show previews in the View menu gives each row its first words, as its '
    'second line on the name\'s edge, and is kept',
    (tester) async {
      final app = await home(tester);
      await tester.tap(key('notes-view'));
      await tester.pumpAndSettle();
      await tester.tap(key('notes-show-previews'));
      await tester.pumpAndSettle();
      expect(app.store.data['notesPreviews.v1'], isTrue);
      final preview = inside(
        row('Call with Arjun'),
        find.byKey(const ValueKey('note-row-preview')),
      );
      expect(preview, findsOneWidget);
      expect(
        tester.getTopLeft(preview).dx,
        tester
            .getTopLeft(
              inside(row('Call with Arjun'), find.text('Call with Arjun')),
            )
            .dx,
      );
      expect(tester.getSize(row('Call with Arjun')).height, greaterThan(30));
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
    "a row's time is its clock on every day, under its day's heading (E3)",
    (tester) async {
      await home(tester);
      String date(String title) =>
          tester.widget<NoteListRowFace>(row(title)).date;

      expect(date('Call with Arjun'), '8:55');
      expect(date('Standup notes'), '17:05');
      expect(date('Pricing ideas'), '12:00');
      expect(key('day-heading-2026-11-18'), findsOneWidget);
      expect(key('day-heading-2026-11-16'), findsOneWidget);
    },
    variant: macOS,
  );

  testWidgets(
    "a note's tag dots, up to three, sit right of its name before its time",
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
      expect(dots.width, 3 * TagDots.size + 2 * 4, reason: 'spaced 4 apart');
      expect(inside(row('Morning pages'), find.byType(TagDot)), findsNothing);
    },
    variant: macOS,
  );

  testWidgets(
    'an amount line shows as written, 412.00 EUR, in a row\'s preview',
    (tester) async {
      await home(tester, previews: true);
      expect(inside(row('Lisbon hotel'), find.text('412.00 EUR')), findsOne);
    },
    variant: macOS,
  );

  testWidgets(
    "a row runs the width it is given, its name 32 in and its time 8 from the "
    'end, filled with the selected grey and an 8 corner while open',
    (tester) async {
      final now = DateTime(2026, 11, 19, 9, 12);
      final note = Note(
        id: 'arjun',
        body: 'Call with Arjun\nPricing page by Friday',
        createdAt: now,
        updatedAt: now,
      );
      final theme = KapyTheme.dark();
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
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
                ),
              ),
            ),
          ),
        ),
      );
      final at = tester.getRect(find.byType(NoteListRowFace));
      expect(at.width, 320);
      expect(tester.getTopLeft(find.text('Call with Arjun')).dx - at.left, 32);
      expect(at.right - tester.getTopRight(find.text('09:12')).dx, 8);
      final fill = tester.widget<Container>(
        find
            .descendant(
              of: find.byType(NoteListRowFace),
              matching: find.byType(Container),
            )
            .first,
      );
      final box = fill.decoration! as BoxDecoration;
      expect(box.borderRadius, BorderRadius.circular(8));
      expect(box.color, theme.extension<CalcPalette>()!.desk.selected);
    },
    variant: macOS,
  );

  testWidgets(
    'the narrowest list keeps each row on its line, its time in view',
    (tester) async {
      await home(tester, width: 150);
      expect(tester.takeException(), isNull);
      final at = tester.getRect(row('Call with Arjun'));
      final time = tester.getRect(
        inside(row('Call with Arjun'), find.text('8:55')),
      );
      expect(time.right, lessThanOrEqualTo(at.right - 8));
      expect(at.height, 30);
    },
    variant: macOS,
  );

  testWidgets(
    'an iPhone on its side lays the list out at the tablet\'s sizes: 44 rows, '
    'tiles 44 tall two across and View all past six',
    (tester) async {
      await home(
        tester,
        sideways: true,
        previews: false,
        pin: ['arjun', 'morning', 'quote', 'keys', 'standup', 'gym', 'launch'],
      );
      expect(tiles, findsNWidgets(6));
      expect(viewAll, findsOneWidget);
      expect(tester.getSize(tiles.first).height, 44);
      expect(
        tester.getRect(tiles.at(1)).left - tester.getRect(tiles.at(0)).right,
        8,
      );
      expect(tester.getSize(row('Lisbon budget')).height, 44);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
  );
}
