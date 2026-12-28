import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/recaps/recap_digest.dart';
import 'package:kapy_notes/recaps/recap_period.dart';
import 'package:kapy_notes/ui/notes_list.dart';
import 'package:kapy_notes/ui/sidebar_days.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

Future<CalcPalette> _pump(
  WidgetTester tester,
  Widget child, {
  bool dark = true,
  double scale = 1,
}) async {
  final theme = dark ? KapyTheme.dark() : KapyTheme.light();
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(width: 264, child: child),
        ),
      ),
    ),
  );
  return theme.extension<CalcPalette>()!;
}

/// The desk a test lays out on: a Mac with its pointer, or an iPad.
void _on(TargetPlatform platform) {
  AppPlatform.debugTargetPlatformOverride = platform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
}

Future<TestGesture> _hover(WidgetTester tester, Finder finder) async {
  final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await mouse.addPointer(location: Offset.zero);
  addTearDown(mouse.removePointer);
  await mouse.moveTo(tester.getCenter(finder));
  await tester.pump();
  return mouse;
}

Color? _fill(WidgetTester tester, Finder of) =>
    (tester
                .widget<Container>(
                  find
                      .descendant(of: of, matching: find.byType(Container))
                      .first,
                )
                .decoration
            as BoxDecoration?)
        ?.color;

final _medium = chromeStyle(
  size: 12,
  line: 16,
  weight: AppWeight.medium,
  color: const Color(0xFF000000),
).fontVariations;

