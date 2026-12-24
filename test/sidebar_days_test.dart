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

final _circleFinder = find.byKey(const ValueKey('day-date-circle'));

/// The circle round a date's number.
ShapeDecoration _circle(WidgetTester tester) =>
    tester.widget<Container>(_circleFinder).decoration! as ShapeDecoration;

double _ratio(Color a, Color b) {
  final (x, y) = (a.computeLuminance(), b.computeLuminance());
  return ((x > y ? x : y) + 0.05) / ((x > y ? y : x) + 0.05);
}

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
        testWidgets('the open day is its number in a filled accent circle, '
            'white on it at 4.5:1, with no outline, '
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
          expect(_circle(tester).color, palette.accentFill);
          expect(_circle(tester).shape, const StadiumBorder());
          expect(tester.getSize(_circleFinder), const Size(30, 30));
          final number = tester.widget<Text>(find.text('5')).style!.color!;
          expect(number, palette.onAccent);
          expect(_ratio(number, palette.accentFill), greaterThanOrEqualTo(4.5));
          expect(
            _ratio(palette.accentFill, palette.sidebarBackground),
            greaterThan(3),
          );
          expect(
            find.descendant(
              of: find.byType(SidebarDateBlock),
              matching: find.byWidgetPredicate(
                (widget) =>
                    widget is Container &&
                    widget.decoration is BoxDecoration &&
                    (widget.decoration! as BoxDecoration).border != null,
              ),
            ),
            findsNothing,
          );
          if (!increaseContrast) {
            // The keyboard's ring: the accent itself in dark; in light the
            // accent deepened to 3:1 on every surface.
            double ratio(Color a, Color b) => _ratio(a, b);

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

    testWidgets('a day not open has no circle, and fills it under the '
        'pointer', (tester) async {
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
      expect(_circle(tester).color, isNull);
      expect(
        tester.widget<Text>(find.text('5')).style!.color,
        palette.textPrimary,
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      // The whole date takes the pointer, the weekday too.
      await mouse.moveTo(tester.getCenter(find.text('Sat')));
      await tester.pump();
      expect(_circle(tester).color, palette.dayHover);
    });

    testWidgets('a click or Enter picks the day, and keyboard focus rings '
        'the circle 2 px off its edge', (tester) async {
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
            .ancestor(of: _circleFinder, matching: find.byType(CustomPaint))
            .first,
      );
      expect(ring().foregroundPainter, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(ring().foregroundPainter, isNotNull);
      expect(
        tester.renderObject(
          find
              .ancestor(of: _circleFinder, matching: find.byType(CustomPaint))
              .first,
        ),
        paints
          ..rrect()
          ..rrect(
            rrect: RRect.fromRectAndRadius(
              const Rect.fromLTWH(-3, -3, 36, 36),
              const Radius.circular(18),
            ),
            strokeWidth: 2,
            style: PaintingStyle.stroke,
          ),
      );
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

    testWidgets('reads the weekday, the number and the month left to right as '
        "one label in the list's heading size, no larger than a note's title, "
        "on the rows' text edge", (tester) async {
      await _pump(tester, line(day: DateTime(2026, 12, 31), withMonth: true));
      final weekday = rect(tester, 'Thu');
      final number = rect(tester, '31');
      final month = rect(tester, 'Dec');
      expect(weekday.left, 0, reason: 'the list sets the edge');
      expect(number.left - weekday.right, 5);
      expect(month.left - number.right, 5);
      expect(tester.getSize(find.byType(SidebarDateBlock)).height, 20);
      for (final text in ['Thu', '31', 'Dec']) {
        final style = tester.widget<Text>(find.text(text)).style!;
        expect(style.fontSize, AppTypeScale.body, reason: text);
        expect(style.fontSize, lessThan(14), reason: text);
        expect(rect(tester, text).center.dy, 10, reason: text);
      }
    });

    testWidgets("marks today in the accent's ink and the open day's number in "
        'a small circle, as tall as any other day, with what a screen reader '
        'hears', (tester) async {
      final semantics = tester.ensureSemantics();
      final palette = await _pump(
        tester,
        line(day: DateTime(2026, 12, 6), today: true, open: true, onTap: () {}),
      );
      final today = tester.widget<Text>(find.text('Today')).style!;
      expect(today.color, palette.accentText);
      expect(
        today.fontVariations,
        contains(const FontVariation('wght', AppWeight.semibold)),
      );
      expect(_circle(tester).color, palette.accentFill);
      expect(
        tester.widget<Text>(find.text('6')).style!.color,
        palette.onAccent,
      );
      final circle = tester.getRect(_circleFinder);
      expect(circle.height, 20);
      expect(circle.width, greaterThanOrEqualTo(20));
      expect(circle.left - rect(tester, 'Today').right, 5);
      expect(tester.getSize(find.byType(SidebarDateBlock)).height, 20);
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

      await _pump(
        tester,
        line(day: DateTime(2026, 12, 7), today: true, onTap: () {}),
      );
      expect(
        tester.widget<Text>(find.text('7')).style!.color,
        palette.accentText,
        reason: "today's number is in the accent while another day is open",
      );
      expect(tester.widget<Container>(_circleFinder).decoration, isNull);

      await _pump(tester, line(day: DateTime(2026, 12, 5), onTap: () {}));
      expect(
        tester.widget<Text>(find.text('Sat')).style!.color,
        palette.textPrimary,
      );
      expect(tester.getSize(find.byType(SidebarDateBlock)).height, 20);
    });

    testWidgets('the pointer fills the whole label and the keyboard rings it, '
        'reaching past its words', (tester) async {
      final palette = await _pump(
        tester,
        line(day: DateTime(2026, 12, 5), onTap: () {}),
      );
      final label = find.descendant(
        of: find.byType(SidebarDateBlock),
        matching: find.byType(CustomPaint),
      );
      final size = tester.getSize(find.byType(SidebarDateBlock));
      expect(tester.renderObject(label.first), isNot(paints..rrect()));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.byType(SidebarDateBlock)));
      await tester.pump();
      expect(
        tester.renderObject(label.first),
        paints..rrect(
          rrect: RRect.fromRectAndRadius(
            Rect.fromLTRB(-6, 0, size.width + 6, 20),
            const Radius.circular(10),
          ),
          color: palette.dayHover,
        ),
      );
      await mouse.moveTo(const Offset(400, 400));
      await tester.pump();
      expect(tester.renderObject(label.first), isNot(paints..rrect()));
      await mouse.removePointer();
      await _pump(tester, line(day: DateTime(2026, 12, 5), onTap: () {}));
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(
        tester.renderObject(label.first),
        paints..rrect(
          rrect: RRect.fromRectAndRadius(
            Rect.fromLTRB(-9, -3, size.width + 9, 23),
            const Radius.circular(13),
          ),
          color: palette.dayOutline,
        ),
      );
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
        "with the open day's number in its circle while it holds that day", (
      tester,
    ) async {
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
            openDay: DateTime(2026, 11, 12),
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
      expect(box.border, isNull);
      expect(box.borderRadius, BorderRadius.circular(AppRadii.card));
      final day = find.byKey(const ValueKey('period-open-day'));
      expect(
        (tester.widget<Container>(day).decoration! as ShapeDecoration).color,
        palette.accentFill,
      );
      expect(
        find.descendant(of: day, matching: find.text('12')),
        findsOneWidget,
      );
      expect(
        tester.getRect(day).left - tester.getRect(find.text('November')).right,
        8,
      );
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
                thisYear: 2026,
                onToggle: () {},
              ),
              SidebarPeriodRow(
                period: march,
                counts: const RecapCounts(notes: 3),
                open: true,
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
        'earlier years, and never says Earlier in a month or year still '
        'going', (tester) async {
      final semantics = tester.ensureSemantics();
      final today = DateTime(2026, 12, 11);
      RecapSectionRow going(RecapKind kind) => RecapSectionRow(
        RecapPeriod.containing(today, kind, firstWeekday: 1),
        null,
        null,
      );
      await _pump(
        tester,
        SizedBox(
          width: 300,
          child: Column(
            children: [
              SidebarSectionLabel(row: going(RecapKind.month)),
              const SidebarSectionLabel(row: RecapSectionRow.thisWeek()),
              SidebarSectionLabel(row: going(RecapKind.year)),
              const SidebarSectionLabel(row: RecapSectionRow(null, null, null)),
            ],
          ),
        ),
      );
      for (final label in [
        'December 2026',
        'Earlier this week',
        'Earlier this year',
        'Earlier years',
      ]) {
        expect(find.text(label), findsOneWidget);
        expect(find.bySemanticsLabel(label), findsOneWidget, reason: label);
      }
      expect(find.textContaining('Earlier in'), findsNothing);
      semantics.dispose();
    });

    testWidgets('a card too narrow for all its counts drops whole clauses, '
        'never half a word', (tester) async {
      await _pump(
        tester,
        SizedBox(
          width: 220,
          child: SidebarPeriodRow(
            period: november,
            counts: counts,
            open: false,
            openDay: DateTime(2026, 11, 12),
            thisYear: 2026,
            onToggle: () {},
          ),
        ),
      );
      expect(find.text('14 notes'), findsOneWidget);
      expect(find.textContaining('tasks'), findsNothing);
      await _pump(
        tester,
        SizedBox(
          width: 340,
          child: SidebarPeriodRow(
            period: november,
            counts: counts,
            open: false,
            thisYear: 2026,
            onToggle: () {},
          ),
        ),
      );
      expect(find.text('14 notes · 9 tasks done'), findsOneWidget);
    });

    testWidgets('open or folded, the name, the icon and the chevron stay '
        'where they are', (tester) async {
      Future<Map<String, Rect>> place({required bool open}) async {
        await _pump(
          tester,
          SizedBox(
            width: 300,
            child: SidebarPeriodRow(
              period: november,
              counts: counts,
              open: open,
              thisYear: 2026,
              onToggle: () {},
              icon: const SizedBox.square(key: ValueKey('icon'), dimension: 24),
            ),
          ),
        );
        return {
          'name': tester.getRect(find.text('November')),
          'icon': tester.getRect(find.byKey(const ValueKey('icon'))),
          'chevron': tester.getRect(find.byType(KapyIcon)),
        };
      }

      final folded = await place(open: false);
      final open = await place(open: true);
      for (final part in ['name', 'icon', 'chevron']) {
        expect(open[part]!.left, folded[part]!.left, reason: part);
      }
      expect(folded['name']!.left, 16, reason: "on the rows' text edge");
    });

    testWidgets('a section label has no rule, starts 4 in and ends with its '
        "icon, the mark's edge on the cards' times", (tester) async {
      await _pump(
        tester,
        const SizedBox(
          width: 300,
          child: SidebarSectionLabel(
            row: RecapSectionRow.thisWeek(),
            icon: SizedBox.square(key: ValueKey('icon'), dimension: 24),
          ),
        ),
      );
      expect(tester.getRect(find.text('Earlier this week')).left, 4);
      final icon = tester.getRect(find.byKey(const ValueKey('icon')));
      // A 16 mark in the 24 target: its edge 16 in, as a row's time is.
      expect(300 - (icon.right - 4), 16);
      expect(tester.getSize(find.byType(SidebarSectionLabel)).height, 24);
      expect(
        find.descendant(
          of: find.byType(SidebarSectionLabel),
          matching: find.byType(ColoredBox),
        ),
        findsNothing,
      );
    });
  });
}
