import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/ui/reminders/reminder_notices.dart';
import 'package:kapy_notes/ui/reminders/task_time_row.dart';
import 'package:material_ui/material_ui.dart';

import '../kapy_icon_finder.dart';

final today = DateTime(2025, 11, 19, 8);

Future<List<String>> pumpRow(
  WidgetTester tester, {
  TaskTime? time,
  bool phone = true,
  bool dark = true,
  bool use24Hour = true,
  bool off = false,
  bool readOnly = false,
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
            width: phone ? 352 : 260,
            child: TaskTimeRow(
              time: time,
              today: today,
              phone: phone,
              off: off,
              onTap: readOnly ? null : () => calls.add('open'),
              onClear: readOnly ? null : () => calls.add('clear'),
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
    testWidgets('a time reads "Today at 15:00" with a bell and a ✕ ($where)', (
      tester,
    ) async {
      final calls = await pumpRow(
        tester,
        phone: phone,
        time: TaskTime(DateTime(2025, 11, 19), 900, alert: true),
      );
      expect(find.text('Time'), findsOneWidget);
      expect(find.text('Today at 15:00'), findsOneWidget);
      expect(findKapyIcon(ReminderIcons.bell), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const ValueKey('task-time-row'))).height,
        phone ? 48 : 40,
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
        tester.widget<Text>(find.text('Time')).style?.color,
        palette.textSecondary,
      );
      final line =
          (tester
                      .widget<Container>(
                        find
                            .descendant(
                              of: find.byKey(const ValueKey('task-time-row')),
                              matching: find.byType(Container),
                            )
                            .first,
                      )
                      .decoration!
                  as BoxDecoration)
              .border!
              .top;
      expect(line.color, palette.pageBorder);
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
}