void main() {
  setUpAll(loadTestFonts);

  group('a folded week, month or year on the notes list (KAP-1008)', () {
    final november = RecapPeriod.containing(
      DateTime(2026, 11, 1),
      RecapKind.month,
      firstWeekday: DateTime.monday,
    );
    const counts = RecapCounts(notes: 14, tasksDone: 9);

    testWidgets('folded, is one 30 row with the arrow right, its name, the '
        "open day's number and its count, and opens on a click", (
      tester,
    ) async {
      _on(TargetPlatform.macOS);
      final semantics = tester.ensureSemantics();
      var toggled = 0;
      final palette = await _pump(
        tester,
        PeriodFoldRow(
          period: november,
          counts: counts,
          open: false,
          openDay: DateTime(2026, 11, 12),
          thisYear: 2026,
          onToggle: () => toggled++,
          icon: const SizedBox.square(key: ValueKey('icon'), dimension: 14),
        ),
      );
      final row = find.byType(PeriodFoldRow);
      expect(tester.getSize(row).height, 30);
      expect(find.text('November'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('period-count'))).data,
        '14',
      );
      final arrow = tester.widget<KapyIcon>(find.byType(KapyIcon));
      expect(arrow.icon, KapyIcons.chevronRightRounded);
      expect(arrow.size, 14);
      final day = find.byKey(const ValueKey('period-open-day'));
      expect(
        (tester.widget<Container>(day).decoration! as ShapeDecoration).color,
        palette.desk.control,
      );
      expect(
        find.descendant(of: day, matching: find.text('12')),
        findsOneWidget,
      );
      // The name on the rows' names, after the 16 mark slot; the count at
      // the row's end, the recap mark before it.
      expect(tester.getRect(find.text('November')).left, 8 + 16 + 8);
      expect(
        tester.getRect(find.byKey(const ValueKey('period-count'))).right,
        264 - 8,
      );
      expect(
        tester.getRect(find.byKey(const ValueKey('icon'))).right,
        lessThan(
          tester.getRect(find.byKey(const ValueKey('period-count'))).left,
        ),
      );
      expect(
        tester.widget<Tooltip>(find.byType(Tooltip)).message,
        '14 notes · 9 tasks done',
      );
      expect(
        tester.getSemantics(row),
        isSemantics(
          label: 'November, 14 notes, 9 tasks done, has the open day, folded',
          hint: 'Opens it.',
          isButton: true,
          hasTapAction: true,
        ),
      );
      await tester.tap(row);
      expect(toggled, 1);
      semantics.dispose();
    });

    testWidgets('open, the arrow turns down; a month of an earlier year names '
        'its year, and a year its number', (tester) async {
      _on(TargetPlatform.macOS);
      await _pump(
        tester,
        Column(
          children: [
            PeriodFoldRow(
              period: RecapPeriod.containing(
                DateTime(2025),
                RecapKind.year,
                firstWeekday: DateTime.monday,
              ),
              counts: const RecapCounts(notes: 126, voiceNotes: 2),
              open: true,
              thisYear: 2026,
              onToggle: () {},
            ),
            PeriodFoldRow(
              period: RecapPeriod.containing(
                DateTime(2025, 3),
                RecapKind.month,
                firstWeekday: DateTime.monday,
              ),
              counts: const RecapCounts(notes: 3),
              open: false,
              thisYear: 2026,
              onToggle: () {},
            ),
          ],
        ),
      );
      expect(find.text('2025'), findsOneWidget);
      expect(find.text('126'), findsOneWidget);
      expect(find.text('March 2025'), findsOneWidget);
      expect(
        tester.widgetList<KapyIcon>(find.byType(KapyIcon)).map((i) => i.icon),
        [KapyIcons.chevronDownRounded, KapyIcons.chevronRightRounded],
      );
    });

    testWidgets("a folded week says the days it holds, which its own title "
        'gives it', (tester) async {
      _on(TargetPlatform.macOS);
      await _pump(
        tester,
        PeriodFoldRow(
          period: RecapPeriod.containing(
            DateTime(2026, 12, 7),
            RecapKind.week,
            firstWeekday: DateTime.monday,
          ),
          title: 'Mon 7 – Wed 9',
          counts: const RecapCounts(notes: 13),
          open: false,
          thisYear: 2026,
          onToggle: () {},
        ),
      );
      expect(find.text('Mon 7 – Wed 9'), findsOneWidget);
      expect(find.text('13'), findsOneWidget);
    });

    testWidgets('the pointer fills it with the hover grey and shows a hand', (
      tester,
    ) async {
      _on(TargetPlatform.macOS);
      final palette = await _pump(
        tester,
        PeriodFoldRow(
          period: november,
          counts: counts,
          open: false,
          thisYear: 2026,
          onToggle: () {},
        ),
      );
      final row = find.byType(PeriodFoldRow);
      expect(_fill(tester, row), isNull);
      await _hover(tester, row);
      expect(_fill(tester, row), palette.desk.hover);
      expect(
        RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
        SystemMouseCursors.click,
      );
    });

    testWidgets('open or folded, the name, the icon and the arrow stay where '
        'they are', (tester) async {
      _on(TargetPlatform.macOS);
      Future<Map<String, Rect>> place({required bool open}) async {
        await _pump(
          tester,
          PeriodFoldRow(
            period: november,
            counts: counts,
            open: open,
            thisYear: 2026,
            onToggle: () {},
            icon: const SizedBox.square(key: ValueKey('icon'), dimension: 14),
          ),
        );
        return {
          'name': tester.getRect(find.text('November')),
          'icon': tester.getRect(find.byKey(const ValueKey('icon'))),
          'arrow': tester.getRect(find.byType(KapyIcon)),
        };
      }

      final folded = await place(open: false);
      final open = await place(open: true);
      for (final part in ['name', 'icon', 'arrow']) {
        expect(open[part], folded[part], reason: part);
      }
    });

    testWidgets('on a tablet the row is 44 with a 16 arrow and 15 names, and '
        'grows with the text', (tester) async {
      _on(TargetPlatform.iOS);
      await _pump(
        tester,
        PeriodFoldRow(
          period: november,
          counts: counts,
          open: false,
          thisYear: 2026,
          onToggle: () {},
        ),
      );
      expect(tester.getSize(find.byType(PeriodFoldRow)).height, 44);
      expect(tester.widget<KapyIcon>(find.byType(KapyIcon)).size, 16);
      expect(tester.widget<Text>(find.text('November')).style!.fontSize, 15);
      await _pump(
        tester,
        PeriodFoldRow(
          period: november,
          counts: counts,
          open: false,
          thisYear: 2026,
          onToggle: () {},
        ),
        scale: 1.4,
      );
      expect(
        tester.getSize(find.byType(PeriodFoldRow)).height,
        greaterThanOrEqualTo(44 * 1.4),
      );
    });
  });

  group('a heading on the notes list (KAP-1008)', () {
    TextStyle style(WidgetTester tester, String label) =>
        tester.widget<Text>(find.text(label)).style!;

    testWidgets('a day is 12/16 regular in the tertiary grey; today and the '
        "open day in the secondary grey, medium; a section's medium", (
      tester,
    ) async {
      _on(TargetPlatform.macOS);
      final palette = await _pump(
        tester,
        const Column(
          children: [
            NotesGroupHeading(label: 'Yesterday'),
            NotesGroupHeading(label: 'Today', strong: true),
            NotesGroupHeading(label: 'Earlier this week', section: true),
          ],
        ),
      );
      final day = style(tester, 'Yesterday');
      expect((day.fontSize, day.height! * day.fontSize!), (12, 16));
      expect(day.color, palette.textTertiary);
      expect(
        day.fontVariations,
        chromeStyle(
          size: 12,
          line: 16,
          weight: AppWeight.regular,
          color: palette.textTertiary,
        ).fontVariations,
      );
      final today = style(tester, 'Today');
      expect(today.color, palette.textSecondary);
      expect(today.fontVariations, _medium);
      final section = style(tester, 'Earlier this week');
      expect(section.color, palette.textTertiary);
      expect(section.fontVariations, _medium);
      for (final label in ['Yesterday', 'Today', 'Earlier this week']) {
        expect(
          tester.getSize(find.widgetWithText(NotesGroupHeading, label)).height,
          24,
        );
        // On the rows' marks, 8 in.
        expect(tester.getRect(find.text(label)).left, 8, reason: label);
      }
    });

    testWidgets("a section's recap mark sits at its end, on the rows' counts", (
      tester,
    ) async {
      _on(TargetPlatform.macOS);
      await _pump(
        tester,
        const NotesGroupHeading(
          label: 'Earlier this year',
          section: true,
          trailing: SizedBox.square(key: ValueKey('recap'), dimension: 14),
        ),
      );
      expect(
        tester.getRect(find.byKey(const ValueKey('recap'))).right,
        264 - 8,
      );
    });

    testWidgets("a day heading is words: no hand and no fill under the "
        'pointer, and a reader hears a heading with its date and count, '
        'not a button (KAP-1048)', (tester) async {
      _on(TargetPlatform.macOS);
      final semantics = tester.ensureSemantics();
      await _pump(
        tester,
        const Column(
          children: [
            NotesGroupHeading(
              label: 'Mon 7',
              spoken: 'Monday, 7 December, 2 notes',
            ),
            NotesGroupHeading(label: 'Pinned'),
          ],
        ),
      );
      final day = find.widgetWithText(NotesGroupHeading, 'Mon 7');
      expect(_fill(tester, day), isNull);
      await _hover(tester, day);
      expect(_fill(tester, day), isNull);
      expect(
        RendererBinding.instance.mouseTracker.debugDeviceActiveCursor(1),
        SystemMouseCursors.basic,
      );
      expect(
        find.descendant(of: day, matching: find.byType(GestureDetector)),
        findsNothing,
      );
      expect(
        tester.getSemantics(day),
        isSemantics(
          label: 'Monday, 7 December, 2 notes',
          isHeader: true,
          isButton: false,
          hasTapAction: false,
          hint: '',
        ),
      );
      expect(
        tester.getSemantics(find.text('Pinned')),
        isSemantics(label: 'Pinned', isHeader: true),
      );
      semantics.dispose();
    });

    testWidgets("a tablet's heading is 13/18 and 28 tall", (tester) async {
      _on(TargetPlatform.iOS);
      await _pump(tester, const NotesGroupHeading(label: 'Yesterday'));
      final day = style(tester, 'Yesterday');
      expect((day.fontSize, day.height! * day.fontSize!), (13, 18));
      expect(tester.getSize(find.byType(NotesGroupHeading)).height, 28);
    });
  });
}
