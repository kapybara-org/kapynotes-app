import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/recaps/recap_digest.dart';
import 'package:kapy_notes/recaps/recap_period.dart';
import 'package:kapy_notes/recaps/recap_timeline.dart';
import 'package:kapy_notes/ui/focus_ring.dart';
import 'package:kapy_notes/ui/sidebar_days.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

Future<CalcPalette> _pump(
  WidgetTester tester,
  Widget child, {
  bool dark = true,
  bool increaseContrast = false,
  double scale = 1,
}) async {
  final theme = dark
      ? KapyTheme.dark(increaseContrast: increaseContrast)
      : KapyTheme.light(increaseContrast: increaseContrast);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: FocusRing(child: child!),
      ),
      home: Scaffold(
        body: Align(alignment: Alignment.topLeft, child: child),
      ),
    ),
  );
  return theme.extension<CalcPalette>()!;
}

BoxDecoration _face(WidgetTester tester) =>
    tester
            .widget<Container>(
              find
                  .descendant(
                    of: find.byType(SidebarDateBlock),
                    matching: find.byType(Container),
                  )
                  .first,
            )
            .decoration!
        as BoxDecoration;

void main() {
  setUpAll(loadTestFonts);

  group('a day’s date', () {
    final saturday = DateTime(2026, 12, 5);

    testWidgets('says the weekday over the number, and Today in bold for '
        'today', (tester) async {
      await _pump(
        tester,
        Column(
          children: [
            SidebarDateBlock(
              day: saturday,
              today: false,
              withMonth: false,
              open: false,
              notes: 3,
            ),
            SidebarDateBlock(
              day: DateTime(2026, 12, 6),
              today: true,
              withMonth: false,
              open: false,
              notes: 1,
            ),
          ],
        ),
      );
      expect(find.text('Sat'), findsOneWidget);
      expect(find.text('5'), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      expect(
        tester.widget<Text>(find.text('Today')).style!.fontVariations,
        contains(const FontVariation('wght', AppWeight.semibold)),
      );
      expect(find.text('Dec'), findsNothing);
    });

    testWidgets('names the month under a day of this week from last month', (
      tester,
    ) async {
      await _pump(
        tester,
        SidebarDateBlock(
          day: DateTime(2026, 12, 31),
          today: false,
          withMonth: true,
          open: false,
          notes: 1,
        ),
      );
      expect(find.text('Dec'), findsOneWidget);
      expect(
        tester.getSize(find.byType(SidebarDateBlock)).height,
        SidebarDateBlock.heightOf(
          tester.element(find.byType(SidebarDateBlock)),
          withMonth: true,
        ),
      );
    });

    for (final dark in [true, false]) {
      for (final increaseContrast in [false, true]) {
        testWidgets('the open day is outlined in the day outline, '
            '${dark ? 'dark' : 'light'}'
            '${increaseContrast ? ', more contrast' : ''}', (tester) async {
          final palette = await _pump(
            tester,
            SidebarDateBlock(
              day: saturday,
              today: false,
              withMonth: false,
              open: true,
              notes: 3,
            ),
            dark: dark,
            increaseContrast: increaseContrast,
          );
          final border = _face(tester).border! as Border;
          expect(border.top.color, palette.dayOutline);
          expect(border.top.width, increaseContrast ? 1.5 : 1);
          expect(_face(tester).borderRadius, BorderRadius.circular(8));
          if (!increaseContrast) {
            // The accent itself in dark; in light the accent deepened to
            // 3:1 on every surface, about the board's #D0662A.
            double ratio(Color a, Color b) {
              final (x, y) = (a.computeLuminance(), b.computeLuminance());
              return ((x > y ? x : y) + 0.05) / ((x > y ? y : x) + 0.05);
            }

            if (dark) {
              expect(palette.dayOutline, palette.accent);
            } else {
              expect(palette.dayOutline, const Color(0xFFCF6529));
              for (final ground in [
                palette.sidebarBackground,
                palette.cardBackground,
                palette.selectedBackground,
              ]) {
                expect(ratio(palette.dayOutline, ground), greaterThan(3));
              }
            }
          }
        });
      }
    }

    testWidgets('a day not open has no outline, and fills under the pointer', (
      tester,
    ) async {
      final palette = await _pump(
        tester,
        SidebarDateBlock(
          day: saturday,
          today: false,
          withMonth: false,
          open: false,
          notes: 3,
          onTap: () {},
        ),
      );
      expect(_face(tester).border, isNull);
      expect(_face(tester).color, isNull);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.byType(SidebarDateBlock)));
      await tester.pump();
      expect(_face(tester).color, palette.dayHover);
      expect(_face(tester).border, isNull);
    });

    testWidgets('a click or Enter picks the day, and keyboard focus draws '
        'its own ring off the edge', (tester) async {
      var picked = 0;
      await _pump(
        tester,
        SidebarDateBlock(
          day: saturday,
          today: false,
          withMonth: false,
          open: true,
          notes: 3,
          onTap: () => picked++,
        ),
      );
      await tester.tap(find.byType(SidebarDateBlock));
      expect(picked, 1);
      CustomPaint ring() => tester.widget<CustomPaint>(
        find
            .descendant(
              of: find.byType(SidebarDateBlock),
              matching: find.byType(CustomPaint),
            )
            .first,
      );
      expect(ring().foregroundPainter, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(ring().foregroundPainter, isNotNull);
      expect(
        Focus.of(tester.element(find.text('Sat'))).enclosingScope?.focusedChild,
        isA<NoRingFocusNode>(),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(picked, 2);
    });

    testWidgets('a screen reader hears the day, that it is selected and its '
        'notes, and that it shows them', (tester) async {
      final semantics = tester.ensureSemantics();
      await _pump(
        tester,
        SidebarDateBlock(
          day: saturday,
          today: false,
          withMonth: false,
          open: true,
          notes: 3,
          onTap: () {},
        ),
      );
      expect(
        tester.getSemantics(find.byType(SidebarDateBlock)),
        isSemantics(
          label: 'Saturday, 5 December, selected day, 3 notes',
          hint: "Shows this day's notes.",
          isButton: true,
          isSelected: true,
          hasTapAction: true,
        ),
      );
      semantics.dispose();
    });

    testWidgets('the column is 44 wide, and 58 at 130% text', (tester) async {
      await _pump(
        tester,
        SidebarDateBlock(
          day: saturday,
          today: false,
          withMonth: false,
          open: false,
          notes: 1,
        ),
        scale: 1.3,
      );
      expect(tester.getSize(find.byType(SidebarDateBlock)).width, 58);
      await _pump(
        tester,
        SidebarDateBlock(
          day: saturday,
          today: false,
          withMonth: false,
          open: false,
          notes: 1,
        ),
      );
      expect(tester.getSize(find.byType(SidebarDateBlock)).width, 44);
    });
  });

  group('a day’s date over its card, on one line', () {
    SidebarDateBlock line({
      required DateTime day,
      bool today = false,
      bool withMonth = false,
      bool open = false,
      VoidCallback? onTap,
    }) => SidebarDateBlock(
      day: day,
      today: today,
      withMonth: withMonth,
      open: open,
      notes: 3,
      line: true,
      onTap: onTap,
    );

    Rect rect(WidgetTester tester, String text) =>
        tester.getRect(find.text(text));

    testWidgets('reads the weekday, the number and the month left to right on '
        'one baseline', (tester) async {
      await _pump(tester, line(day: DateTime(2026, 12, 31), withMonth: true));
      final weekday = rect(tester, 'Thu');
      final number = rect(tester, '31');
      final month = rect(tester, 'Dec');
      expect(number.left - weekday.right, 6);
      expect(month.left - number.right, 6);
      final baseline = tester.getSize(find.byType(SidebarDateBlock)).height;
      expect(baseline, lessThan(32), reason: 'one line, not a column');
      expect(weekday.bottom, closeTo(month.bottom, 0.5));
      expect(
        tester.getSize(find.byType(SidebarDateBlock)).width,
        greaterThan(SidebarDateBlock.widthOf(tester.element(find.text('31')))),
      );
    });

    testWidgets('keeps Today in bold, the open day\'s outline, the hover fill '
        'and what a screen reader hears', (tester) async {
      final semantics = tester.ensureSemantics();
      final palette = await _pump(
        tester,
        line(day: DateTime(2026, 12, 6), today: true, open: true, onTap: () {}),
      );
      expect(
        tester.widget<Text>(find.text('Today')).style!.fontVariations,
        contains(const FontVariation('wght', AppWeight.semibold)),
      );
      expect((_face(tester).border! as Border).top.color, palette.dayOutline);
      expect(
        tester.getSemantics(find.byType(SidebarDateBlock)),
        isSemantics(
          label: 'Today, Sunday, 6 December, selected day, 3 notes',
          hint: "Shows this day's notes.",
          isButton: true,
          isSelected: true,
          hasTapAction: true,
        ),
      );
      semantics.dispose();

      await _pump(tester, line(day: DateTime(2026, 12, 5), onTap: () {}));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(find.byType(SidebarDateBlock)));
      await tester.pump();
      expect(_face(tester).color, palette.dayHover);
    });

    testWidgets('picks its day on a click, as the column does', (tester) async {
      var picked = 0;
      await _pump(
        tester,
        line(day: DateTime(2026, 12, 5), onTap: () => picked++),
      );
      await tester.tap(find.text('5'));
      expect(picked, 1);
    });
  });

  group('an earlier month or year', () {
    final november = RecapPeriod.containing(
      DateTime(2026, 11, 1),
      RecapKind.month,
      firstWeekday: DateTime.monday,
    );
    const counts = RecapCounts(notes: 14, tasksDone: 9);

    testWidgets('folded, is a card with its counts that opens on a click, '
        'outlined while it holds the open day', (tester) async {
      final semantics = tester.ensureSemantics();
      var toggled = 0;
      final palette = await _pump(
        tester,
        SizedBox(
          width: 300,
          child: SidebarPeriodRow(
            period: november,
            counts: counts,
            open: false,
            holdsOpenDay: true,
            thisYear: 2026,
            onToggle: () => toggled++,
          ),
        ),
      );
      expect(find.text('November'), findsOneWidget);
      expect(find.text('14 notes · 9 tasks done'), findsOneWidget);
      final card = tester.widget<Container>(
        find
            .descendant(
              of: find.byType(SidebarPeriodRow),
              matching: find.byType(Container),
            )
            .first,
      );
      final box = card.decoration! as BoxDecoration;
      expect((box.border! as Border).top.color, palette.dayOutline);
      expect(box.borderRadius, BorderRadius.circular(AppRadii.card));
      expect(tester.getSize(find.byType(SidebarPeriodRow)).height, 44);
      expect(
        tester.getSemantics(find.byType(SidebarPeriodRow)),
        isSemantics(
          label: 'November, 14 notes, 9 tasks done, has the open day, folded',
          hint: 'Opens it.',
          isButton: true,
          hasTapAction: true,
        ),
      );
      await tester.tap(find.byType(SidebarPeriodRow));
      expect(toggled, 1);
      semantics.dispose();
    });

    testWidgets("open, is a header with the year's count; a month of an "
        'earlier year names its year', (tester) async {
      final year = RecapPeriod.containing(
        DateTime(2025),
        RecapKind.year,
        firstWeekday: DateTime.monday,
      );
      final march = RecapPeriod.containing(
        DateTime(2025, 3),
        RecapKind.month,
        firstWeekday: DateTime.monday,
      );
      await _pump(
        tester,
        SizedBox(
          width: 300,
          child: Column(
            children: [
              SidebarPeriodRow(
                period: year,
                counts: const RecapCounts(notes: 126, voiceNotes: 2),
                open: true,
                holdsOpenDay: false,
                thisYear: 2026,
                onToggle: () {},
              ),
              SidebarPeriodRow(
                period: march,
                counts: const RecapCounts(notes: 3),
                open: true,
                holdsOpenDay: false,
                thisYear: 2026,
                onToggle: () {},
              ),
            ],
          ),
        ),
      );
      expect(find.text('2025'), findsOneWidget);
      expect(find.text('126 notes'), findsOneWidget);
      expect(find.text('March 2025'), findsOneWidget);
      expect(find.text('3 notes'), findsNothing);
    });

    testWidgets('a section label names this week, a month, a year or the '
        'earlier years', (tester) async {
      await _pump(
        tester,
        const SizedBox(
          width: 300,
          child: Column(
            children: [
              SidebarSectionLabel(row: RecapSectionRow.thisWeek()),
              SidebarSectionLabel(row: RecapSectionRow(null, null, null)),
            ],
          ),
        ),
      );
      expect(find.text('Earlier this week'), findsOneWidget);
      expect(find.text('Earlier years'), findsOneWidget);
    });
  });
}
