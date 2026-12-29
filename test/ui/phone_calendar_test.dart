import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_oauth.dart';
import 'package:kapy_notes/core/haptics.dart';
import 'package:kapy_notes/core/permissions.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/ui/calendar/calendar_memory.dart';
import 'package:kapy_notes/ui/calendar/calendar_parts.dart';
import 'package:kapy_notes/ui/calendar/phone_calendar.dart';
import 'package:kapy_notes/ui/calendars_pane.dart' show CalendarScope;
import 'package:material_ui/material_ui.dart';

import '../calendar/agenda_fixtures.dart';
import '../calendar/calendar_fakes.dart';
import '../support/haptics.dart';
import '../support/whole_words.dart';
import '../test_fonts.dart';
import 'calendar_harness.dart';

void main() {
  setUpAll(loadTestFonts);

  Finder key(String name) => find.byKey(ValueKey(name));
  Finder cell(int month, int day) => key('phone-calendar-day-2026-$month-$day');
  double x(WidgetTester tester, Finder f) => tester.getCenter(f).dx;
  double y(WidgetTester tester, Finder f) => tester.getTopLeft(f).dy;

  /// The days the strip shows, left to right.
  List<int> strip(WidgetTester tester) {
    final cells =
        find
            .descendant(
              of: key('phone-calendar-week'),
              matching: find.byWidgetPredicate(
                (w) =>
                    w.key is ValueKey<String> &&
                    (w.key! as ValueKey<String>).value.startsWith(
                      'phone-calendar-day-2',
                    ),
              ),
            )
            .evaluate()
            .map((e) => e.widget.key! as ValueKey<String>)
            .toList()
          ..sort(
            (a, b) =>
                x(tester, find.byKey(a)).compareTo(x(tester, find.byKey(b))),
          );
    return [for (final k in cells) int.parse(k.value.split('-').last)];
  }

  group('the tab', () {
    testWidgets('"Calendar", the month as a filled button, the week from '
        'Monday in letters with today\'s in orange, "Today" in orange with '
        "the whole date, and the day as one list in the panel's order", (
      tester,
    ) async {
      final source = await boardSource(tester);
      await pumpPhoneCalendar(tester, source: source);

      expect(find.text('Calendar'), findsOneWidget);
      expect(find.text('December'), findsOneWidget);
      expect(key('phone-calendar-month-grid'), findsNothing);
      expect(strip(tester), [7, 8, 9, 10, 11, 12, 13]);
      expect(find.text('M'), findsOneWidget, reason: 'weekday letters');
      expect(find.text('Mon'), findsNothing);
      final palette = tester.element(cell(12, 10)).palette;
      Color colourIn(Finder of, String text) => tester
          .widget<Text>(find.descendant(of: of, matching: find.text(text)))
          .style!
          .color!;
      expect(
        colourIn(cell(12, 10), 'T'),
        palette.accentText,
        reason: "today's letter in orange",
      );
      expect(colourIn(cell(12, 11), 'F'), palette.textTertiary);
      expect(
        colourIn(cell(12, 7), '7'),
        palette.textTertiary,
        reason: 'a day that is over',
      );
      expect(colourIn(cell(12, 11), '11'), palette.textPrimary);
      expect(
        tester.widget<Text>(find.text('Today')).style!.color,
        palette.accentText,
      );
      expect(find.text('Thursday 10 December'), findsOneWidget);
      final month = tester.widget<Container>(
        find
            .descendant(
              of: key('phone-calendar-month'),
              matching: find.byType(Container),
            )
            .first,
      );
      expect(
        (month.decoration! as BoxDecoration).color,
        palette.trackBackground,
        reason: 'the month is a filled button',
      );
      expect(
        tester.getSemantics(cell(12, 10)),
        matchesSemantics(
          label: 'Thursday 10 December, today, 10 things',
          isButton: true,
          isSelected: true,
          hasSelectedState: true,
          hasTapAction: true,
        ),
      );

      expect(find.text('Today'), findsOneWidget);
      expect(find.text('All day'), findsOneWidget);
      expect(find.text('Anytime'), findsOneWidget);
      final order = [
        find.text("Ana's birthday"),
        find.text('Review KAP-598'),
        find.text('Standup'),
        find.text('Pricing review with Arjun'),
        find.text('Send the deck'),
        find.text('Design review: Calendar'),
        find.text('Hiring panel'),
      ];
      for (var i = 1; i < order.length; i++) {
        expect(
          y(tester, order[i]),
          greaterThan(y(tester, order[i - 1])),
          reason: '$i',
        );
      }
      expect(find.text('in 20 min'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, variant: onPhones);

    testWidgets('a Sunday-first region starts the week on Sunday, on a '
        '12-hour clock', (tester) async {
      final source = await boardSource(tester);
      await pumpPhoneCalendar(tester, source: source, region: sunday12);
      expect(strip(tester), [6, 7, 8, 9, 10, 11, 12]);
      expect(find.textContaining('AM'), findsWidgets);
    }, variant: onIPhone);

    testWidgets('a day in the strip shows that day, and a swipe goes a week '
        'on or back', (tester) async {
      final source = await boardSource(tester);
      final (:memory, log: _) = await pumpPhoneCalendar(tester, source: source);
      await tester.tap(cell(12, 12));
      await tester.pumpAndSettle();
      expect(memory.day, DateTime(2026, 12, 12));
      expect(find.text('Saturday'), findsOneWidget);
      expect(find.text('Standup'), findsNothing);

      await tester.fling(
        key('phone-calendar-week'),
        const Offset(-300, 0),
        1000,
      );
      await tester.pumpAndSettle();
      expect(memory.day, DateTime(2026, 12, 19));
      expect(strip(tester), [14, 15, 16, 17, 18, 19, 20]);

      await tester.fling(
        key('phone-calendar-week'),
        const Offset(300, 0),
        1000,
      );
      await tester.pumpAndSettle();
      expect(strip(tester), [7, 8, 9, 10, 11, 12, 13]);
    }, variant: onPhones);

    testWidgets("at the largest text, the week, the day's meetings, the "
        'month and the way between them keep their words whole', (
      tester,
    ) async {
      // A phone's largest text, with Kapy Notes' own Large on top.
      tester.platformDispatcher.textScaleFactorTestValue = 3.1 * 1.2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final source = await boardSource(tester);
      await pumpPhoneCalendar(tester, source: source);
      expect(find.text('in 20 min'), findsOneWidget);
      expect(find.text('Anytime'), findsOneWidget);
      expect(cutWords(tester), isEmpty);
      expect(tester.takeException(), isNull);

      await tester.tap(key('phone-calendar-month'));
      await tester.pumpAndSettle();
      expect(key('phone-calendar-month-grid'), findsOneWidget);
      expect(cutWords(tester), isEmpty);
      expect(tester.takeException(), isNull);
    }, variant: onPhones);

    testWidgets('the month opens from its name over the day, and closes once '
        "a day is picked, the strip then showing that day's week", (
      tester,
    ) async {
      final source = await boardSource(tester);
      final (:memory, log: _) = await pumpPhoneCalendar(tester, source: source);
      expect(
        tester.getSemantics(key('phone-calendar-month')),
        matchesSemantics(
          label: 'Show the month',
          isButton: true,
          hasExpandedState: true,
          hasTapAction: true,
        ),
      );
      await tester.tap(key('phone-calendar-month'));
      await tester.pumpAndSettle();
      expect(key('phone-calendar-month-grid'), findsOneWidget);
      expect(key('phone-calendar-week'), findsNothing);
      // Monday 30 November to Sunday 10 January: six whole weeks, as every
      // month has, so turning never changes its height.
      expect(cell(11, 30), findsOneWidget);
      expect(
        find.byKey(const ValueKey('phone-calendar-day-2027-1-10')),
        findsOneWidget,
      );
      expect(cell(11, 29), findsNothing);
      expect(
        y(tester, key('phone-calendar-month-grid')),
        lessThan(y(tester, find.text('Today'))),
      );

      await tester.tap(cell(12, 24));
      await tester.pumpAndSettle();
      expect(memory.day, DateTime(2026, 12, 24));
      expect(key('phone-calendar-month-grid'), findsNothing);
      expect(strip(tester), [21, 22, 23, 24, 25, 26, 27]);

      await tester.tap(key('phone-calendar-month'));
      await tester.pumpAndSettle();
      await tester.tap(key('phone-calendar-month'));
      await tester.pumpAndSettle();
      expect(key('phone-calendar-month-grid'), findsNothing);
      expect(memory.day, DateTime(2026, 12, 24));
    }, variant: onPhones);

    group('turning the month (KAP-1059)', () {
      Finder day(int year, int month, int date) =>
          key('phone-calendar-day-$year-$month-$date');
      String title(WidgetTester tester) => tester
          .widget<Text>(
            find.descendant(
              of: key('phone-calendar-month'),
              matching: find.byType(Text),
            ),
          )
          .data!;
      Future<void> open(WidgetTester tester) async {
        await tester.tap(key('phone-calendar-month'));
        await tester.pumpAndSettle();
      }

      testWidgets('the arrows turn it, the name follows with the year '
          'outside this one, no day is picked, and Today comes back', (
        tester,
      ) async {
        final source = await boardSource(tester);
        final (:memory, log: _) = await pumpPhoneCalendar(
          tester,
          source: source,
        );
        await open(tester);
        expect(title(tester), 'December');
        expect(key('phone-calendar-month-today'), findsNothing);
        final back = key('phone-calendar-month-back');
        final on = key('phone-calendar-month-on');
        for (final arrow in [back, on]) {
          expect(tester.getSize(arrow).height, greaterThanOrEqualTo(44));
        }
        expect(tester.getSemantics(on).label, 'Next month, January 2027');

        expect(find.text("Ana's birthday"), findsOneWidget);
        await tester.tap(on);
        await tester.pumpAndSettle();
        expect(title(tester), 'January 2027');
        expect(day(2027, 1, 31), findsOneWidget);
        expect(memory.day, DateTime(2026, 12, 10), reason: 'no day picked');
        expect(
          find.text("Ana's birthday"),
          findsOneWidget,
          reason: "the day's list keeps its meetings",
        );
        expect(key('phone-calendar-month-grid'), findsOneWidget);

        await tester.tap(back);
        await tester.pumpAndSettle();
        await tester.tap(back);
        await tester.pumpAndSettle();
        expect(title(tester), 'November');
        expect(memory.day, DateTime(2026, 12, 10));

        await tester.tap(key('phone-calendar-month-today'));
        await tester.pumpAndSettle();
        expect(title(tester), 'December');
        expect(memory.day, DateTime(2026, 12, 10));
        expect(key('phone-calendar-month-today'), findsNothing);
        expect(key('phone-calendar-month-grid'), findsOneWidget);

        // Picked from a month turned to, the day closes the month.
        await tester.tap(on);
        await tester.pumpAndSettle();
        await tester.tap(day(2027, 1, 20));
        await tester.pumpAndSettle();
        expect(memory.day, DateTime(2027, 1, 20));
        expect(key('phone-calendar-month-grid'), findsNothing);
        expect(title(tester), 'January 2027');
        await open(tester);
        expect(title(tester), 'January 2027');
        expect(key('phone-calendar-month-today'), findsOneWidget);
      }, variant: onPhones);

      testWidgets('a swipe follows the finger with the next month beside, '
          'turns past halfway or on a flick, and springs back short of it', (
        tester,
      ) async {
        final source = await boardSource(tester);
        final (:memory, log: _) = await pumpPhoneCalendar(
          tester,
          source: source,
        );
        await open(tester);
        final pages = key('phone-calendar-month-pages');
        final width = tester.getSize(pages).width;
        final height = tester.getSize(pages).height;

        final drag = await tester.startGesture(tester.getCenter(pages));
        for (var step = 0; step < 7; step++) {
          await drag.moveBy(Offset(-width * 0.1, 0));
          await tester.pump(const Duration(milliseconds: 50));
        }
        expect(day(2027, 1, 18), findsOneWidget, reason: 'mid-swipe');
        expect(tester.getCenter(day(2027, 1, 18)).dx, lessThan(width));
        expect(title(tester), 'December', reason: 'not turned yet');
        // Held still, then let go past halfway.
        await tester.pump(const Duration(milliseconds: 300));
        await drag.up();
        await tester.pumpAndSettle();
        expect(title(tester), 'January 2027');
        expect(memory.day, DateTime(2026, 12, 10));
        expect(tester.getSize(pages).height, height, reason: 'no jump');

        await tester.timedDrag(
          pages,
          Offset(width * 0.2, 0),
          const Duration(seconds: 1),
        );
        await tester.pumpAndSettle();
        expect(title(tester), 'January 2027', reason: 'short of halfway');

        await tester.fling(pages, Offset(width * 0.2, 0), 1000);
        await tester.pumpAndSettle();
        expect(title(tester), 'December', reason: 'a flick');
        expect(tester.takeException(), isNull);
      }, variant: onIPhone);

      testWidgets("the month turned to loads its own meetings' dots", (
        tester,
      ) async {
        final source = await boardSource(
          tester,
          events: [
            ...boardMeetings(),
            meeting(
              workCalendar,
              'offsite',
              'Offsite',
              DateTime(2027, 1, 20, 10),
              const Duration(hours: 2),
            ),
          ],
        );
        await pumpPhoneCalendar(tester, source: source);
        await open(tester);
        await tester.tap(key('phone-calendar-month-on'));
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        expect(
          tester.getSemantics(day(2027, 1, 20)).label,
          contains('1 thing'),
        );
      }, variant: onIPhone);

      testWidgets('right to left, the month after comes from the left and '
          'the arrows point the way they go', (tester) async {
        final source = await boardSource(tester);
        final memory = CalendarMemory(now: () => calendarNow);
        await pumpCalendar(
          tester,
          size: const Size(393, 852),
          Directionality(
            textDirection: TextDirection.rtl,
            child: PhoneCalendar(
              memory: memory,
              source: source,
              agenda: boardAgenda().agenda,
              actions: ActionLog().actions,
              now: () => calendarNow,
            ),
          ),
        );
        await open(tester);
        final on = key('phone-calendar-month-on');
        final back = key('phone-calendar-month-back');
        expect(x(tester, on), lessThan(x(tester, back)));
        final pages = key('phone-calendar-month-pages');
        await tester.fling(pages, const Offset(80, 0), 1000);
        await tester.pumpAndSettle();
        expect(title(tester), 'January 2027');
      }, variant: onIPhone);

      testWidgets('each month turned to is felt once as a selection tick, '
          'and never with Touch feedback off or during a call', (tester) async {
        addTearDown(() => Haptics.on = true);
        final source = await boardSource(tester);
        await pumpPhoneCalendar(tester, source: source);
        await open(tester);
        final pages = key('phone-calendar-month-pages');

        var felt = listenForHaptics(busy: false);
        await tester.fling(pages, const Offset(-80, 0), 1000);
        await tester.pumpAndSettle();
        await tester.tap(key('phone-calendar-month-back'));
        await tester.pumpAndSettle();
        expect(title(tester), 'December');
        expect(felt, [Felt.selection, Felt.selection]);

        Haptics.on = false;
        await tester.fling(pages, const Offset(-80, 0), 1000);
        await tester.pumpAndSettle();
        await tester.tap(key('phone-calendar-month-back'));
        await tester.pumpAndSettle();
        expect(title(tester), 'December');
        expect(felt, hasLength(2), reason: 'Touch feedback off');

        Haptics.on = true;
        felt = listenForHaptics(busy: true);
        await tester.tap(key('phone-calendar-month-on'));
        await tester.pumpAndSettle();
        expect(title(tester), 'January 2027');
        expect(felt, isEmpty, reason: 'during a call');
      }, variant: onAndroid);

      testWidgets('with less motion an arrow turns at once', (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );
        final source = await boardSource(tester);
        await pumpPhoneCalendar(tester, source: source);
        await open(tester);
        await tester.tap(key('phone-calendar-month-on'));
        await tester.pump();
        expect(title(tester), 'January 2027', reason: 'on the first frame');
      }, variant: onIPhone);

      testWidgets('at the largest text it fits, its targets still 44', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = 2.35;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final source = await boardSource(tester);
        await pumpPhoneCalendar(tester, source: source);
        await open(tester);
        await tester.tap(key('phone-calendar-month-on'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        for (final target in [
          'phone-calendar-month-back',
          'phone-calendar-month-on',
          'phone-calendar-month-today',
        ]) {
          expect(
            tester.getSize(key(target)).height,
            greaterThanOrEqualTo(44),
            reason: target,
          );
        }
        expect(cutWords(tester), isEmpty);
      }, variant: onIPhone);
    });

    for (final brightness in Brightness.values) {
      testWidgets(
        'in ${brightness.name} an all-day meeting is its calendar\'s tint '
        'with its bar, as on the grid, apart from the page, its words at '
        '4.5:1; one that is over stands off the grey page, its words at 4.5:1',
        (tester) async {
          final source = await boardSource(tester);
          await pumpPhoneCalendar(
            tester,
            source: source,
            brightness: brightness,
          );
          final words = find.text("Ana's birthday");
          final chip = find.ancestor(
            of: words,
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Container &&
                  w.decoration is BoxDecoration &&
                  (w.decoration! as BoxDecoration).borderRadius != null,
            ),
          );
          final bar = tester
              .widget<ColoredBox>(
                find.descendant(
                  of: chip.first,
                  matching: find.byType(ColoredBox),
                ),
              )
              .color;
          final palette = tester.element(chip.first).palette;
          final fill =
              (tester.widget<Container>(chip.first).decoration!
                      as BoxDecoration)
                  .color!;
          expect(fill, eventFill(bar, palette));
          expect(fill, isNot(palette.sidebarBackground));
          final ink = tester.widget<Text>(words).style!.color!;
          expect(ink, eventInk(bar, palette));
          final (hi, lo) = (ink.computeLuminance(), fill.computeLuminance());
          expect(
            (math.max(hi, lo) + 0.05) / (math.min(hi, lo) + 0.05),
            greaterThanOrEqualTo(4.5),
          );

          double contrast(Color a, Color b) {
            final x = a.computeLuminance(), y = b.computeLuminance();
            return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
          }

          final standup = find.text('Standup');
          final over = tester.widget<Container>(
            find
                .ancestor(
                  of: standup,
                  matching: find.byWidgetPredicate(
                    (w) =>
                        w is Container &&
                        w.decoration is BoxDecoration &&
                        (w.decoration! as BoxDecoration).borderRadius != null,
                  ),
                )
                .first,
          );
          final overFill = (over.decoration! as BoxDecoration).color!;
          expect(
            contrast(overFill, palette.sidebarBackground),
            greaterThanOrEqualTo(pastWashRatio),
            reason: 'a meeting that is over keeps its block on the grey page',
          );
          expect(
            contrast(tester.widget<Text>(standup).style!.color!, overFill),
            greaterThanOrEqualTo(4.5),
          );
        },
        variant: onIPhone,
      );
    }

    testWidgets('an empty day says so', (tester) async {
      await pumpPhoneCalendar(
        tester,
        agenda: agendaOf(),
        day: DateTime(2026, 12, 20),
      );
      expect(find.text('Sunday'), findsOneWidget);
      expect(find.text('Nothing on this day'), findsOneWidget);
      expect(key('phone-calendar-to-plan-row'), findsNothing);
    }, variant: onPhones);
  });

  group('sheets', () {
    testWidgets("a meeting's Details come up as a sheet, with Join for its "
        'video link, and Meeting note leaves it for the note', (tester) async {
      final source = await boardSource(tester);
      final (memory: _, :log) = await pumpPhoneCalendar(tester, source: source);
      await tester.tap(find.text('Pricing review with Arjun'));
      await tester.pumpAndSettle();
      final sheet = key('phone-calendar-details');
      expect(sheet, findsOneWidget);
      expect(
        find.descendant(
          of: sheet,
          matching: find.text('Pricing review with Arjun'),
        ),
        findsOneWidget,
      );
      expect(key('calendar-details-join'), findsOneWidget);
      expect(key('calendar-details-back'), findsNothing);
      await tester.tap(key('calendar-details-meeting-note'));
      await tester.pumpAndSettle();
      expect(
        [for (final e in log.meetingNotes) e.title],
        ['Pricing review with Arjun'],
      );
      expect(sheet, findsNothing);
      await tester.tap(find.text('Hiring panel'));
      await tester.pumpAndSettle();
      expect(key('calendar-details-join'), findsNothing);
    }, variant: onPhones);

    testWidgets("a task opens the Tasks page's own sheet, and a long press "
        'its menu', (tester) async {
      final source = await boardSource(tester);
      final (memory: _, :log) = await pumpPhoneCalendar(tester, source: source);
      await tester.tap(find.text('Send the deck'));
      await tester.pumpAndSettle();
      expect(log.sheets, ['Send the deck']);
      expect(key('phone-calendar-details'), findsNothing);
      await tester.longPress(find.text('Send the deck'));
      await tester.pumpAndSettle();
      expect(log.menus, ['Send the deck']);
      expect(log.sheets, hasLength(1), reason: 'a long press opens no sheet');
    }, variant: onPhones);

    testWidgets('To plan is one row at the foot, its sheet listing the tasks '
        'to plan, each opening its own sheet', (tester) async {
      final source = await boardSource(tester);
      final (memory: _, :log) = await pumpPhoneCalendar(tester, source: source);
      final row = key('phone-calendar-to-plan-row');
      await tester.scrollUntilVisible(
        row,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      expect(
        find.descendant(of: row, matching: find.text('1')),
        findsOneWidget,
      );
      await tester.tap(row);
      await tester.pumpAndSettle();
      final sheet = key('phone-calendar-to-plan');
      expect(sheet, findsOneWidget);
      expect(
        find.descendant(of: sheet, matching: find.text('Book the train')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('Call with Arjun')),
        findsOneWidget,
      );
      await tester.tap(find.text('Book the train'));
      await tester.pumpAndSettle();
      expect(log.whens, isEmpty);
      expect(log.sheets, ['Book the train']);
      await tester.longPress(find.text('Book the train'));
      await tester.pumpAndSettle();
      expect(log.menus, ['Book the train']);
    }, variant: onPhones);
    testWidgets('in To plan, a note nobody named goes by its first words', (
      tester,
    ) async {
      final dentist = agendaNote(
        'dentist',
        '${Note.untitled}\nDentist on Friday\nBring the forms',
        DateTime(2026, 12, 8, 9),
      );
      await pumpPhoneCalendar(
        tester,
        source: await boardSource(tester),
        agenda: agendaOf(
          open: [agendaItem(dentist, 'Call the clinic')],
          notes: [dentist],
        ),
      );
      final row = key('phone-calendar-to-plan-row');
      await tester.scrollUntilVisible(
        row,
        200,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(row);
      await tester.pumpAndSettle();
      final sheet = key('phone-calendar-to-plan');
      expect(
        find.descendant(of: sheet, matching: find.text('Dentist on Friday')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.text(Note.untitled)),
        findsNothing,
      );
    }, variant: onPhones);
  });

  group('the first run', () {
    testWidgets("on an iPhone, while Google's page is open the card says to "
        'tick both boxes there', (tester) async {
      final signIn = FakeSignIn(
        failure: const CalendarAuthException(CalendarAuthProblem.cancelled),
      )..hold = Completer<void>();
      final source = fakeSource(
        keychain: MemorySecureStore(),
        device: FakeDeviceCalendar(),
        providers: [
          testProvider(CalendarKind.google),
          testProvider(CalendarKind.outlook),
        ],
        signIn: signIn,
        now: () => calendarNow,
      );
      addTearDown(source.dispose);
      await pumpPhoneCalendar(tester, source: source);
      await tester.tap(key('calendar-intro-google'));
      await tester.pump();
      expect(find.text("Tick both boxes on Google's page."), findsOneWidget);
      expect(find.text('Kapy Notes only reads your calendars.'), findsNothing);
      signIn.hold!.complete();
      signIn.hold = null;
      await tester.pumpAndSettle();
      expect(
        find.text('Kapy Notes only reads your calendars.'),
        findsOneWidget,
      );
    }, variant: onIPhone);

    testWidgets("on an iPhone, Use Apple Calendar leads, with Google Calendar "
        'and Outlook quiet, and one line on reading', (tester) async {
      final store = MemoryLocalStore();
      final apple = FakeDeviceCalendar();
      final source = fakeSource(
        keychain: MemorySecureStore(),
        store: store,
        device: apple,
        providers: [
          testProvider(CalendarKind.google),
          testProvider(CalendarKind.outlook),
        ],
        now: () => calendarNow,
      );
      addTearDown(source.dispose);
      await pumpPhoneCalendar(tester, source: source);

      expect(find.text('See your meetings here'), findsOneWidget);
      final use = key('calendar-intro-apple');
      expect(find.text('Use Apple Calendar'), findsOneWidget);
      expect(y(tester, use), lessThan(y(tester, key('calendar-intro-google'))));
      final google = tester.getCenter(key('calendar-intro-google'));
      final outlook = tester.getCenter(key('calendar-intro-outlook'));
      expect(
        google.dy < outlook.dy || google.dx < outlook.dx,
        isTrue,
        reason: 'Google Calendar comes before Outlook',
      );
      expect(
        find.text('Kapy Notes only reads your calendars.'),
        findsOneWidget,
      );
      expect(tester.getSize(use).height, greaterThanOrEqualTo(44));

      await tester.tap(use);
      await tester.pumpAndSettle();
      expect(apple.requests, 1);
      expect(source.prefs.deviceCalendarsOn, isTrue);

      await tester.pumpWidget(const SizedBox());
      expect(source.prefs.panelIntroSeen, isTrue);
    }, variant: onIPhone);

    testWidgets('leaving the tab after its intro marks it seen once the '
        'tab is gone, with what listens to the calendars still standing', (
      tester,
    ) async {
      final source = fakeSource(
        keychain: MemorySecureStore(),
        store: MemoryLocalStore(),
        device: FakeDeviceCalendar(),
        providers: [testProvider(CalendarKind.google)],
        now: () => calendarNow,
      );
      addTearDown(source.dispose);
      final shown = ValueNotifier(true);
      addTearDown(shown.dispose);
      await pumpCalendar(
        tester,
        size: const Size(393, 852),
        CalendarScope(
          source: source,
          child: ValueListenableBuilder(
            valueListenable: shown,
            builder: (context, on, _) {
              CalendarScope.maybeOf(context);
              return on
                  ? PhoneCalendar(
                      memory: memoryAt(calendarNow),
                      source: source,
                      agenda: boardAgenda().agenda,
                      actions: ActionLog().actions,
                      now: () => calendarNow,
                    )
                  : const SizedBox();
            },
          ),
        ),
      );
      expect(find.text('See your meetings here'), findsOneWidget);

      shown.value = false;
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(source.prefs.panelIntroSeen, isTrue);
    }, variant: onIPhone);

    testWidgets('its × puts the card away for good, the calendar coming '
        'back without it (KAP-1049)', (tester) async {
      final store = MemoryLocalStore();
      source() => fakeSource(
        keychain: MemorySecureStore(),
        store: store,
        device: FakeDeviceCalendar(),
        providers: [testProvider(CalendarKind.google)],
        now: () => calendarNow,
      );
      final first = source();
      addTearDown(first.dispose);
      await pumpPhoneCalendar(tester, source: first);
      expect(find.text('See your meetings here'), findsOneWidget);
      final close = find.byKey(const ValueKey('calendar-intro-close'));
      expect(tester.getSize(close), const Size(44, 44));
      expect(
        tester.getRect(close).right,
        lessThanOrEqualTo(
          tester
              .getRect(find.byKey(const ValueKey('calendar-panel-intro')))
              .right,
        ),
      );
      // Near its edge, as well as at its centre, the 44 pt takes the tap.
      await tester.tapAt(tester.getCenter(close) + const Offset(0, 18));
      await tester.pumpAndSettle();
      expect(find.text('See your meetings here'), findsNothing);
      expect(first.prefs.panelIntroSeen, isTrue);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      final again = source();
      addTearDown(again.dispose);
      await pumpPhoneCalendar(tester, source: again);
      expect(find.text('See your meetings here'), findsNothing);
    }, variant: onIPhone);

    testWidgets("on Android, Use this phone's calendars leads, then Outlook, "
        'and Google Calendar is not offered', (tester) async {
      final source = fakeSource(
        keychain: MemorySecureStore(),
        device: FakeDeviceCalendar(kind: CalendarKind.android),
        providers: [testProvider(CalendarKind.outlook)],
        now: () => calendarNow,
      );
      addTearDown(source.dispose);
      await pumpPhoneCalendar(tester, source: source);
      expect(find.text("Use this phone's calendars"), findsOneWidget);
      expect(key('calendar-intro-outlook'), findsOneWidget);
      expect(key('calendar-intro-google'), findsNothing);
      expect(find.text('Use Apple Calendar'), findsNothing);
    }, variant: onAndroid);

    for (final refused in [
      PermissionState.denied,
      PermissionState.restricted,
    ]) {
      testWidgets('with calendars ${refused.name}, the one way is Open '
          "Settings, to the app's own page", (tester) async {
        var opened = 0;
        final device = FakeDeviceCalendar(
          access: refused,
          kind: defaultTargetPlatform == TargetPlatform.iOS
              ? CalendarKind.apple
              : CalendarKind.android,
        );
        final source = fakeSource(
          keychain: MemorySecureStore(),
          device: device,
          providers: [testProvider(CalendarKind.outlook)],
          now: () => calendarNow,
          permissions: Permissions(
            launcher: (_) async => fail('a phone opened a link'),
            appSettings: () async => opened++,
          ),
        );
        addTearDown(source.dispose);
        await pumpPhoneCalendar(tester, source: source);
        expect(
          find.text("Kapy Notes isn't allowed to see your calendars."),
          findsOneWidget,
        );
        expect(find.text('Open Settings'), findsOneWidget);
        expect(find.text('Open System Settings'), findsNothing);
        await tester.tap(key('calendar-intro-settings'));
        await tester.pumpAndSettle();
        expect(opened, 1);
        expect(device.requests, 0);
      }, variant: onPhones);
    }
  });

  testWidgets('it reads the calendars only while the tab is up and the app '
      'is in front', (tester) async {
    final source = await boardSource(tester);
    await pumpPhoneCalendar(tester, source: source);
    expect(source.isOpen, isTrue);

    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(source.isOpen, isFalse);

    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(source.isOpen, isTrue);

    await tester.pumpWidget(const SizedBox());
    expect(source.isOpen, isFalse);
  }, variant: onPhones);
}
