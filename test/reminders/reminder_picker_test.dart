import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/reminders/reminder_notices.dart';
import 'package:kapy_notes/ui/reminders/reminder_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../kapy_icon_finder.dart';

/// Wed 19 Nov 2025, 8:00; the note's own day is Fri 21.
final morning = DateTime(2025, 11, 19, 8);
final today = DateTime(2025, 11, 19);
final friday = DateTime(2025, 11, 21);

class Calls {
  int asked = 0;
  int removed = 0;
  int cancelled = 0;
  final List<(DateTime, int)> set = [];

  /// What happened, in order, so a test can tell asking came with setting.
  final List<String> order = [];
}

Future<Calls> pumpPicker(
  WidgetTester tester, {
  bool phone = true,
  bool dark = true,
  bool use24Hour = true,
  int firstWeekday = DateTime.monday,
  ReminderFor kind = ReminderFor.note,
  ({DateTime day, int minute})? current,
  DateTime? noteDay,
  bool dated = true,
  DateTime Function()? now,
  Widget? notice,
}) async {
  RegionTime.current.value = RegionTime(
    firstWeekday: firstWeekday,
    use24Hour: use24Hour,
  );
  AppPlatform.debugTargetPlatformOverride = phone
      ? TargetPlatform.iOS
      : TargetPlatform.macOS;
  addTearDown(() {
    RegionTime.current.value = const RegionTime();
    AppPlatform.debugTargetPlatformOverride = null;
  });
  tester.view.physicalSize = const Size(392, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final calls = Calls();
  await tester.pumpWidget(
    MaterialApp(
      theme: dark ? KapyTheme.dark() : KapyTheme.light(),
      home: Scaffold(
        body: Align(
          alignment: phone ? Alignment.bottomCenter : Alignment.center,
          child: ReminderPicker(
            kind: kind,
            now: now ?? () => morning,
            noteDay: dated ? (noteDay ?? friday) : null,
            current: current,
            phone: phone,
            notice: notice,
            onSet: (day, minute) {
              calls.set.add((day, minute));
              calls.order.add('set');
            },
            askPermission: () {
              calls.asked++;
              calls.order.add('ask');
            },
            onRemove: () => calls.removed++,
            onCancel: () => calls.cancelled++,
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return calls;
}

CalcPalette paletteOf(WidgetTester tester) => Theme.of(
  tester.element(find.byType(ReminderPicker)),
).extension<CalcPalette>()!;

Color? fillOf(WidgetTester tester, Key key) => tester
    .widget<Material>(
      find
          .descendant(of: find.byKey(key), matching: find.byType(Material))
          .first,
    )
    .color;

bool lit(WidgetTester tester, Key key) =>
    fillOf(tester, key) == paletteOf(tester).accentFill;

Key day(DateTime day) => ValueKey('reminder-day-${day.month}-${day.day}');
Key time(int minute) => ValueKey('reminder-time-$minute');
const other = ValueKey('reminder-time-other');
const setButton = ValueKey('reminder-set');
const removeButton = ValueKey('reminder-remove');

bool enabled(WidgetTester tester, Key key) =>
    tester.widget<FilledButton>(find.byKey(key)).onPressed != null;

String? lineText(WidgetTester tester) {
  final line = find.byKey(const ValueKey('reminder-line'));
  return line.evaluate().isEmpty ? null : tester.widget<Text>(line).data;
}

/// The seven one-letter weekday heads of the month showing, in order.
List<String> weekHeads(WidgetTester tester) => tester
    .widgetList<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('day-month')),
        matching: find.byType(Text),
      ),
    )
    .map((text) => text.data ?? '')
    .where((data) => data.length == 1 && !RegExp(r'\d').hasMatch(data))
    .take(7)
    .toList();

void main() {
  group('on a phone', () {
    for (final dark in [true, false]) {
      testWidgets('a new reminder starts on the note\'s day with one time lit '
          '(${dark ? 'dark' : 'light'})', (tester) async {
        await pumpPicker(tester, dark: dark);
        final palette = paletteOf(tester);
        expect(find.text('Remind me'), findsOneWidget);
        expect(find.text('Day'), findsOneWidget);
        expect(find.text('Time'), findsOneWidget);
        expect(find.text('Today'), findsOneWidget);
        expect(find.text('Tomorrow'), findsOneWidget);
        expect(find.text('Fri 21'), findsOneWidget);
        expect(find.text('Other…'), findsOneWidget);
        expect(lit(tester, day(friday)), isTrue);
        expect(lit(tester, day(today)), isFalse);
        expect(fillOf(tester, day(today)), palette.controlBackground);
        final timesLit = [
          for (final minute in [540, 720, 900, 1080]) lit(tester, time(minute)),
          lit(tester, other),
        ];
        expect(timesLit.where((on) => on), hasLength(1));
        expect(lit(tester, time(540)), isTrue);
        expect(find.text('Remind me Fri 21 at 9:00'), findsOneWidget);
        expect(fillOf(tester, setButton), palette.accentFill);
        expect(lineText(tester), isNull);
      });
    }

    testWidgets('the 12-hour clock writes the chips and the button its way', (
      tester,
    ) async {
      await pumpPicker(tester, use24Hour: false, dark: false);
      for (final chip in ['9 AM', '12 PM', '3 PM', '6 PM']) {
        expect(find.text(chip), findsOneWidget);
      }
      expect(find.text('Remind me Fri 21 at 9:00 AM'), findsOneWidget);
    });

    testWidgets('today and tomorrow read in lower case mid-sentence, and the '
        'note moving says so', (tester) async {
      await pumpPicker(tester);
      await tester.tap(find.byKey(day(today)));
      await tester.pump();
      expect(find.text('Remind me today at 9:00'), findsOneWidget);
      expect(lineText(tester), 'The note moves to today.');
      await tester.tap(find.byKey(day(DateTime(2025, 11, 20))));
      await tester.pump();
      expect(find.text('Remind me tomorrow at 9:00'), findsOneWidget);
      expect(lineText(tester), 'The note moves to tomorrow.');
      await tester.tap(find.byKey(day(friday)));
      await tester.pump();
      expect(lineText(tester), isNull);
    });

    for (final (name, weekday, heads) in [
      ('Monday', DateTime.monday, ['M', 'T', 'W', 'T', 'F', 'S', 'S']),
      ('Sunday', DateTime.sunday, ['S', 'M', 'T', 'W', 'T', 'F', 'S']),
    ]) {
      testWidgets('another day comes from a month whose weeks start on '
          '$name', (tester) async {
        await pumpPicker(tester, firstWeekday: weekday);
        await tester.tap(find.byKey(const ValueKey('reminder-month')));
        await tester.pump();
        expect(weekHeads(tester), heads);
        await tester.tap(find.byKey(const ValueKey('day-month-2025-11-22')));
        await tester.pump();
        expect(find.byKey(const ValueKey('day-month')), findsNothing);
        expect(find.text('Sat 22'), findsOneWidget);
        expect(find.text('Fri 21'), findsNothing);
        expect(lit(tester, day(DateTime(2025, 11, 22))), isTrue);
        expect(lineText(tester), 'The note moves to Sat 22.');
        expect(find.text('Remind me Sat 22 at 9:00'), findsOneWidget);
      });
    }

    testWidgets('a change to the device clock shows at once', (tester) async {
      await pumpPicker(tester);
      expect(find.text('Remind me Fri 21 at 9:00'), findsOneWidget);
      RegionTime.current.value = const RegionTime(use24Hour: false);
      await tester.pump();
      expect(find.text('Remind me Fri 21 at 9:00 AM'), findsOneWidget);
      expect(find.text('3 PM'), findsOneWidget);
    });

    testWidgets('a time already past today keeps the button off', (
      tester,
    ) async {
      final calls = await pumpPicker(
        tester,
        now: () => DateTime(2025, 11, 19, 10, 30),
      );
      await tester.tap(find.byKey(day(today)));
      await tester.pump();
      expect(lit(tester, time(540)), isTrue);
      expect(lineText(tester), 'That time has passed.');
      expect(enabled(tester, setButton), isFalse);
      await tester.tap(find.byKey(setButton));
      await tester.pump();
      expect(calls.set, isEmpty);
      expect(calls.asked, 0);
      await tester.tap(find.byKey(time(720)));
      await tester.pump();
      expect(lineText(tester), 'The note moves to today.');
      expect(enabled(tester, setButton), isTrue);
    });

    testWidgets('a new reminder today starts on the next quick time ahead', (
      tester,
    ) async {
      await pumpPicker(
        tester,
        dated: false,
        now: () => DateTime(2025, 11, 19, 13),
      );
      expect(lit(tester, day(today)), isTrue);
      expect(lit(tester, time(900)), isTrue);
      expect(find.text('Remind me today at 15:00'), findsOneWidget);
    });

    testWidgets('after the last quick time, a new reminder starts tomorrow '
        'at 9:00', (tester) async {
      await pumpPicker(
        tester,
        dated: false,
        now: () => DateTime(2025, 11, 19, 18, 30),
      );
      expect(lit(tester, day(DateTime(2025, 11, 20))), isTrue);
      expect(lit(tester, time(540)), isTrue);
      expect(find.text('Remind me tomorrow at 9:00'), findsOneWidget);
      expect(lineText(tester), isNull);
      expect(enabled(tester, setButton), isTrue);
    });

    testWidgets('after the last quick time, a note on today moves to '
        'tomorrow, and a later note keeps its own day', (tester) async {
      final evening = DateTime(2025, 11, 19, 18, 30);
      await pumpPicker(tester, noteDay: today, now: () => evening);
      expect(lit(tester, day(DateTime(2025, 11, 20))), isTrue);
      expect(lineText(tester), 'The note moves to tomorrow.');
      await tester.pumpWidget(const SizedBox());
      await pumpPicker(tester, now: () => evening);
      expect(lit(tester, day(friday)), isTrue);
      expect(lit(tester, time(540)), isTrue);
    });

    testWidgets('a time that passes while the picker is open is not set', (
      tester,
    ) async {
      var now = DateTime(2025, 11, 19, 8, 58);
      final calls = await pumpPicker(tester, dated: false, now: () => now);
      expect(find.text('Remind me today at 9:00'), findsOneWidget);
      expect(lineText(tester), isNull);
      now = DateTime(2025, 11, 19, 9, 1);
      await tester.tap(find.byKey(setButton));
      await tester.pump();
      expect(calls.set, isEmpty);
      expect(calls.asked, 0);
      expect(lineText(tester), 'That time has passed.');
      expect(enabled(tester, setButton), isFalse);
    });

    testWidgets('the wheel keeps a stored 9:07 until its minutes move', (
      tester,
    ) async {
      final calls = await pumpPicker(
        tester,
        current: (day: friday, minute: 9 * 60 + 7),
      );
      expect(lit(tester, other), isTrue);
      expect(find.text('9:07'), findsOneWidget);
      await tester.tap(find.byKey(other));
      await tester.pump();
      expect(find.byKey(const ValueKey('reminder-wheel')), findsOneWidget);
      expect(find.text('9:07'), findsOneWidget);
      await tester.timedDrag(
        find.byKey(const ValueKey('reminder-wheel-hour')),
        const Offset(0, -36),
        const Duration(milliseconds: 800),
      );
      await tester.pumpAndSettle();
      expect(find.text('10:07'), findsOneWidget);
      await tester.tap(find.byKey(setButton));
      await tester.pump();
      expect(calls.set.last, (friday, 10 * 60 + 7));
      await tester.timedDrag(
        find.byKey(const ValueKey('reminder-wheel-minute')),
        const Offset(0, -36),
        const Duration(milliseconds: 800),
      );
      await tester.pumpAndSettle();
      expect(find.text('10:10'), findsOneWidget);
    });

    testWidgets('a minute near the hour opens the wheel on :55, not :00', (
      tester,
    ) async {
      await pumpPicker(tester, current: (day: friday, minute: 9 * 60 + 58));
      await tester.tap(find.byKey(other));
      await tester.pump();
      final wheel = tester.widget<ListWheelScrollView>(
        find.descendant(
          of: find.byKey(const ValueKey('reminder-wheel-minute')),
          matching: find.byType(ListWheelScrollView),
          matchRoot: true,
        ),
      );
      expect(
        (wheel.controller! as FixedExtentScrollController).selectedItem,
        11,
      );
      expect(find.text('9:58'), findsOneWidget);
    });

    testWidgets('the calendar chip draws the plain calendar', (tester) async {
      await pumpPicker(tester);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('reminder-month')),
          matching: findKapyIcon(ReminderIcons.calendar),
        ),
        findsOneWidget,
      );
      expect(findKapyIcon(KapyIcons.calendarOutlined), findsNothing);
    });

    testWidgets('Other… opens the wheel in place and the fifth chip holds '
        'its time', (tester) async {
      await pumpPicker(tester);
      await tester.tap(find.byKey(other));
      await tester.pump();
      expect(find.byKey(const ValueKey('reminder-wheel')), findsOneWidget);
      expect(lit(tester, other), isTrue);
      expect(lit(tester, time(540)), isFalse);
      await tester.timedDrag(
        find.byKey(const ValueKey('reminder-wheel-hour')),
        const Offset(0, -36),
        const Duration(milliseconds: 800),
      );
      await tester.pumpAndSettle();
      expect(find.text('Remind me Fri 21 at 10:00'), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.descendant(
                of: find.byKey(other),
                matching: find.byType(Text),
              ),
            )
            .data,
        '10:00',
      );
      await tester.tap(find.byKey(time(720)));
      await tester.pump();
      expect(find.byKey(const ValueKey('reminder-wheel')), findsNothing);
      expect(lit(tester, time(720)), isTrue);
      expect(find.text('Other…'), findsOneWidget);
    });

    testWidgets('the wheel turns to PM on a 12-hour clock', (tester) async {
      await pumpPicker(tester, use24Hour: false);
      await tester.tap(find.byKey(other));
      await tester.pump();
      expect(find.text('AM'), findsOneWidget);
      await tester.timedDrag(
        find.byKey(const ValueKey('reminder-wheel-half')),
        const Offset(0, -36),
        const Duration(milliseconds: 800),
      );
      await tester.pumpAndSettle();
      expect(find.text('Remind me Fri 21 at 9:00 PM'), findsOneWidget);
    });

    testWidgets('permission is asked only when the reminder is set', (
      tester,
    ) async {
      final calls = await pumpPicker(tester);
      await tester.tap(find.byKey(day(today)));
      await tester.tap(find.byKey(time(1080)));
      await tester.tap(find.byKey(other));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('reminder-month')));
      await tester.pump();
      expect(calls.asked, 0);
      await tester.tap(find.byKey(setButton));
      await tester.pump();
      expect(calls.asked, 1);
      expect(calls.set, [(today, 1080)]);
      expect(calls.order, ['ask', 'set']);
    });

    for (final dark in [true, false]) {
      testWidgets('changing has a neutral Remove that never asks '
          '(${dark ? 'dark' : 'light'})', (tester) async {
        final calls = await pumpPicker(
          tester,
          dark: dark,
          current: (day: friday, minute: 600),
        );
        final palette = paletteOf(tester);
        final scheme = Theme.of(
          tester.element(find.byType(ReminderPicker)),
        ).colorScheme;
        expect(find.text('Change reminder'), findsOneWidget);
        expect(lit(tester, other), isTrue);
        expect(find.text('10:00'), findsOneWidget);
        expect(find.text('Save'), findsOneWidget);
        expect(fillOf(tester, removeButton), palette.controlBackground);
        expect(fillOf(tester, removeButton), isNot(scheme.error));
        expect(fillOf(tester, removeButton), isNot(palette.accentFill));
        final removeLabel = tester.widget<Text>(find.text('Remove'));
        expect(
          DefaultTextStyle.of(tester.element(find.text('Remove'))).style.color,
          palette.textPrimary,
        );
        expect(removeLabel.style?.color, isNot(scheme.error));
        await tester.tap(find.byKey(removeButton));
        await tester.pump();
        expect(calls.removed, 1);
        expect(calls.asked, 0);
        expect(calls.set, isEmpty);
        await tester.tap(find.byKey(time(900)));
        await tester.tap(find.byKey(setButton));
        await tester.pump();
        expect(calls.asked, 1);
        expect(calls.set, [(friday, 900)]);
      });
    }

    testWidgets('a task\'s picker is titled Time and says what a time does', (
      tester,
    ) async {
      final calls = await pumpPicker(
        tester,
        kind: ReminderFor.task,
        dated: false,
      );
      expect(find.text('Time'), findsNWidgets(2));
      expect(find.text('Fri 21'), findsNothing);
      expect(lit(tester, day(today)), isTrue);
      expect(lineText(tester), 'You’ll get a reminder at this time.');
      await tester.tap(find.byKey(day(DateTime(2025, 11, 20))));
      await tester.pump();
      expect(
        lineText(tester),
        'You’ll get a reminder at this time. A later day keeps the task under '
        'Later until then.',
      );
      await tester.tap(find.byKey(setButton));
      await tester.pump();
      expect(calls.order, ['ask', 'set']);
    });

    testWidgets('a device line sits above the button', (tester) async {
      await pumpPicker(tester, notice: MayComeLateLine(onAllow: () {}));
      final line = tester.getRect(
        find.text('Reminders may come late on this phone.'),
      );
      expect(line.bottom, lessThan(tester.getRect(find.byKey(setButton)).top));
    });
  });

  group('on a desktop', () {
    final desktop = TargetPlatformVariant.only(TargetPlatform.macOS);

    testWidgets('typing a time lights the chip that matches it', (
      tester,
    ) async {
      await pumpPicker(tester, phone: false);
      expect(find.byKey(const ValueKey('reminder-popover')), findsOneWidget);
      expect(find.text('Type 9 or 19:30'), findsOneWidget);
      expect(find.byKey(other), findsNothing);
      expect(lit(tester, time(540)), isTrue);
      await tester.enterText(find.byType(TextField), '15');
      await tester.pump();
      expect(lit(tester, time(900)), isTrue);
      expect(lit(tester, time(540)), isFalse);
      await tester.enterText(find.byType(TextField), '1930');
      await tester.pump();
      for (final minute in [540, 720, 900, 1080]) {
        expect(lit(tester, time(minute)), isFalse);
      }
      expect(enabled(tester, setButton), isTrue);
      await tester.tap(find.byKey(time(720)));
      await tester.pump();
      expect(find.text('12:00'), findsNWidgets(2));
    }, variant: desktop);

    testWidgets('a 12-hour clock types and lights the same way', (
      tester,
    ) async {
      await pumpPicker(tester, phone: false, use24Hour: false, dark: false);
      expect(find.text('Type 9 or 7:30 pm'), findsOneWidget);
      expect(find.text('9:00 AM'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '3 pm');
      await tester.pump();
      expect(lit(tester, time(900)), isTrue);
    }, variant: desktop);

    testWidgets('Return sets it, asking first; nothing else asks', (
      tester,
    ) async {
      final calls = await pumpPicker(tester, phone: false);
      await tester.tap(find.byKey(day(today)));
      await tester.enterText(find.byType(TextField), '7:30 pm');
      await tester.pump();
      expect(calls.asked, 0);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(calls.order, ['ask', 'set']);
      expect(calls.set, [(today, 19 * 60 + 30)]);
    }, variant: desktop);

    testWidgets('a time that is none, or past, cannot be set', (tester) async {
      final calls = await pumpPicker(
        tester,
        phone: false,
        now: () => DateTime(2025, 11, 19, 16),
      );
      await tester.enterText(find.byType(TextField), 'soon');
      await tester.pump();
      expect(enabled(tester, setButton), isFalse);
      await tester.tap(find.byKey(day(today)));
      await tester.enterText(find.byType(TextField), '15:00');
      await tester.pump();
      expect(lineText(tester), 'That time has passed.');
      expect(enabled(tester, setButton), isFalse);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(calls.set, isEmpty);
      expect(calls.asked, 0);
    }, variant: desktop);

    testWidgets('Cancel and Escape close without asking', (tester) async {
      final calls = await pumpPicker(tester, phone: false);
      expect(find.text('Remind me'), findsNWidgets(2));
      await tester.tap(find.byKey(const ValueKey('reminder-cancel')));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(calls.cancelled, 2);
      expect(calls.asked, 0);
    }, variant: desktop);

    for (final dark in [true, false]) {
      testWidgets('changing has a neutral Remove, then Save '
          '(${dark ? 'dark' : 'light'})', (tester) async {
        final calls = await pumpPicker(
          tester,
          phone: false,
          dark: dark,
          current: (day: friday, minute: 600),
        );
        final palette = paletteOf(tester);
        expect(find.text('Change reminder'), findsOneWidget);
        expect(find.byKey(const ValueKey('reminder-cancel')), findsNothing);
        expect(fillOf(tester, removeButton), palette.controlBackground);
        expect(fillOf(tester, setButton), palette.accentFill);
        expect(
          tester.getRect(find.byKey(removeButton)).left,
          lessThan(tester.getRect(find.byKey(setButton)).left),
        );
        await tester.tap(find.byKey(removeButton));
        await tester.pump();
        expect(calls.removed, 1);
        expect(calls.asked, 0);
        await tester.tap(find.byKey(setButton));
        await tester.pump();
        expect(calls.asked, 1);
        expect(calls.set, [(friday, 600)]);
      }, variant: desktop);
    }

    for (final (name, weekday, heads) in [
      ('Monday', DateTime.monday, ['M', 'T', 'W', 'T', 'F', 'S', 'S']),
      ('Sunday', DateTime.sunday, ['S', 'M', 'T', 'W', 'T', 'F', 'S']),
    ]) {
      testWidgets('another day comes from a month starting on $name', (
        tester,
      ) async {
        await pumpPicker(tester, phone: false, firstWeekday: weekday);
        await tester.tap(find.byKey(const ValueKey('reminder-month')));
        await tester.pumpAndSettle();
        expect(weekHeads(tester), heads);
        await tester.tap(find.byKey(const ValueKey('day-month-2025-11-22')));
        await tester.pumpAndSettle();
        expect(lit(tester, day(DateTime(2025, 11, 22))), isTrue);
        expect(lineText(tester), 'The note moves to Sat 22.');
      }, variant: desktop);
    }

    for (final dark in [true, false]) {
      testWidgets('the popover is the flat menu surface '
          '(${dark ? 'dark' : 'light'})', (tester) async {
        await pumpPicker(tester, phone: false, dark: dark);
        final palette = paletteOf(tester);
        final decoration =
            tester
                    .widget<Container>(
                      find.byKey(const ValueKey('reminder-popover')),
                    )
                    .decoration!
                as BoxDecoration;
        final ring = (decoration.border! as Border).top;
        expect(decoration.color, palette.cardBackground);
        expect(decoration.boxShadow, isNull);
        expect(ring.width, 1);
        expect(ring.color, dark ? palette.pageBorder : palette.separator);
        expect(
          tester.getSize(find.byKey(const ValueKey('reminder-popover'))).width,
          320,
        );
      }, variant: desktop);
    }

    testWidgets('a task\'s popover is the narrower Time one', (tester) async {
      await pumpPicker(
        tester,
        phone: false,
        kind: ReminderFor.task,
        dated: false,
        current: (day: today, minute: 900),
      );
      expect(
        tester.getSize(find.byKey(const ValueKey('reminder-popover'))).width,
        282,
      );
      expect(lit(tester, time(900)), isTrue);
      expect(lineText(tester), 'You’ll get a reminder at this time.');
    }, variant: desktop);
  });
}
