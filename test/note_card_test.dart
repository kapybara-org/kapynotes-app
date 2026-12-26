import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/ui/checklist_pie.dart';
import 'package:kapy_notes/ui/notes_list.dart';
import 'package:kapy_notes/ui/tag_colours.dart';
import 'package:kapy_notes/ui/tag_ui.dart' show TagDot;
import 'package:kapy_notes/ui/tasks/task_marks.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);

  final palette = KapyTheme.darkPalette;
  const travel = (name: 'Travel', colour: TagColour.sage);
  const money = (name: 'Money', colour: TagColour.rust);

  Note note(String body) => Note(
    id: 'note-1',
    body: body,
    createdAt: DateTime(2026, 11, 1),
    updatedAt: DateTime(2026, 11, 17, 11, 15),
  );

  Future<void> pumpCard(
    WidgetTester tester,
    Note note, {
    List<TagMark> tags = const [],
    bool selected = false,
    bool hovering = false,
    double width = 300,
    ThemeData? theme,
  }) => tester.pumpWidget(
    MaterialApp(
      theme: theme ?? KapyTheme.dark(),
      home: Material(
        child: TagMarks(
          marksOf: (_) => tags,
          child: Center(
            child: SizedBox(
              width: width,
              height: NoteCardFace.height,
              child: NoteCardFace(
                note: note,
                glance: NoteGlance.of(note, null),
                date: 'Today, 11:15',
                day: 'Today',
                selected: selected,
                hovering: hovering,
              ),
            ),
          ),
        ),
      ),
    ),
  );

  BoxDecoration card(WidgetTester tester) =>
      tester
              .widget<Container>(
                find
                    .descendant(
                      of: find.byType(NoteCardFace),
                      matching: find.byType(Container),
                    )
                    .first,
              )
              .decoration!
          as BoxDecoration;

  TextStyle styleOf(WidgetTester tester, String text) =>
      tester.widget<Text>(find.text(text)).style!;

  /// Every fill painted inside the card: its own, and anything nested in it.
  List<Color> fills(WidgetTester tester) => [
    for (final widget in tester.widgetList(
      find.descendant(
        of: find.byType(NoteCardFace),
        matching: find.byWidgetPredicate(
          (widget) => widget is DecoratedBox || widget is ColoredBox,
        ),
      ),
    ))
      switch (widget) {
        DecoratedBox(decoration: BoxDecoration(:final color?)) => color,
        ColoredBox(:final color) => color,
        _ => null,
      },
  ].nonNulls.toList();

  testWidgets('a card paints one opaque fill, so its shadow never shows '
      'through, at rest, under the pointer and open', (tester) async {
    for (final (selected, hovering) in [
      (false, false),
      (false, true),
      (true, false),
    ]) {
      for (final theme in [KapyTheme.dark(), KapyTheme.light()]) {
        await pumpCard(
          tester,
          note('Reading list\nDeep Work, Dune'),
          selected: selected,
          hovering: hovering,
          theme: theme,
        );
        await tester.pumpAndSettle();
        final painted = fills(tester);
        expect(painted, [card(tester).color], reason: '$selected $hovering');
        expect(painted.single.a, 1, reason: '$selected $hovering');
      }
    }
  });

  testWidgets("a card sits on its theme's own card colour, a step up under "
      "the pointer and the selected row's fill when open", (tester) async {
    Future<int> fill(
      ThemeData theme, {
      bool selected = false,
      bool hovering = false,
    }) async {
      await pumpCard(
        tester,
        note('Reading list'),
        selected: selected,
        hovering: hovering,
        theme: theme,
      );
      // A new theme eases in; read the card once it has.
      await tester.pumpAndSettle();
      return card(tester).color!.toARGB32();
    }

    for (final (theme, palette) in [
      (KapyTheme.light(), KapyTheme.lightPalette),
      (KapyTheme.dark(), KapyTheme.darkPalette),
    ]) {
      expect(await fill(theme), palette.cardBackground.toARGB32());
      expect(
        await fill(theme, hovering: true),
        Color.alphaBlend(palette.fillRest, palette.cardBackground).toARGB32(),
      );
      final dark = palette.brightness == Brightness.dark;
      final selected = await fill(theme, selected: true);
      expect(
        selected,
        (dark
                ? palette.selectedBackground
                : Color.alphaBlend(
                    palette.textPrimary.withValues(alpha: 0.12),
                    palette.cardBackground,
                  ))
            .toARGB32(),
      );
      if (dark) continue;
      // In light, the open card stands out from both the white it rests on
      // and the sidebar beside it, instead of nearly matching the sidebar.
      expect(Color(selected).r * 255, inInclusiveRange(224, 232));
      expect(selected, isNot(palette.sidebarBackground.toARGB32()));
    }
  });

  testWidgets('a card at rest has no outline, its title 14/18 at '
      '500', (tester) async {
    await pumpCard(tester, note('Reading list\nDeep Work, Dune'));

    expect(card(tester).color, palette.cardBackground);
    expect(card(tester).border, isNull);
    expect(find.byType(TagDots), findsNothing);
    final title = styleOf(tester, 'Reading list');
    expect(title.fontFamily, AppFonts.ui);
    expect(title.fontSize, AppTypeScale.row);
    expect(title.height, 18 / AppTypeScale.row);
    expect(title.fontVariations, AppWeight.variations(AppWeight.medium));
    expect(title.color, palette.textPrimary);
    expect(styleOf(tester, 'Today, 11:15').color, palette.textTertiary);
  });

  testWidgets('a tag gives a card its dot, never its name or its colour', (
    tester,
  ) async {
    await pumpCard(
      tester,
      note('Trip budget\n₹28,000'),
      tags: const [travel, money],
    );

    expect(card(tester).color, palette.cardBackground);
    expect(find.text('Travel'), findsNothing);
    expect(find.text('Money'), findsNothing);
    expect(tester.getSize(find.byType(TagDots)).width, 2 * TagDots.size + 4);
  });

  List<Rect> dotRects(WidgetTester tester) => [
    for (final element
        in find
            .descendant(of: find.byType(TagDots), matching: find.byType(TagDot))
            .evaluate())
      tester.getRect(find.byWidget(element.widget)),
  ];

  testWidgets('on the Mac a card draws its tags as 6 px dots, 4 apart, with '
      'no ring', (tester) async {
    await pumpCard(
      tester,
      note('Trip budget\n₹28,000'),
      tags: const [travel, money],
    );

    final dots = dotRects(tester);
    expect(dots.map((dot) => dot.size), [const Size(6, 6), const Size(6, 6)]);
    expect(dots[1].left - dots[0].right, 4);
    for (final box in tester.widgetList<Container>(
      find.descendant(
        of: find.byType(TagDots),
        matching: find.byType(Container),
      ),
    )) {
      final decoration = box.decoration! as BoxDecoration;
      expect(decoration.boxShadow, isNull);
      expect(decoration.border, isNull);
    }
  });

  testWidgets("a phone's note row titles are 16/22", (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final row = note('Reading list\nDeep Work, Dune');
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Material(
          child: NoteListRowFace(
            note: row,
            glance: NoteGlance.of(row, null),
            date: '11:15',
            selected: false,
            hovering: false,
            touch: true,
          ),
        ),
      ),
    );

    final title = styleOf(tester, 'Reading list');
    expect(title.fontSize, AppTypeScale.row);
    expect(title.height, 22 / AppTypeScale.row);
  });

  testWidgets("a phone's row keeps its time beside the title, and at large "
      'text drops it under the title so the title has the whole line', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final row = note('Welcome to Kapy Notes\nThis note is also a calculator');
    for (final scale in [1.0, 1.6]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: MediaQuery(
            data: MediaQueryData(
              size: const Size(360, 640),
              textScaler: TextScaler.linear(scale),
            ),
            child: Material(
              child: NoteListRowFace(
                note: row,
                glance: NoteGlance.of(row, null),
                date: '14:30',
                selected: false,
                hovering: false,
                touch: true,
              ),
            ),
          ),
        ),
      );
      final title = tester.getRect(find.text('Welcome to Kapy Notes'));
      final time = tester.getRect(find.text('14:30'));
      if (scale == 1.0) {
        expect(time.top, lessThan(title.bottom), reason: 'beside at 1x');
        expect(time.left, greaterThan(title.right));
        continue;
      }
      expect(time.top, greaterThanOrEqualTo(title.bottom - 1));
      expect(time.left, title.left);
      final words = tester.renderObject<RenderParagraph>(
        find.text('Welcome to Kapy Notes'),
      );
      expect(words.didExceedMaxLines, isFalse);
    }
  });

  testWidgets('on a phone the dots are 6 px and 4 apart (2MF7-0)', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: const Center(child: TagDots(tags: [travel, money])),
      ),
    );

    final dots = dotRects(tester);
    expect(dots.map((dot) => dot.size), [const Size(6, 6), const Size(6, 6)]);
    expect(dots[1].left - dots[0].right, 4);
    expect(TagDots.widthFor(2), 16);
  });

  testWidgets('a phone row with three tags shows two dots 5 apart, 17 wide', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final row = note('Trip budget');
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Material(
          child: TagMarks(
            marksOf: (_) => const [
              travel,
              money,
              (name: 'Work', colour: TagColour.mustard),
            ],
            child: NoteListRowFace(
              note: row,
              glance: NoteGlance.of(row, null),
              date: '11:15',
              selected: false,
              hovering: false,
              touch: true,
            ),
          ),
        ),
      ),
    );

    expect(dotRects(tester), hasLength(2));
    expect(tester.getSize(find.byType(TagDots)).width, 17);
  });

  testWidgets(
    "a row on the page puts its dots after the date in a 20 slot, and a "
    "figure's preview in the title's ink (20DM-0)",
    (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      Future<void> pump(Note row, List<TagMark> tags) => tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Material(
            child: TagMarks(
              marksOf: (_) => tags,
              child: NoteListRowFace(
                note: row,
                glance: NoteGlance.of(row, null),
                date: '2 Nov',
                selected: false,
                hovering: false,
                touch: true,
                onPage: true,
              ),
            ),
          ),
        ),
      );

      await pump(note('Lisbon budget\n412.00 EUR'), const [travel, money]);
      final slot = tester.getRect(find.byKey(const ValueKey('note-row-dots')));
      expect(slot.width, 20);
      expect(slot.left - tester.getRect(find.text('2 Nov')).right, 8);
      expect(dotRects(tester).first.left, slot.left);
      final palette = tester.element(find.byType(NoteListRowFace)).palette;
      expect(styleOf(tester, '412.00 EUR').color, palette.textPrimary);

      await pump(note('Reading list\nThe Overstory, Piranesi'), const []);
      expect(
        tester.getSize(find.byKey(const ValueKey('note-row-dots'))).width,
        20,
        reason: 'the slot holds its room on a row with no tags',
      );
      expect(
        styleOf(tester, 'The Overstory, Piranesi').color,
        palette.textSecondary,
      );
    },
  );

  testWidgets("a card's preview line is Figtree 12/16 at 400 in T2", (
    tester,
  ) async {
    await pumpCard(tester, note('Reading list\nDeep Work, Dune'));

    final preview = styleOf(tester, 'Deep Work, Dune');
    expect(preview.fontFamily, AppFonts.ui);
    expect(preview.fontSize, 12);
    expect(preview.height, 16 / 12);
    expect(preview.fontVariations, AppWeight.variations(AppWeight.regular));
    expect(preview.color, palette.textSecondary);
  });

  testWidgets('the selected card is a step lighter, with no tilt and no '
      'outline, and its meta steps up to T2', (tester) async {
    await pumpCard(
      tester,
      note('Trip budget\n₹28,000'),
      tags: const [travel],
      selected: true,
    );

    expect(
      find.descendant(
        of: find.byType(NoteCardFace),
        matching: find.byType(Transform),
      ),
      findsNothing,
    );
    expect(card(tester).color, palette.selectedBackground);
    expect(card(tester).border, isNull);
    expect(styleOf(tester, 'Today, 11:15').color, palette.textSecondary);
  });

  testWidgets('a pinned card on a phone puts its pick box in front of the '
      'title, as the rows do, and keeps the title clear of it', (tester) async {
    for (final picking in [null, true]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Material(
            child: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 300,
                child: PhoneCardFace(
                  note: note('Lisbon trip budget\nFlights for two'),
                  glance: NoteGlance.of(note('Lisbon trip budget'), null),
                  date: 'Today, 15:38',
                  selected: false,
                  picking: picking,
                ),
              ),
            ),
          ),
        ),
      );
      final title = tester.getRect(find.text('Lisbon trip budget').first);
      final box = find.byType(PickBox);
      if (picking == null) {
        expect(box, findsNothing);
        continue;
      }
      final pick = tester.getRect(box);
      expect(pick.right, lessThan(title.left));
      expect(pick.center.dy, closeTo(title.center.dy, 2));
      expect(title.right, lessThanOrEqualTo(300 - 12));
    }
  });

  testWidgets('beside a pointer a time heading is 12/16 in the tertiary '
      'grey, Today in the secondary at medium, its count in the tertiary, '
      'with no rule after it (KAP-1008)', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: const Material(
          child: SizedBox(
            width: 300,
            child: Column(
              children: [
                NotesGroupHeading(label: 'Yesterday', detail: '2'),
                NotesGroupHeading(label: 'Today', strong: true),
              ],
            ),
          ),
        ),
      ),
    );

    final label = styleOf(tester, 'Yesterday');
    expect(label.fontSize, 12);
    expect(label.height, 16 / 12);
    expect(
      label.fontVariations,
      chromeStyle(
        size: 12,
        line: 16,
        weight: AppWeight.regular,
        color: palette.textTertiary,
      ).fontVariations,
    );
    expect(label.color, palette.textTertiary);
    final today = styleOf(tester, 'Today');
    expect(today.fontSize, 12);
    expect(
      today.fontVariations,
      chromeStyle(
        size: 12,
        line: 16,
        weight: AppWeight.medium,
        color: palette.textSecondary,
      ).fontVariations,
    );
    expect(today.color, palette.textSecondary);
    final count = styleOf(tester, '2');
    expect(count.fontSize, 12);
    expect(count.fontVariations, label.fontVariations);
    expect(count.color, palette.textTertiary);
    expect(
      find.descendant(
        of: find.byType(NotesGroupHeading),
        matching: find.byType(ColoredBox),
      ),
      findsNothing,
    );
  });

  testWidgets('a card with no text says so in italic', (tester) async {
    await pumpCard(tester, note(''));

    final fallback = tester.widget<Text>(find.text('No text yet'));
    expect(fallback.style?.fontStyle, FontStyle.italic);
  });

  testWidgets('a meta row short of room gives its day for its date, and keeps '
      'its dot and never names the tag', (tester) async {
    final seen = <(bool, bool)>{};
    for (var width = 400.0; width >= 90; width -= 4) {
      await pumpCard(
        tester,
        note('SnowSEO Issues\n☑ crawl\n☐ fix titles'),
        tags: const [travel],
        width: width,
      );
      final named = find.text('Travel').evaluate().isNotEmpty;
      final timed = find.text('Today, 11:15').evaluate().isNotEmpty;
      expect(named, isFalse, reason: 'at $width');
      expect(find.byType(TagDot), findsOneWidget, reason: 'at $width');
      expect(tester.takeException(), isNull, reason: 'at $width');
      seen.add((named, timed));
    }
    expect(seen, containsAll({(false, true), (false, false)}));
  });

  testWidgets('a task\'s note square takes its first tag\'s dot', (
    tester,
  ) async {
    Future<Color?> square(List<TagMark> tags) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: TagMarks(
            marksOf: (_) => tags,
            child: Center(child: NoteSwatch(note: note('Trip budget'))),
          ),
        ),
      );
      return (tester
                  .widget<Container>(
                    find.descendant(
                      of: find.byType(NoteSwatch),
                      matching: find.byType(Container),
                    ),
                  )
                  .decoration!
              as BoxDecoration)
          .color;
    }

    expect(await square(const []), palette.switchTrackOff);
    expect(await square(const [travel]), TagColour.sage.dot(palette));
  });

  group('markdown tasks, read as the header and Tasks read them', () {
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    Future<void> pumpRow(
      WidgetTester tester,
      Note note, {
      bool touch = false,
      bool previews = false,
    }) => tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Material(
          child: TagMarks(
            marksOf: (_) => const [],
            child: Center(
              child: SizedBox(
                width: 360,
                child: NoteListRowFace(
                  note: note,
                  glance: NoteGlance.of(note, null),
                  date: '11:15',
                  selected: false,
                  hovering: false,
                  touch: touch,
                  previews: previews,
                ),
              ),
            ),
          ),
        ),
      ),
    );

    test("a table's row shows its cells' words, never its pipes or <br>", () {
      final engine = CalcEngine(ratesPerUsd: const {});
      NoteGlance glance(String body) => NoteGlance.of(note(body), engine);
      final joined = glance(
        'Table test\n| Item |\n| --- |\n| line one<br>line twoItem |',
      );
      expect(joined.listed, 'line one line twoItem');
      expect(joined.carded, 'line one line twoItem');
      expect(
        glance('Shop\n| Item | Price |\n|:--|--:|\n| Tea | 4 \\| tax |').listed,
        'Tea · 4 | tax',
      );
      expect(
        glance('Shop\n|  |  |\n| --- | --- |\n| Tea | 2 + 3 |').listed,
        'Tea · 2 + 3',
        reason:
            'an empty header and the rule have no words, and a row never '
            'works a sum out',
      );
      expect(glance('Shop\n|  |\n| --- |').listed, isNull);
    });

    group('a table is shown by its words after it, else its first row, else '
        'its header unless that is the title (KAP-762)', () {
      final engine = CalcEngine(ratesPerUsd: const {});
      NoteGlance glance(String body) => NoteGlance.of(note(body), engine);
      const table =
          '| Item | Price |\n| --- | --- |\n| Tea | 4 |\n| Milk | 2 |';

      test('under a title, with words after the table', () {
        final after = glance('Groceries\n$table\n\nBuy before Friday\nMore');
        expect(after.listed, 'Buy before Friday');
        expect(after.carded, 'Buy before Friday');
        expect(
          glance('Groceries\n$table\nBuy before Friday').listed,
          'Buy before Friday',
        );
        expect(
          glance('Groceries\n$table\n\n- [ ] Pay rent').listed,
          'Pay rent',
        );
        expect(glance('Groceries\n$table\n\n2 + 3').result, '5');
      });

      test('under a title, with nothing after the table', () {
        expect(glance('Groceries\n$table').listed, 'Tea · 4');
        expect(glance('Groceries\n$table\n\n- \n').listed, 'Tea · 4');
      });

      test('opening the note, as its title is the header row', () {
        expect(
          glance('$table\n\nBuy before Friday').listed,
          'Buy before Friday',
        );
        expect(glance(table).listed, 'Tea · 4');
      });

      test('a header and its rule alone show the header, unless it is the '
          'title', () {
        expect(
          glance('Groceries\n| Item | Price |\n| --- | --- |').listed,
          'Item · Price',
        );
        expect(glance('| Item | Price |\n| --- | --- |').listed, isNull);
      });

      test(
        'a table with empty rows shows its header, but never over words',
        () {
          const bare = '| Item | Price |\n| --- | --- |\n|  |  |';
          expect(glance('Groceries\n$bare').listed, 'Item · Price');
          expect(
            glance('Groceries\n$bare\n\nBuy before Friday').listed,
            'Buy before Friday',
          );
          expect(glance('Groceries\n$bare\n\n').listed, 'Item · Price');
          expect(glance(bare).listed, isNull);
          expect(
            glance('Groceries\n|  |  |\n| --- | --- |\n|  |  |').listed,
            isNull,
          );
          expect(glance('Groceries\n$bare').carded, 'Item · Price');
          expect(glance('Groceries\n$bare').result, isNull);
        },
      );

      test('words before the table stay the line', () {
        expect(glance('Groceries\nFor Friday\n$table').listed, 'For Friday');
        expect(glance('Groceries\n\n- milk\n$table').listed, 'milk');
      });
    });

    test("a list's marker and a task's box stay out of the line, and an "
        'empty item gives way to the next line', () {
      String? listed(String body) => NoteGlance.of(note(body), null).listed;
      expect(listed('Shop\n- milk'), 'milk');
      expect(listed('Shop\n  * milk'), 'milk');
      expect(listed('Shop\n+ milk'), 'milk');
      expect(listed('Shop\n1. Draft'), 'Draft');
      expect(listed('Shop\n2) Draft'), 'Draft');
      expect(listed('Shop\n- [ ] Book flights'), 'Book flights');
      expect(listed('Shop\n- [x] Pack bags'), 'Pack bags');
      expect(listed('Shop\n◦ milk'), 'milk');
      expect(listed('Shop\n- \n- [ ] \n- eggs'), 'eggs');
      expect(listed('Shop\n-5 apples'), '-5 apples', reason: 'not a marker');
      expect(listed('Shop\n1.5 kg'), '1.5 kg', reason: 'not a marker');
    });

    test("a code block's fence stays out of the line, and its code is "
        'shown as written, working nothing out (KAP-739)', () {
      final engine = CalcEngine(ratesPerUsd: const {});
      NoteGlance glance(String body) => NoteGlance.of(note(body), engine);
      expect(
        glance('Snippets\n```\nfinal tea = 2;\n```').listed,
        'final tea = 2;',
      );
      expect(glance('Snippets\n~~~ js\nlet x = 1\n~~~').listed, 'let x = 1');
      final sum = glance('Snippets\n```\n2 + 3\n```');
      expect(sum.listed, '2 + 3');
      expect(sum.carded, '2 + 3');
      expect(sum.result, isNull);
      expect(glance('Snippets\n```\n```\nAfter').listed, 'After');
      expect(glance('Snippets\n```\n```\n2 + 3').result, '5');
    });

    test('a money sum reads in its currency, and again once the rates '
        'arrive (KAP-548)', () {
      final budget = note('Lisbon budget\n180 EUR + 232 EUR');
      expect(
        NoteGlance.of(budget, CalcEngine(ratesPerUsd: const {})).result,
        '412',
        reason: 'without rates a currency code is only a word',
      );
      final withRates = CalcEngine(ratesPerUsd: const {'EUR': 0.86});
      expect(NoteGlance.of(budget, withRates).result, '412.00 EUR');
    });

    test('a card gives the answer alone only for a line that works one '
        'out, and keeps a stated value as written (KAP-550)', () {
      final engine = CalcEngine(ratesPerUsd: const {'EUR': 0.86});
      String? carded(String line) =>
          NoteGlance.of(note('Note\n$line'), engine).carded;
      for (final (line, shown) in const [
        ('180 EUR + 232 EUR', '412.00 EUR'),
        ('100 USD in EUR', '86.00 EUR'),
        ('20% of 50', '10'),
        ('sqrt(16)', '4'),
        ('Coffee: 2 * 4.50', '9.00'),
        ('2 x 3 widgets', '6'),
        ('2 apples', '2 apples'),
        ('rent = 1200', 'rent = 1200'),
        ('3 days', '3 days'),
        ('Today', 'Today'),
        ('50%', '50%'),
        ('412.00 EUR', '412.00 EUR'),
        ('Coffee \$4.50', 'Coffee \$4.50'),
        ('-5', '-5'),
      ]) {
        expect(carded(line), shown, reason: line);
      }
      final budget = NoteGlance.of(
        note('Lisbon budget\n180 EUR + 232 EUR'),
        engine,
      );
      expect(
        budget.listed,
        '180 EUR + 232 EUR = 412.00 EUR',
        reason: 'a row keeps the line and its answer',
      );
    });

    test('a row gives a line its answer only when the line works one out, '
        'and says a stated value once (KAP-550)', () {
      final engine = CalcEngine(ratesPerUsd: const {'EUR': 0.86});
      String? listed(String line) =>
          NoteGlance.of(note('Note\n$line'), engine).listed;
      for (final (line, shown) in const [
        ('180 EUR + 232 EUR', '180 EUR + 232 EUR = 412.00 EUR'),
        ('100 USD in EUR', '100 USD in EUR = 86.00 EUR'),
        ('x = 2 + 3', 'x = 5'),
        ('Coffee: 2 * 4.50', 'Coffee: 2 * 4.50 = 9.00'),
        ('Coffee: 12.40', 'Coffee: 12.40'),
        ('2 apples', '2 apples'),
        ('rent = 1200', 'rent = 1200'),
        ('3 days', '3 days'),
        ('Today', 'Today'),
        ('50%', '50%'),
        ('412.00 EUR', '412.00 EUR'),
        ('Pack the bags', 'Pack the bags'),
      ]) {
        expect(listed(line), shown, reason: line);
      }
    });

    test('every task line counts, ☐ and ☑ with markdown boxes, and a bare '
        'box counts as none', () {
      final glance = NoteGlance.of(
        note(
          'Launch\n☐ Write notes\n- [x] Ship it\n* [ ] Tell Nadia\n'
          '+ [X] Tag it\n☑ Book the room\n- [ ]\n☐ ',
        ),
        null,
      );
      expect((glance.done, glance.boxes), (3, 5));
      expect(glance.line, 'Write notes');
    });

    for (final (box, done) in [
      ('- [ ]', false),
      ('- [x]', true),
      ('* [ ]', false),
      ('+ [X]', true),
    ]) {
      test('a preview drops the "$box" box', () {
        final glance = NoteGlance.of(
          note('Renewal notes\n$box Send the renewal scope'),
          null,
        );
        expect(glance.line, 'Send the renewal scope');
        expect((glance.done, glance.boxes), (done ? 1 : 0, 1));
      });
    }

    testWidgets('a card with markdown tasks carries the ring', (tester) async {
      await pumpCard(
        tester,
        note(
          'Renewal notes\nFor the call with Acme on Friday.\n'
          '- [ ] Send the renewal scope\n- [ ] Read the signed contract',
        ),
      );
      final pie = tester.widget<ChecklistPie>(find.byType(ChecklistPie));
      expect((pie.done, pie.total), (0, 2));
      expect(find.text('For the call with Acme on Friday.'), findsOneWidget);
    });

    testWidgets('a desktop row carries markdown tasks as a 12 px pie before '
        'its date, "0 of 2 done" in its tooltip, and its first line alone '
        'under the title with previews on', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      await pumpRow(
        tester,
        note('Renewal notes\n- [ ] Send the renewal scope\n- [ ] Read it'),
      );
      final pie = find.byType(ChecklistPie);
      final ring = tester.widget<ChecklistPie>(pie);
      expect((ring.done, ring.total), (0, 2));
      expect(tester.getSize(pie), const Size(12, 12));
      expect(find.byTooltip('0 of 2 done'), findsOneWidget);
      expect(
        tester.getCenter(pie).dy,
        closeTo(tester.getCenter(find.text('11:15')).dy, 1),
      );
      expect(
        tester.getRect(pie).right,
        lessThan(tester.getRect(find.text('11:15')).left),
      );
      expect(find.text('Send the renewal scope'), findsNothing);
      await pumpRow(
        tester,
        note('Renewal notes\n- [ ] Send the renewal scope\n- [ ] Read it'),
        previews: true,
      );
      expect(find.text('Send the renewal scope'), findsOneWidget);
      expect(find.textContaining('done'), findsNothing);
    });

    testWidgets("a phone row shows markdown tasks as it shows ☐ ones", (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      Future<(int, int, String)> holds(String body) async {
        await pumpRow(tester, note(body), touch: true);
        final hold = find.byKey(const ValueKey('note-row-holds'));
        final pie = tester.widget<ChecklistPie>(
          find.descendant(of: hold, matching: find.byType(ChecklistPie)),
        );
        expect(
          find.descendant(of: hold, matching: find.text('1 of 2')),
          findsOneWidget,
        );
        return (
          pie.done,
          pie.total,
          [
            for (final text in tester.widgetList<RichText>(
              find.byType(RichText),
            ))
              text.text.toPlainText(),
          ].join(' | '),
        );
      }

      expect(
        await holds('Renewal notes\n- [ ] Send the scope\n- [x] Read it'),
        await holds('Renewal notes\n☐ Send the scope\n☑ Read it'),
      );
      expect(
        await holds('Renewal notes\n- [ ] Send the scope\n- [x] Read it'),
        (1, 2, 'Renewal notes | 11:15 | Send the scope | 1 of 2'),
      );
    });
  });

  group("a phone's pinned card (2MF7-0)", () {
    Future<void> pumpPhoneCard(WidgetTester tester, Note note) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Material(
            child: TagMarks(
              marksOf: (_) => const [travel, money],
              child: Center(
                child: Builder(
                  builder: (context) => SizedBox(
                    width: 158,
                    height: PhoneCardFace.height(context),
                    child: PhoneCardFace(
                      note: note,
                      glance: NoteGlance.of(note, null),
                      date: '2 Nov',
                      selected: false,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('is 100 tall on the card fill with its edge: the title 16/20 '
        'at 16, 16, the money line as written in T2, and the tags as dots '
        'alone', (tester) async {
      await pumpPhoneCard(tester, note('Lisbon budget\n412.00 EUR'));
      final face = find.byType(PhoneCardFace);
      final box = tester.getRect(face);
      expect(box.height, 100);
      final decoration =
          tester
                  .widget<Container>(
                    find
                        .descendant(of: face, matching: find.byType(Container))
                        .first,
                  )
                  .decoration!
              as BoxDecoration;
      expect(decoration.color, palette.cardBackground);
      expect(decoration.boxShadow, listCardEdge(palette));

      final title = find.text('Lisbon budget');
      expect(tester.getTopLeft(title) - box.topLeft, const Offset(16, 16));
      expect(styleOf(tester, 'Lisbon budget').fontSize, 16);
      expect(styleOf(tester, 'Lisbon budget').height, 20 / 16);
      final money = styleOf(tester, '412.00 EUR');
      expect(money.fontSize, 13);
      expect(money.color, palette.textSecondary);
      expect(tester.getTopLeft(find.text('412.00 EUR')).dy - box.top, 38);
      expect(tester.getTopLeft(find.text('2 Nov')).dy - box.top, 70);

      expect(find.text('Travel'), findsNothing, reason: 'no tag name');
      final dots = tester
          .widgetList<TagDot>(find.byType(TagDot))
          .map((dot) => dot.size);
      expect(dots, [6, 6]);
    });
  });

  testWidgets("a phone's drawing row rounds its picture by 6 and sets its "
      'date in tabular figures (20AF-0)', (tester) async {
    final drawing = note('Shelf plan');
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Material(
          child: PhoneDrawingRowFace(
            note: drawing,
            date: 'Today, 9:41',
            selected: false,
            hovering: false,
          ),
        ),
      ),
    );
    final picture =
        tester
                .widget<Container>(
                  find.byKey(const ValueKey('phone-drawing-thumbnail')),
                )
                .decoration!
            as BoxDecoration;
    expect(picture.borderRadius, BorderRadius.circular(6));
    expect(
      styleOf(tester, 'Today, 9:41').fontFeatures,
      contains(const FontFeature.tabularFigures()),
    );
  });
}
