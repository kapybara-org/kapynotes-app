import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/ui/reminders/reminder_notices.dart';
import 'package:kapy_notes/ui/reminders/task_time_row.dart';
import 'package:material_ui/material_ui.dart';

import '../kapy_icon_finder.dart';
import '../test_fonts.dart';

final today = DateTime(2025, 11, 19, 8);

Future<List<String>> pumpRow(
  WidgetTester tester, {
  TaskTime? time,
  DateTime? day,
  bool phone = true,
  bool dark = true,
  bool use24Hour = true,
  bool off = false,
  bool readOnly = false,
  double? width,
  VoidCallback? onShowInCalendar,
}) async {
  RegionTime.current.value = RegionTime(use24Hour: use24Hour);
  addTearDown(() => RegionTime.current.value = const RegionTime());
  final calls = <String>[];
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? KapyTheme.dark() : KapyTheme.light(),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width ?? (phone ? 352 : 260),
            child: TaskTimeRow(
              time: time,
              day: day,
              today: today,
              phone: phone,
              off: off,
              onTap: readOnly ? null : () => calls.add('open'),
              onClear: readOnly ? null : () => calls.add('clear'),
              onShowInCalendar: onShowInCalendar,
            ),
          ),
        ),
      ),
    ),
  );
  return calls;
}

