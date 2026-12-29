import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/task_repeat.dart';
import 'package:kapy_notes/ui/reminders/reminder_notices.dart';
import 'package:kapy_notes/ui/floating_glass.dart';
import 'package:kapy_notes/ui/reminders/when_picker.dart';
import 'package:kapy_notes/ui/settings_rows.dart';
import 'package:material_ui/material_ui.dart';

import '../kapy_icon_finder.dart';
import '../test_fonts.dart';

/// Wed 19 Nov 2025, 8:00; the note's own day is Fri 21.
final morning = DateTime(2025, 11, 19, 8);
final today = DateTime(2025, 11, 19);
final thursday = DateTime(2025, 11, 20);
final friday = DateTime(2025, 11, 21);

class Calls {
  int asked = 0;
  int removed = 0;
  int cancelled = 0;
  final List<WhenChoice> saved = [];

  /// What happened, in order, so a test can tell asking came with saving.
  final List<String> order = [];
}

Future<Calls> pumpWhen(
  WidgetTester tester, {
  bool phone = true,
  bool dark = true,
  bool use24Hour = true,
  int firstWeekday = DateTime.monday,
  WhenFor kind = WhenFor.note,
  ({DateTime day, int minute, bool alert})? current,
  ({DateTime day, int minute})? opensAt,
  DateTime? noteDay,
  bool dated = true,
  DateTime Function()? now,
  Widget? notice,
  TaskRepeat? repeat,
  bool atRepeat = false,
  ValueChanged<String>? onTitle,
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
          child: WhenPicker(
            kind: kind,
            now: now ?? () => morning,
            noteDay: dated ? (noteDay ?? friday) : null,
            current: current,
            opensAt: opensAt,
            phone: phone,
            notice: notice,
            repeat: repeat,
            atRepeat: atRepeat,
            onTitle: onTitle,
            onSave: (choice) {
              calls.saved.add(choice);
              calls.order.add('save');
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

CalcPalette paletteOf(WidgetTester tester) =>
    Theme.of(tester.element(find.byType(WhenPicker))).extension<CalcPalette>()!;

Color? fillOf(WidgetTester tester, Key key) => tester
    .widget<Material>(
      find
          .descendant(of: find.byKey(key), matching: find.byType(Material))
          .first,
    )
    .color;

bool lit(WidgetTester tester, Key key) =>
    fillOf(tester, key) == paletteOf(tester).selectedBackground;

Key day(DateTime day) => ValueKey('when-day-${day.month}-${day.day}');
Key time(int minute) => ValueKey('when-time-$minute');
const other = ValueKey('when-time-other');
const saveButton = ValueKey('when-save');
const removeButton = ValueKey('when-remove');
const remindRow = ValueKey('when-remind');

bool enabled(WidgetTester tester, Key key) =>
    tester.widget<FilledButton>(find.byKey(key)).onPressed != null;

bool reminds(WidgetTester tester) =>
    tester.widget<SettingsSwitch>(find.byType(SettingsSwitch)).value;

String? lineText(WidgetTester tester) {
  final line = find.byKey(const ValueKey('when-line'));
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
  for (final phone in [true, false]) {
    final where = phone ? 'phone' : 'desktop';
    final variant = phone
        ? TargetPlatformVariant.only(TargetPlatform.iOS)
        : TargetPlatformVariant.only(TargetPlatform.macOS);
    group('on a $where', () {
      for (final dark in [true, false]) {
        testWidgets('is titled When, Remind me on, the picked day and time '
            'in the grey fill and only Save orange '
            '(${dark ? 'dark' : 'light'})', (tester) async {
          await pumpWhen(tester, phone: phone, dark: dark);
          final palette = paletteOf(tester);
          expect(find.text('When'), findsOneWidget);
          expect(find.text('Day'), findsOneWidget);
          expect(find.text('Time'), findsOneWidget);
          expect(find.text('Today'), findsOneWidget);
          expect(find.text('Tomorrow'), findsOneWidget);
          expect(find.text('Fri 21'), findsOneWidget);
          expect(find.text('Remind me'), findsOneWidget);
          expect(reminds(tester), isTrue);
          expect(lit(tester, day(friday)), isTrue);
          expect(fillOf(tester, day(today)), Colors.transparent);
          expect(lit(tester, time(540)), isTrue);
          for (final key in [day(friday), time(540)]) {
            expect(fillOf(tester, key), isNot(palette.accentFill));
          }
          expect(fillOf(tester, saveButton), palette.accentFill);
          expect(find.byKey(removeButton), findsNothing);
          expect(lineText(tester), isNull);
        }, variant: variant);
      }

      testWidgets('the Day row is today, tomorrow and the day after', (
        tester,
      ) async {
        await pumpWhen(tester, phone: phone, dated: false);
        expect(find.byKey(day(today)), findsOneWidget);
        expect(find.byKey(day(thursday)), findsOneWidget);
        expect(find.byKey(day(friday)), findsOneWidget);
        expect(find.text('Fri 21'), findsOneWidget);
        expect(lit(tester, day(today)), isTrue);
      }, variant: variant);

      for (final (name, weekday, heads) in [
        ('Monday', DateTime.monday, ['M', 'T', 'W', 'T', 'F', 'S', 'S']),
        ('Sunday', DateTime.sunday, ['S', 'M', 'T', 'W', 'T', 'F', 'S']),
      ]) {
        testWidgets('the date button opens a month whose weeks start on '
            '$name', (tester) async {
          await pumpWhen(tester, phone: phone, firstWeekday: weekday);
          await tester.tap(find.byKey(const ValueKey('when-month')));
          await tester.pumpAndSettle();
          expect(weekHeads(tester), heads);
          await tester.tap(find.byKey(const ValueKey('day-month-2025-11-22')));
          await tester.pumpAndSettle();
          expect(find.text('Sat 22'), findsOneWidget);
          expect(lit(tester, day(DateTime(2025, 11, 22))), isTrue);
          expect(lineText(tester), 'The note moves to Sat 22.');
        }, variant: variant);
      }

      testWidgets('saving with Remind me on asks first, then saves', (
        tester,
      ) async {
        final calls = await pumpWhen(tester, phone: phone);
        await tester.tap(find.byKey(day(today)));
        await tester.tap(find.byKey(time(1080)));
        await tester.pump();
        expect(calls.asked, 0);
        await tester.tap(find.byKey(saveButton));
        await tester.pump();
        expect(calls.order, ['ask', 'save']);
        expect(calls.saved.single, (
          kind: WhenFor.note,
          day: today,
          minute: 1080,
          alert: true,
          title: null,
          repeat: null,
        ));
      }, variant: variant);

      testWidgets('with Remind me off it saves without asking, and a past '
          'time is fine', (tester) async {
        final calls = await pumpWhen(
          tester,
          phone: phone,
          now: () => DateTime(2025, 11, 19, 10, 30),
          notice: MayComeLateLine(onAllow: () {}),
        );
        await tester.tap(find.byKey(day(today)));
        await tester.pump();
        expect(lineText(tester), 'That time has passed.');
        expect(enabled(tester, saveButton), isFalse);
        expect(find.text('Reminders may come late on this phone.'), findsOne);
        await tester.tap(find.byKey(remindRow));
        await tester.pump();
        expect(reminds(tester), isFalse);
        expect(
          find.text('Reminders may come late on this phone.'),
          findsNothing,
        );
        expect(lineText(tester), 'The note moves to today.');
        expect(enabled(tester, saveButton), isTrue);
        await tester.tap(find.byKey(saveButton));
        await tester.pump();
        expect(calls.asked, 0);
        expect(calls.saved.single.alert, isFalse);
        expect(calls.saved.single.minute, 540);
      }, variant: variant);

      testWidgets('an existing time opens as it is, with a neutral Remove '
          'that never asks', (tester) async {
        final calls = await pumpWhen(
          tester,
          phone: phone,
          kind: WhenFor.task,
          current: (day: friday, minute: 720, alert: false),
        );
        final palette = paletteOf(tester);
        expect(reminds(tester), isFalse);
        expect(lit(tester, time(720)), isTrue);
        expect(find.text('Save'), findsOneWidget);
        expect(fillOf(tester, removeButton), palette.controlBackground);
        expect(
          tester.getRect(find.byKey(removeButton)).left,
          lessThan(tester.getRect(find.byKey(saveButton)).left),
        );
        await tester.tap(find.byKey(removeButton));
        await tester.pump();
        expect(calls.removed, 1);
        expect(calls.asked, 0);
        expect(calls.saved, isEmpty);
      }, variant: variant);

      testWidgets('a task on a later day says it waits under Later', (
        tester,
      ) async {
        await pumpWhen(tester, phone: phone, kind: WhenFor.task, dated: false);
        expect(lineText(tester), isNull);
        await tester.tap(find.byKey(day(thursday)));
        await tester.pump();
        expect(
          lineText(tester),
          'A later day keeps the task under Later until then.',
        );
      }, variant: variant);

      testWidgets('adding is headed by what it adds, as the switch says; a '
          "task's or a note's own time keeps When", (tester) async {
        await pumpWhen(tester, phone: phone, kind: WhenFor.task);
        expect(find.text('When'), findsOneWidget);
        await pumpWhen(
          tester,
          phone: phone,
          kind: WhenFor.added,
          dated: false,
          opensAt: (day: today, minute: 15 * 60),
        );
        expect(find.text('New task'), findsOneWidget);
        expect(find.text('When'), findsNothing);
        await tester.tap(find.byKey(const ValueKey('when-add-note')));
        await tester.pump();
        expect(find.text('New note'), findsOneWidget);
        expect(find.text('New task'), findsNothing);
        await tester.tap(find.byKey(const ValueKey('when-add-task')));
        await tester.pump();
        expect(find.text('New task'), findsOneWidget);
      }, variant: variant);

      testWidgets('an empty hour takes a title, starts on its hour and adds '
          'a task', (tester) async {
        final calls = await pumpWhen(
          tester,
          phone: phone,
          kind: WhenFor.added,
          dated: false,
          opensAt: (day: today, minute: 15 * 60),
        );
        expect(find.byKey(const ValueKey('when-title')), findsOneWidget);
        expect(find.text('Add today at 15:00'), findsOneWidget);
        expect(find.byKey(removeButton), findsNothing);
        expect(lit(tester, const ValueKey('when-add-task')), isTrue);
        expect(lit(tester, const ValueKey('when-add-note')), isFalse);
        expect(lit(tester, day(today)), isTrue);
        expect(lit(tester, time(900)), isTrue);
        expect(enabled(tester, saveButton), isFalse, reason: 'no title yet');
        await tester.enterText(
          find.descendant(
            of: find.byKey(const ValueKey('when-title')),
            matching: find.byType(TextField),
          ),
          '  Call the bank ',
        );
        await tester.pump();
        await tester.tap(find.byKey(saveButton));
        await tester.pump();
        expect(calls.order, ['ask', 'save']);
        expect(calls.saved.single, (
          kind: WhenFor.task,
          day: today,
          minute: 900,
          alert: true,
          title: 'Call the bank',
          repeat: null,
        ));
      }, variant: variant);

      testWidgets('a new one\'s title is heard as it\'s typed, for where it '
          'will land', (tester) async {
        final heard = <String>[];
        await pumpWhen(
          tester,
          phone: phone,
          kind: WhenFor.added,
          dated: false,
          opensAt: (day: today, minute: 10 * 60),
          onTitle: heard.add,
        );
        await tester.enterText(
          find.descendant(
            of: find.byKey(const ValueKey('when-title')),
            matching: find.byType(TextField),
          ),
          'Call the hotel',
        );
        await tester.pump();
        expect(heard.last, 'Call the hotel');
      }, variant: variant);

      testWidgets('an hour already gone today opens ready, Remind me off, '
          'and Remind me on says it has passed until a later time', (
        tester,
      ) async {
        final calls = await pumpWhen(
          tester,
          phone: phone,
          kind: WhenFor.added,
          dated: false,
          now: () => DateTime(2025, 11, 19, 23, 20),
          opensAt: (day: today, minute: 23 * 60),
        );
        expect(reminds(tester), isFalse);
        expect(lineText(tester), isNull);
        expect(find.text('Add today at 23:00'), findsOneWidget);
        await tester.enterText(
          find.descendant(
            of: find.byKey(const ValueKey('when-title')),
            matching: find.byType(TextField),
          ),
          'Write up the day',
        );
        await tester.pump();
        expect(enabled(tester, saveButton), isTrue);
        await tester.tap(find.byKey(remindRow));
        await tester.pump();
        expect(lineText(tester), 'That time has passed.');
        expect(enabled(tester, saveButton), isFalse);
        await tester.tap(find.byKey(day(thursday)));
        await tester.pump();
        expect(lineText(tester), isNull);
        expect(enabled(tester, saveButton), isTrue);
        await tester.tap(find.byKey(saveButton));
        await tester.pump();
        expect(calls.order, ['ask', 'save']);
        expect(calls.saved.single, (
          kind: WhenFor.task,
          day: thursday,
          minute: 23 * 60,
          alert: true,
          title: 'Write up the day',
          repeat: null,
        ));
      }, variant: variant);

      testWidgets('a past day opens ready with Remind me off, and adds '
          'without asking', (tester) async {
        final monday = DateTime(2025, 11, 17);
        final calls = await pumpWhen(
          tester,
          phone: phone,
          kind: WhenFor.added,
          dated: false,
          opensAt: (day: monday, minute: 9 * 60),
        );
        expect(reminds(tester), isFalse);
        expect(lineText(tester), isNull);
        expect(find.text('Add Mon 17 Nov at 9:00'), findsOneWidget);
        await tester.enterText(
          find.descendant(
            of: find.byKey(const ValueKey('when-title')),
            matching: find.byType(TextField),
          ),
          'Notes from standup',
        );
        await tester.pump();
        expect(enabled(tester, saveButton), isTrue);
        await tester.tap(find.byKey(saveButton));
        await tester.pump();
        expect(calls.order, ['save']);
        expect(calls.saved.single, (
          kind: WhenFor.task,
          day: monday,
          minute: 9 * 60,
          alert: false,
          title: 'Notes from standup',
          repeat: null,
        ));
      }, variant: variant);

      testWidgets('a time of its own that has passed keeps its reminder', (
        tester,
      ) async {
        await pumpWhen(
          tester,
          phone: phone,
          kind: WhenFor.task,
          now: () => DateTime(2025, 11, 19, 10),
          current: (day: today, minute: 9 * 60, alert: true),
        );
        expect(reminds(tester), isTrue);
        expect(lineText(tester), 'That time has passed.');
      }, variant: variant);

      testWidgets('switched to Note, an empty hour adds a note, and its '
          'button names the day and time picked', (tester) async {
        final calls = await pumpWhen(
          tester,
          phone: phone,
          kind: WhenFor.added,
          dated: false,
          opensAt: (day: today, minute: 15 * 60),
        );
        await tester.tap(find.byKey(const ValueKey('when-add-note')));
        await tester.pump();
        expect(lit(tester, const ValueKey('when-add-note')), isTrue);
        expect(lit(tester, const ValueKey('when-add-task')), isFalse);
        await tester.tap(find.byKey(day(thursday)));
        await tester.tap(find.byKey(time(1080)));
        await tester.tap(find.byKey(remindRow));
        await tester.pump();
        expect(find.text('Add tomorrow at 18:00'), findsOneWidget);
        await tester.enterText(
          find.descendant(
            of: find.byKey(const ValueKey('when-title')),
            matching: find.byType(TextField),
          ),
          'Plan the offsite',
        );
        await tester.pump();
        await tester.tap(find.byKey(saveButton));
        await tester.pump();
        expect(calls.order, ['save'], reason: 'no reminder, so no asking');
        expect(calls.saved.single, (
          kind: WhenFor.note,
          day: thursday,
          minute: 1080,
          alert: false,
          title: 'Plan the offsite',
          repeat: null,
        ));
      }, variant: variant);

      testWidgets('a time that passes while When is open is not saved', (
        tester,
      ) async {
        var now = DateTime(2025, 11, 19, 8, 58);
        final calls = await pumpWhen(
          tester,
          phone: phone,
          dated: false,
          now: () => now,
        );
        expect(lineText(tester), isNull);
        now = DateTime(2025, 11, 19, 9, 1);
        await tester.tap(find.byKey(saveButton));
        await tester.pump();
        expect(calls.saved, isEmpty);
        expect(calls.asked, 0);
        expect(lineText(tester), 'That time has passed.');
      }, variant: variant);

      testWidgets('after the last quick time, a new time starts tomorrow', (
        tester,
      ) async {
        await pumpWhen(
          tester,
          phone: phone,
          dated: false,
          now: () => DateTime(2025, 11, 19, 18, 30),
        );
        expect(lit(tester, day(thursday)), isTrue);
        expect(lit(tester, time(540)), isTrue);
        expect(enabled(tester, saveButton), isTrue);
      }, variant: variant);

      testWidgets('a device line sits above the button', (tester) async {
        await pumpWhen(
          tester,
          phone: phone,
          notice: MayComeLateLine(onAllow: () {}),
        );
        final line = tester.getRect(
          find.text('Reminders may come late on this phone.'),
        );
        expect(
          line.bottom,
          lessThan(tester.getRect(find.byKey(saveButton)).top),
        );
      }, variant: variant);

      testWidgets('the date button draws the plain calendar', (tester) async {
        await pumpWhen(tester, phone: phone);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('when-month')),
            matching: findKapyIcon(ReminderIcons.calendar),
          ),
          findsOneWidget,
        );
      }, variant: variant);
    });
  }

  group('on a phone', () {
    testWidgets('a new time names its outcome on the button: Remind me with '
        'Remind me on, Set for with it off', (tester) async {
      await pumpWhen(tester);
      expect(find.text('Remind me Fri 21 at 9:00'), findsOneWidget);
      expect(find.text('Other…'), findsOneWidget);
      await tester.tap(find.byKey(day(today)));
      await tester.pump();
      expect(find.text('Remind me today at 9:00'), findsOneWidget);
      await tester.tap(find.byKey(remindRow));
      await tester.tap(find.byKey(time(720)));
      await tester.pump();
      expect(find.text('Set for today at 12:00'), findsOneWidget);
      expect(find.text('Save'), findsNothing);
    });

    testWidgets('the 12-hour clock writes the chips and the button its way', (
      tester,
    ) async {
      await pumpWhen(tester, use24Hour: false, dark: false);
      for (final chip in ['9 AM', '12 PM', '3 PM', '6 PM']) {
        expect(find.text(chip), findsOneWidget);
      }
      expect(find.text('Remind me Fri 21 at 9:00 AM'), findsOneWidget);
    });

    testWidgets('a change to the device clock shows at once', (tester) async {
      await pumpWhen(tester);
      expect(find.text('Remind me Fri 21 at 9:00'), findsOneWidget);
      RegionTime.current.value = const RegionTime(use24Hour: false);
      await tester.pump();
      expect(find.text('Remind me Fri 21 at 9:00 AM'), findsOneWidget);
      expect(find.text('3 PM'), findsOneWidget);
    });

    testWidgets('the wheel keeps a stored 9:07 until its minutes move', (
      tester,
    ) async {
      final calls = await pumpWhen(
        tester,
        current: (day: friday, minute: 9 * 60 + 7, alert: true),
      );
      expect(lit(tester, other), isTrue);
      expect(find.text('9:07'), findsOneWidget);
      await tester.tap(find.byKey(other));
      await tester.pump();
      expect(find.byKey(const ValueKey('when-wheel')), findsOneWidget);
      await tester.timedDrag(
        find.byKey(const ValueKey('when-wheel-hour')),
        const Offset(0, -36),
        const Duration(milliseconds: 800),
      );
      await tester.pumpAndSettle();
      expect(find.text('10:07'), findsOneWidget);
      await tester.tap(find.byKey(saveButton));
      await tester.pump();
      expect(calls.saved.last.minute, 10 * 60 + 7);
      await tester.timedDrag(
        find.byKey(const ValueKey('when-wheel-minute')),
        const Offset(0, -36),
        const Duration(milliseconds: 800),
      );
      await tester.pumpAndSettle();
      expect(find.text('10:10'), findsOneWidget);
    });

    testWidgets('a minute near the hour opens the wheel on :55, not :00', (
      tester,
    ) async {
      await pumpWhen(
        tester,
        current: (day: friday, minute: 9 * 60 + 58, alert: true),
      );
      await tester.tap(find.byKey(other));
      await tester.pump();
      final wheel = tester.widget<ListWheelScrollView>(
        find.descendant(
          of: find.byKey(const ValueKey('when-wheel-minute')),
          matching: find.byType(ListWheelScrollView),
          matchRoot: true,
        ),
      );
      expect(
        (wheel.controller! as FixedExtentScrollController).selectedItem,
        11,
      );
    });

    testWidgets('Other… opens the wheel in place and the fifth chip holds '
        'its time', (tester) async {
      await pumpWhen(tester);
      await tester.tap(find.byKey(other));
      await tester.pump();
      expect(lit(tester, other), isTrue);
      expect(lit(tester, time(540)), isFalse);
      await tester.timedDrag(
        find.byKey(const ValueKey('when-wheel-hour')),
        const Offset(0, -36),
        const Duration(milliseconds: 800),
      );
      await tester.pumpAndSettle();
      expect(find.text('Remind me Fri 21 at 10:00'), findsOneWidget);
      await tester.tap(find.byKey(time(720)));
      await tester.pump();
      expect(find.byKey(const ValueKey('when-wheel')), findsNothing);
      expect(lit(tester, time(720)), isTrue);
      expect(find.text('Other…'), findsOneWidget);
    });

    testWidgets('the wheel turns to PM on a 12-hour clock', (tester) async {
      await pumpWhen(tester, use24Hour: false);
      await tester.tap(find.byKey(other));
      await tester.pump();
      await tester.timedDrag(
        find.byKey(const ValueKey('when-wheel-half')),
        const Offset(0, -36),
        const Duration(milliseconds: 800),
      );
      await tester.pumpAndSettle();
      expect(find.text('Remind me Fri 21 at 9:00 PM'), findsOneWidget);
    });
  });

  group('on a desktop', () {
    final desktop = TargetPlatformVariant.only(TargetPlatform.macOS);

    testWidgets('a new time saves with Save, Remind me on or off', (
      tester,
    ) async {
      await pumpWhen(tester, phone: false);
      expect(find.text('Save'), findsOneWidget);
      await tester.tap(find.byKey(remindRow));
      await tester.pump();
      expect(find.text('Save'), findsOneWidget);
    }, variant: desktop);

    for (final dark in [true, false]) {
      testWidgets('is M4\'s popover: 356 wide on thick glass, solid off '
          'macOS 26, with 32 chips and buttons '
          '(${dark ? 'dark' : 'light'})', (tester) async {
        await pumpWhen(tester, phone: false, dark: dark);
        final popover = find.byKey(const ValueKey('when-popover'));
        final glass = tester.widget<FloatingGlass>(popover);
        expect(glass.role, GlassRole.thick);
        expect(glass.look, GlassLook.solid);
        expect(glass.radius, AppRadii.menu);
        expect(tester.getSize(popover).width, 356);
        expect(find.text('Type 9 or 19:30'), findsOneWidget);
        expect(find.byKey(other), findsNothing);
        expect(tester.getSize(find.byKey(time(540))).height, 32);
        expect(tester.getSize(find.byKey(saveButton)).height, 32);
      }, variant: desktop);
    }

    testWidgets('typing a time lights the chip that matches it', (
      tester,
    ) async {
      await pumpWhen(tester, phone: false);
      await tester.enterText(find.byType(TextField), '15');
      await tester.pump();
      expect(lit(tester, time(900)), isTrue);
      expect(lit(tester, time(540)), isFalse);
      await tester.enterText(find.byType(TextField), '1930');
      await tester.pump();
      for (final minute in [540, 720, 900, 1080]) {
        expect(lit(tester, time(minute)), isFalse);
      }
      await tester.tap(find.byKey(time(720)));
      await tester.pump();
      expect(find.text('12:00'), findsNWidgets(2));
    }, variant: desktop);

    testWidgets('a 12-hour clock types and lights the same way', (
      tester,
    ) async {
      await pumpWhen(tester, phone: false, use24Hour: false, dark: false);
      expect(find.text('Type 9 or 7:30 pm'), findsOneWidget);
      expect(find.text('9:00 AM'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '3 pm');
      await tester.pump();
      expect(lit(tester, time(900)), isTrue);
    }, variant: desktop);

    testWidgets('Return saves, asking first', (tester) async {
      final calls = await pumpWhen(tester, phone: false);
      await tester.tap(find.byKey(day(today)));
      await tester.enterText(find.byType(TextField), '7:30 pm');
      await tester.pump();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(calls.order, ['ask', 'save']);
      expect(calls.saved.single.minute, 19 * 60 + 30);
    }, variant: desktop);

    testWidgets('a typed time that is none cannot be saved', (tester) async {
      final calls = await pumpWhen(tester, phone: false);
      await tester.enterText(find.byType(TextField), 'soon');
      await tester.pump();
      expect(enabled(tester, saveButton), isFalse);
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(calls.saved, isEmpty);
    }, variant: desktop);

    testWidgets('Escape closes without asking', (tester) async {
      final calls = await pumpWhen(tester, phone: false);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(calls.cancelled, 1);
      expect(calls.asked, 0);
    }, variant: desktop);
  });

  group('Repeat', () {
    const repeatRow = ValueKey('when-repeat');
    final iOS = TargetPlatformVariant.only(TargetPlatform.iOS);
    final macOS = TargetPlatformVariant.only(TargetPlatform.macOS);

    Future<void> tapKey(WidgetTester tester, String key) async {
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
    }

    testWidgets('a task has a Repeat row reading Never; a note has none', (
      tester,
    ) async {
      await pumpWhen(tester, kind: WhenFor.note);
      expect(find.byKey(repeatRow), findsNothing);
      await pumpWhen(tester, kind: WhenFor.task);
      expect(find.byKey(repeatRow), findsOneWidget);
      expect(find.text('Never'), findsOneWidget);
    }, variant: iOS);

    testWidgets('its page names the choices after the day picked, and a '
        'choice says what will happen on the button', (tester) async {
      final calls = await pumpWhen(tester, kind: WhenFor.task);
      await tester.tap(find.byKey(repeatRow));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('repeat-page')), findsOneWidget);
      for (final words in [
        'Never',
        'Every day',
        'Every weekday',
        'Every week on Friday',
        'Every month on the 21st',
        'Every year on 21 November',
        'Custom…',
      ]) {
        expect(find.text(words), findsOneWidget, reason: words);
      }
      await tapKey(tester, 'repeat-day');
      expect(find.byKey(const ValueKey('repeat-page')), findsNothing);
      expect(find.text('Every day'), findsOneWidget);
      expect(find.text('Remind me every day at 9:00'), findsOneWidget);
      await tester.tap(find.byKey(saveButton));
      await tester.pump();
      expect(calls.saved.single.repeat, TaskRepeat.daily(friday));
      expect(calls.saved.single.day, friday);
    }, variant: iOS);

    testWidgets('a preset follows a new day, since When changes the series', (
      tester,
    ) async {
      final calls = await pumpWhen(tester, kind: WhenFor.task);
      await tester.tap(find.byKey(repeatRow));
      await tester.pumpAndSettle();
      await tapKey(tester, 'repeat-week');
      expect(find.text('Every Friday'), findsOneWidget);
      await tester.tap(find.byKey(day(thursday)));
      await tester.pump();
      expect(find.text('Every Thursday'), findsOneWidget);
      await tester.tap(find.byKey(saveButton));
      await tester.pump();
      final rule = calls.saved.single.repeat!;
      expect(rule.days, [DateTime.thursday]);
      expect(rule.start, thursday);
    }, variant: iOS);

    testWidgets('Custom: every 2 weeks on Monday and Friday, its chips read '
        'in full, and the summary says it all', (tester) async {
      final calls = await pumpWhen(tester, kind: WhenFor.task);
      await tester.tap(find.byKey(repeatRow));
      await tester.pumpAndSettle();
      await tapKey(tester, 'repeat-custom');
      expect(find.byKey(const ValueKey('repeat-custom-page')), findsOneWidget);
      await tapKey(tester, 'repeat-interval-more');
      expect(
        tester.getSemantics(find.byKey(const ValueKey('repeat-weekday-1'))),
        isSemantics(label: 'Monday', isButton: true, hasTapAction: true),
      );
      await tapKey(tester, 'repeat-weekday-1');
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('repeat-summary'))).data,
        'Every 2 weeks on Monday and Friday',
      );
      // One day always stays picked.
      await tapKey(tester, 'repeat-weekday-1');
      await tapKey(tester, 'repeat-weekday-5');
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('repeat-summary'))).data,
        'Every 2 weeks on Friday',
      );
      await tapKey(tester, 'repeat-ends-After');
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('repeat-summary'))).data,
        'Every 2 weeks on Friday, 5 times',
      );
      await tapKey(tester, 'repeat-done');
      expect(find.text('Every 2 weeks on Friday'), findsOneWidget);
      await tester.tap(find.byKey(saveButton));
      await tester.pump();
      final rule = calls.saved.single.repeat!;
      expect(rule.interval, 2);
      expect(rule.endsAfter, 5);
    }, variant: iOS);

    testWidgets('a custom week without the day picked starts on its first '
        'date, and says so', (tester) async {
      final calls = await pumpWhen(
        tester,
        kind: WhenFor.task,
        repeat: TaskRepeat(
          every: RepeatEvery.week,
          days: [DateTime.monday],
          start: friday,
        ),
      );
      expect(lineText(tester), 'First on Mon 24 Nov');
      await tester.tap(find.byKey(saveButton));
      await tester.pump();
      expect(calls.saved.single.day, DateTime(2025, 11, 24));
    }, variant: iOS);

    testWidgets('opened at Repeat, a phone shows its page', (tester) async {
      await pumpWhen(
        tester,
        kind: WhenFor.task,
        repeat: TaskRepeat.daily(friday),
        current: (day: friday, minute: 540, alert: true),
        atRepeat: true,
      );
      expect(find.byKey(const ValueKey('repeat-page')), findsOneWidget);
      await tapKey(tester, 'repeat-back');
      expect(find.byKey(const ValueKey('when-sheet')), findsOneWidget);
    }, variant: iOS);

    testWidgets("Repeat's way back reads in the orange words colour, which "
        'has the contrast of text, not the accent', (tester) async {
      // Light, where the accent and its words differ; in dark they are one.
      await pumpWhen(
        tester,
        dark: false,
        kind: WhenFor.task,
        repeat: TaskRepeat.daily(friday),
        current: (day: friday, minute: 540, alert: true),
        atRepeat: true,
      );
      final back = find.byKey(const ValueKey('repeat-back'));
      final palette = tester.element(back).palette;
      expect(palette.accentText, isNot(palette.accent));
      final words = tester.widget<Text>(
        find.descendant(of: back, matching: find.byType(Text)),
      );
      expect(words.style!.color, palette.accentText);
    }, variant: iOS);

    testWidgets('on a desktop Repeat is a menu, ticked at the choice, with '
        'Custom… swapping the popover', (tester) async {
      final calls = await pumpWhen(
        tester,
        phone: false,
        kind: WhenFor.task,
        repeat: TaskRepeat.daily(friday),
      );
      expect(find.text('Every day'), findsOneWidget);
      await tester.tap(find.byKey(repeatRow));
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.byKey(const ValueKey('repeat-day'))),
        isSemantics(isSelected: true),
      );
      await tapKey(tester, 'repeat-weekday');
      expect(find.text('Every weekday'), findsOneWidget);
      await tester.tap(find.byKey(repeatRow));
      await tester.pumpAndSettle();
      await tapKey(tester, 'repeat-custom');
      expect(find.byKey(const ValueKey('repeat-custom-page')), findsOneWidget);
      expect(find.byKey(saveButton), findsNothing);
      expect(
        find.byWidgetPredicate((w) => w is Tooltip && w.message == 'Saturday'),
        findsOneWidget,
      );
      await tapKey(tester, 'repeat-back');
      await tester.tap(find.byKey(saveButton));
      await tester.pump();
      expect(
        calls.saved.single.repeat,
        TaskRepeat.weekdays(friday, weekStart: DateTime.monday),
      );
    }, variant: macOS);

    testWidgets('Never stops it', (tester) async {
      final calls = await pumpWhen(
        tester,
        kind: WhenFor.task,
        repeat: TaskRepeat.daily(friday),
        current: (day: friday, minute: 540, alert: true),
      );
      await tester.tap(find.byKey(repeatRow));
      await tester.pumpAndSettle();
      await tapKey(tester, 'repeat-never');
      await tester.tap(find.byKey(saveButton));
      await tester.pump();
      expect(calls.saved.single.repeat, isNull);
    }, variant: iOS);

    group('goldens', () {
      setUpAll(loadTestFonts);
      for (final dark in [true, false]) {
        final shade = dark ? 'dark' : 'light';
        testWidgets('a phone\'s Repeat page, $shade', (tester) async {
          await pumpWhen(
            tester,
            dark: dark,
            kind: WhenFor.task,
            repeat: TaskRepeat.weekly(friday),
            atRepeat: true,
          );
          await expectLater(
            find.byType(WhenPicker),
            matchesGoldenFile('goldens/when_repeat_page_phone_$shade.png'),
          );
        }, variant: iOS);
        testWidgets('a phone\'s Custom, $shade', (tester) async {
          await pumpWhen(
            tester,
            dark: dark,
            kind: WhenFor.task,
            repeat: TaskRepeat(
              every: RepeatEvery.week,
              interval: 2,
              days: [1, 4],
              start: thursday,
              endsAfter: 6,
            ),
            atRepeat: true,
          );
          await tapKey(tester, 'repeat-custom');
          await expectLater(
            find.byType(WhenPicker),
            matchesGoldenFile('goldens/when_repeat_custom_phone_$shade.png'),
          );
        }, variant: iOS);
        testWidgets('a desktop\'s When with Repeat, $shade', (tester) async {
          await pumpWhen(
            tester,
            phone: false,
            dark: dark,
            kind: WhenFor.task,
            repeat: TaskRepeat.weekly(friday),
            current: (day: friday, minute: 16 * 60, alert: true),
          );
          await expectLater(
            find.byType(WhenPicker),
            matchesGoldenFile('goldens/when_repeat_desktop_$shade.png'),
          );
        }, variant: macOS);
      }
    });
  });
}