void main() {
  for (final phone in [true, false]) {
    final where = phone ? 'phone' : 'desktop';
    testWidgets('When reads "Today at 15:00" with a bell and a ✕ ($where)', (
      tester,
    ) async {
      final calls = await pumpRow(
        tester,
        phone: phone,
        time: TaskTime(DateTime(2025, 11, 19), 900, alert: true),
      );
      expect(find.text('When'), findsOneWidget);
      expect(find.text('Today at 15:00'), findsOneWidget);
      expect(findKapyIcon(ReminderIcons.bell), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const ValueKey('task-time-row'))).height,
        phone ? 52 : 40,
      );
      await tester.tap(find.byKey(const ValueKey('task-time-clear')));
      expect(calls, ['clear']);
      await tester.tap(find.text('Today at 15:00'));
      expect(calls, ['clear', 'open']);
    });
  }

  testWidgets('the 12-hour clock and other days', (tester) async {
    await pumpRow(
      tester,
      use24Hour: false,
      time: TaskTime(DateTime(2025, 11, 19), 900, alert: true),
    );
    expect(find.text('Today at 3:00 PM'), findsOneWidget);
    await pumpRow(
      tester,
      time: TaskTime(DateTime(2025, 11, 20), 540, alert: true),
    );
    expect(find.text('Tomorrow at 9:00'), findsOneWidget);
    await pumpRow(
      tester,
      time: TaskTime(DateTime(2025, 11, 21), 600, alert: true),
    );
    expect(find.text('Fri 21 at 10:00'), findsOneWidget);
  });

  testWidgets('no time offers to add one', (tester) async {
    final calls = await pumpRow(tester);
    expect(find.text('Add a time'), findsOneWidget);
    expect(find.byKey(const ValueKey('task-time-clear')), findsNothing);
    expect(findKapyIcon(ReminderIcons.bell), findsNothing);
    await tester.tap(find.text('Add a time'));
    expect(calls, ['open']);
  });

  for (final dark in [true, false]) {
    testWidgets('the bell takes the accent (${dark ? 'dark' : 'light'})', (
      tester,
    ) async {
      await pumpRow(
        tester,
        dark: dark,
        time: TaskTime(DateTime(2025, 11, 19), 900, alert: true),
      );
      final palette = Theme.of(
        tester.element(find.byType(TaskTimeRow)),
      ).extension<CalcPalette>()!;
      expect(
        tester.widget<KapyIcon>(findKapyIcon(ReminderIcons.bell)).color,
        palette.accent,
      );
      expect(
        tester.widget<Text>(find.text('Today at 15:00')).style?.color,
        palette.textPrimary,
      );
      expect(
        tester.widget<Text>(find.text('When')).style?.color,
        palette.textSecondary,
      );
      final line =
          (tester
                          .widget<Container>(
                            find
                                .descendant(
                                  of: find.byKey(
                                    const ValueKey('task-time-row'),
                                  ),
                                  matching: find.byType(Container),
                                )
                                .first,
                          )
                          .decoration!
                      as BoxDecoration)
                  .border!
              as Border;
      expect(line.bottom.color, palette.pageBorder);
      expect(line.top, BorderSide.none);
    });
  }

  testWidgets('a time that does not remind has no bell', (tester) async {
    await pumpRow(
      tester,
      time: TaskTime(DateTime(2025, 11, 19), 900, alert: false),
    );
    expect(find.text('Today at 15:00'), findsOneWidget);
    expect(findKapyIcon(ReminderIcons.bell), findsNothing);
    expect(findKapyIcon(ReminderIcons.bellOff), findsNothing);
    expect(find.byKey(const ValueKey('task-time-clear')), findsOneWidget);
  });

  testWidgets("while this device can't remind the bell is crossed out", (
    tester,
  ) async {
    await pumpRow(
      tester,
      off: true,
      time: TaskTime(DateTime(2025, 11, 19), 900, alert: true),
    );
    final palette = tester.element(find.byType(TaskTimeRow)).palette;
    expect(findKapyIcon(ReminderIcons.bell), findsNothing);
    expect(
      tester.widget<KapyIcon>(findKapyIcon(ReminderIcons.bellOff)).color,
      palette.textTertiary,
    );
  });

  testWidgets('a row that only reads has no ✕ and opens nothing', (
    tester,
  ) async {
    final calls = await pumpRow(
      tester,
      readOnly: true,
      time: TaskTime(DateTime(2025, 11, 19), 900, alert: true),
    );
    expect(find.byKey(const ValueKey('task-time-clear')), findsNothing);
    await tester.tap(find.text('Today at 15:00'));
    expect(calls, isEmpty);
  });

  group('Show in Calendar', () {
    setUpAll(loadTestFonts);
    Finder link() => find.byKey(const ValueKey('task-show-in-calendar'));
    Finder row() => find.byKey(const ValueKey('task-time-row'));
    final friday = TaskTime(DateTime(2025, 11, 21), 600, alert: true);

    testWidgets("sits at the Time row's end when the whole time fits", (
      tester,
    ) async {
      var shown = 0;
      await pumpRow(
        tester,
        phone: false,
        width: 360,
        time: friday,
        onShowInCalendar: () => shown++,
      );
      expect(find.descendant(of: row(), matching: link()), findsOneWidget);
      final time = find.text('Fri 21 at 10:00');
      expect(
        tester.getTopRight(time).dx,
        lessThan(tester.getTopLeft(link()).dx),
      );
      expect(
        tester.renderObject<RenderParagraph>(time).didExceedMaxLines,
        isFalse,
      );
      await tester.tap(link());
      expect(shown, 1);
    });

    for (final phone in [false, true]) {
      testWidgets(
        'goes under the row when it has no room, and the time stays whole '
        '(${phone ? 'phone' : 'desktop'})',
        (tester) async {
          var shown = 0;
          await pumpRow(
            tester,
            phone: phone,
            time: friday,
            onShowInCalendar: () => shown++,
          );
          expect(link(), findsOneWidget);
          expect(find.descendant(of: row(), matching: link()), findsNothing);
          expect(
            tester.getTopLeft(link()).dy,
            greaterThanOrEqualTo(tester.getBottomLeft(row()).dy),
          );
          expect(
            tester
                .renderObject<RenderParagraph>(find.text('Fri 21 at 10:00'))
                .didExceedMaxLines,
            isFalse,
          );
          await tester.tap(link());
          expect(shown, 1);
        },
      );
    }

    testWidgets('a row with no time offers none', (tester) async {
      await pumpRow(tester, phone: false, width: 400, onShowInCalendar: () {});
      expect(link(), findsNothing);
    });
  });

  group('Today, Tomorrow and Pick a day… (KAP-1051)', () {
    setUpAll(loadTestFonts);

    Future<List<DateTime?>> pumpPlan(
      WidgetTester tester, {
      required double width,
      double scale = 1,
      bool phone = false,
    }) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final planned = <DateTime?>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: TaskTimeRow(
                  time: null,
                  today: today,
                  phone: phone,
                  onTap: () {},
                  onPlan: planned.add,
                ),
              ),
            ),
          ),
        ),
      );
      return planned;
    }

    Rect at(WidgetTester tester, String key) =>
        tester.getRect(find.byKey(ValueKey('task-plan-$key')));

    testWidgets('stand in one row beside When where the three fit, as in the '
        "pane's 372", (tester) async {
      final planned = await pumpPlan(tester, width: 372);
      final when = tester.getRect(find.text('When'));
      final chips = [
        for (final key in ['today', 'tomorrow', 'pick']) at(tester, key),
      ];
      for (final chip in chips) {
        expect(chip.center.dy, moreOrLessEquals(when.center.dy, epsilon: 1));
        expect(chip.left, greaterThan(when.right));
      }
      for (var i = 1; i < chips.length; i++) {
        expect(chips[i].left, greaterThan(chips[i - 1].right));
      }
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('task-plan-tomorrow')));
      await tester.tap(find.byKey(const ValueKey('task-plan-pick')));
      expect(planned, [DateTime(2025, 11, 20), null]);
    });

    testWidgets('go together onto a line of their own under When, from its '
        "words' start, where they don't", (tester) async {
      await pumpPlan(tester, width: 280);
      final when = tester.getRect(find.text('When'));
      final chips = [
        for (final key in ['today', 'tomorrow', 'pick']) at(tester, key),
      ];
      for (final chip in chips) {
        expect(chip.top, greaterThan(when.bottom));
        expect(chip.center.dy, moreOrLessEquals(chips.first.center.dy));
      }
      expect(chips.first.left, moreOrLessEquals(when.left, epsilon: 1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('wrap under When, every chip whole, only where even a line '
        'of their own is too narrow', (tester) async {
      await pumpPlan(tester, width: 280, scale: 2);
      final when = tester.getRect(find.text('When'));
      final today = at(tester, 'today');
      final pick = at(tester, 'pick');
      expect(today.top, greaterThan(when.bottom));
      expect(pick.top, greaterThan(today.top));
      expect(pick.left, moreOrLessEquals(when.left, epsilon: 1));
      expect(tester.takeException(), isNull);
    });
  });

  group('a day with no hour stays whole (KAP-1115)', () {
    setUpAll(loadTestFonts);

    Text dayText(WidgetTester tester) =>
        tester.widget<Text>(find.byKey(const ValueKey('task-time-day')));

    testWidgets('Tomorrow stays whole beside When where it fits', (
      tester,
    ) async {
      await pumpRow(
        tester,
        phone: false,
        dark: false,
        day: DateTime(2025, 11, 20),
        width: 480,
      );
      final when = tester.getRect(find.text('When'));
      final day = tester.getRect(find.byKey(const ValueKey('task-time-day')));
      final chip = tester.getRect(find.byKey(const ValueKey('task-time-add')));
      expect(dayText(tester).data, 'Tomorrow');
      expect(dayText(tester).maxLines, 1);
      expect(dayText(tester).softWrap, isFalse);
      expect(dayText(tester).overflow, isNot(TextOverflow.ellipsis));
      expect(
        tester
            .renderObject<RenderParagraph>(
              find.byKey(const ValueKey('task-time-day')),
            )
            .didExceedMaxLines,
        isFalse,
      );
      expect(day.center.dy, moreOrLessEquals(when.center.dy, epsilon: 1));
      expect(day.left, greaterThan(when.right));
      expect(chip.center.dy, moreOrLessEquals(day.center.dy, epsilon: 1));
      expect(chip.left, greaterThan(day.right));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Tomorrow goes under When, still whole, where it does not '
        'fit beside', (tester) async {
      await pumpRow(
        tester,
        phone: false,
        dark: false,
        day: DateTime(2025, 11, 20),
        width: 240,
      );
      final when = tester.getRect(find.text('When'));
      final day = tester.getRect(find.byKey(const ValueKey('task-time-day')));
      final chip = tester.getRect(find.byKey(const ValueKey('task-time-add')));
      expect(day.top, greaterThan(when.bottom));
      expect(day.left, moreOrLessEquals(when.left, epsilon: 1));
      expect(chip.center.dy, moreOrLessEquals(day.center.dy, epsilon: 1));
      expect(chip.left, greaterThan(day.right));
      expect(
        tester
            .renderObject<RenderParagraph>(
              find.byKey(const ValueKey('task-time-day')),
            )
            .didExceedMaxLines,
        isFalse,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('Add a time drops below the day only where that line is '
        'too narrow', (tester) async {
      await pumpRow(
        tester,
        phone: false,
        dark: false,
        day: DateTime(2025, 11, 20),
        width: 160,
      );
      final when = tester.getRect(find.text('When'));
      final day = tester.getRect(find.byKey(const ValueKey('task-time-day')));
      final chip = tester.getRect(find.byKey(const ValueKey('task-time-add')));
      expect(day.top, greaterThan(when.bottom));
      expect(chip.top, greaterThan(day.bottom));
      expect(chip.left, moreOrLessEquals(day.left, epsilon: 1));
      expect(find.text('Tomorrow'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
