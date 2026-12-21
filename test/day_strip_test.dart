import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/ui/back_forward.dart';
import 'package:kapy_notes/ui/day_strip.dart';
import 'package:material_ui/material_ui.dart';

import 'support/back_forward.dart';
import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);
  setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  // A Thursday.
  final thursday = DateTime(2026, 11, 19);

  Note note(String id, String body, DateTime edited, {DateTime? written}) =>
      Note(id: id, body: body, createdAt: written ?? edited, updatedAt: edited);

  /// Pumps the strip in [room] at most, with its month over its week, keeping
  /// the day it picks filled, and hands back every day it picked with the
  /// ids of the notes on it.
  Future<List<(DateTime, List<String>)>> pumpStrip(
    WidgetTester tester, {
    DateTime? today,
    List<Note> notes = const [],
    DateTime? picked,
    bool compact = false,
    double room = 1200,
    DateTime? Function(Note note)? ownDay,
    bool phone = false,
    ThemeData? theme,
  }) async {
    final picks = <(DateTime, List<String>)>[];
    var current = picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? KapyTheme.dark(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: room),
              child: StatefulBuilder(
                builder: (context, setState) => DayStrip(
                  place: (month, week) => Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [month, ?week],
                  ),
                  today: today ?? thursday,
                  picked: current,
                  onPick: (day, notes) => setState(() {
                    picks.add((day, [for (final note in notes) note.id]));
                    current = day;
                  }),
                  notes: notes,
                  displayTime: (at) => at,
                  firstWeekday: DateTime.monday,
                  ownDay: ownDay,
                  compact: compact,
                  phone: phone,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // The month names the days that fit, a frame after they are laid out.
    await tester.pump();
    return picks;
  }

  Finder day(int date, {int month = 11}) =>
      find.byKey(ValueKey('day-strip-2026-$month-$date'));
  Finder inMonth(int date, {int month = 11}) =>
      find.byKey(ValueKey('day-month-2026-$month-$date'));
  Finder dotsOf(Finder day) => find.descendant(
    of: day,
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is Container &&
          widget.decoration is BoxDecoration &&
          (widget.decoration! as BoxDecoration).shape == BoxShape.circle,
    ),
  );
  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  test('the week steps down from seven days to five, three and today', () {
    expect(DayStrip.daysIn(540), 7);
    expect(DayStrip.daysIn(539), 5);
    expect(DayStrip.daysIn(400), 5);
    expect(DayStrip.daysIn(399), 3);
    expect(DayStrip.daysIn(260), 3);
    expect(DayStrip.daysIn(259), 1);
    expect(DayStrip.daysIn(120), 1);
    expect(DayStrip.daysIn(119), 0);
    // A finger's arrows take 48 each.
    expect(DayStrip.daysIn(540, arrow: 48), 5);
  });

  for (final by in StepBy.values) {
    testWidgets('${by.name}: a swipe or the mouse buttons over the calendar '
        'turn it a month, as its ‹ and › do', (tester) async {
      asDesktop();
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Center(
              child: DayPicker(
                month: DateTime(2026, 11),
                today: thursday,
                filled: thursday,
                counts: (_) => const {},
                firstWeekday: DateTime.monday,
                onPicked: (_) {},
              ),
            ),
          ),
        ),
      );
      final calendar = find.byType(DayPicker);
      expect(find.textContaining('November'), findsOneWidget);

      await stepOver(tester, calendar, BackForwardStep.back, by);
      expect(find.textContaining('October'), findsOneWidget);
      await stepOver(tester, calendar, BackForwardStep.forward, by);
      await stepOver(tester, calendar, BackForwardStep.forward, by);
      expect(find.textContaining('December'), findsOneWidget);
    }, variant: TargetPlatformVariant.desktop());
  }

  for (final by in StepBy.values) {
    testWidgets('${by.name}: a swipe or the mouse buttons over the week turn '
        'it a week, as ‹ and › do', (tester) async {
      asDesktop();
      await pumpStrip(tester);
      final at = tester.getCenter(day(19));

      await stepAt(tester, at, BackForwardStep.back, by);
      for (final date in [9, 10, 11, 12, 13, 14, 15]) {
        expect(day(date), findsOneWidget, reason: '$date November');
      }
      expect(day(19), findsNothing);
      await stepAt(tester, at, BackForwardStep.forward, by);
      await stepAt(tester, at, BackForwardStep.forward, by);
      expect(day(26), findsOneWidget);
      expect(day(19), findsNothing);
    }, variant: TargetPlatformVariant.desktop());
  }

  testWidgets('seven days with today in the middle, a dot for each note up to '
      'three', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpStrip(
      tester,
      notes: [
        note('standup', 'Standup', DateTime(2026, 11, 17, 10)),
        for (var hour = 9; hour < 14; hour++)
          note('plan $hour', 'Plan', DateTime(2026, 11, 18, hour)),
        note('kickoff', 'Kickoff', DateTime(2026, 11, 2)),
      ],
    );

    for (final date in [16, 17, 18, 19, 20, 21, 22]) {
      expect(day(date), findsOneWidget, reason: '$date November');
    }
    expect(day(15), findsNothing);
    expect(day(23), findsNothing);
    expect(find.text('Nov'), findsOneWidget);
    expect(find.text('November'), findsNothing);
    expect(find.text('Thu 19'), findsOneWidget);
    expect(dotsOf(day(16)), findsNothing);
    expect(dotsOf(day(17)), findsOneWidget);
    expect(dotsOf(day(18)), findsNWidgets(3));
    expect(
      tester.getSemantics(day(18)),
      isSemantics(
        label: 'Wednesday, 18 November, 5 notes',
        isButton: true,
        isSelected: false,
      ),
    );
    expect(
      tester.getSemantics(day(19)),
      isSemantics(label: 'Today, Thursday, 19 November, No notes'),
    );
    // A day still to come is as writable as any other.
    expect(
      find.descendant(of: day(21), matching: find.byType(TextButton)),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('a note waiting for a later day has its dot there, and none on '
      'the day it was last edited', (tester) async {
    final edited = DateTime(2026, 11, 16, 10);
    await pumpStrip(
      tester,
      notes: [note('renewal', 'Renewal notes', edited)],
      ownDay: (note) => note.id == 'renewal' ? DateTime(2026, 11, 21) : null,
    );
    expect(dotsOf(day(21)), findsOneWidget);
    expect(dotsOf(day(16)), findsNothing);
  });

  testWidgets('a click picks the day, with its notes the earliest written '
      'first, and fills it', (tester) async {
    final semantics = tester.ensureSemantics();
    final picks = await pumpStrip(
      tester,
      notes: [
        note('standup', 'Standup', DateTime(2026, 11, 17, 10)),
        note('agenda', 'Agenda', DateTime(2026, 11, 17, 10)),
        note(
          'pricing',
          'Pricing ideas',
          DateTime(2026, 11, 17, 16),
          written: DateTime(2026, 11, 17, 8),
        ),
        note('renewal', 'Renewal notes', DateTime(2026, 11, 16, 9)),
      ],
      ownDay: (note) => note.id == 'renewal' ? DateTime(2026, 11, 21) : null,
    );

    await tap(tester, day(17));
    expect(picks.single.$1, DateTime(2026, 11, 17));
    expect(picks.single.$2, ['pricing', 'agenda', 'standup']);
    expect(tester.getSemantics(day(17)), isSemantics(isSelected: true));

    // A day with nothing on it is picked with no notes, for a page to
    // write it.
    await tap(tester, day(20));
    expect(picks.last.$1, DateTime(2026, 11, 20));
    expect(picks.last.$2, isEmpty);

    await tap(tester, day(21));
    expect(picks.last.$1, DateTime(2026, 11, 21));
    expect(picks.last.$2, ['renewal']);
    expect(tester.getSemantics(day(20)), isSemantics(isSelected: false));
    expect(tester.getSemantics(day(21)), isSemantics(isSelected: true));
    semantics.dispose();
  });

  group('a day picked comes to the middle (KAPY-153)', () {
    Finder on(int year, int month, int date) =>
        find.byKey(ValueKey('day-strip-$year-$month-$date'));
    List<int> shownDates(WidgetTester tester) {
      final dates = [
        for (final element
            in find
                .byWidgetPredicate(
                  (widget) =>
                      widget.key is ValueKey<String> &&
                      RegExp(
                        r'^day-strip-\d+-\d+-\d+$',
                      ).hasMatch((widget.key! as ValueKey<String>).value),
                )
                .evaluate())
          (
            tester.getCenter(find.byWidget(element.widget)).dx,
            int.parse(
              (element.widget.key! as ValueKey<String>).value.split('-').last,
            ),
          ),
      ]..sort((a, b) => a.$1.compareTo(b.$1));
      return [for (final (_, date) in dates) date];
    }

    testWidgets('with days either side, so the one before is a click away, '
        'and today comes back to the middle', (tester) async {
      await pumpStrip(tester);
      expect(shownDates(tester), [16, 17, 18, 19, 20, 21, 22]);

      await tap(tester, day(16));
      expect(shownDates(tester), [13, 14, 15, 16, 17, 18, 19]);
      await tap(tester, day(15));
      expect(shownDates(tester), [12, 13, 14, 15, 16, 17, 18]);
      await tap(tester, day(18));
      expect(shownDates(tester), [15, 16, 17, 18, 19, 20, 21]);
      await tap(tester, day(19));
      expect(shownDates(tester), [16, 17, 18, 19, 20, 21, 22]);
    });

    testWidgets('across a month and a year, the month following the strip', (
      tester,
    ) async {
      await pumpStrip(tester, today: DateTime(2027, 1, 2));
      expect(find.text('Dec–Jan'), findsOneWidget);
      await tap(tester, on(2026, 12, 31));
      expect(shownDates(tester), [28, 29, 30, 31, 1, 2, 3]);
      await tap(tester, on(2026, 12, 28));
      expect(shownDates(tester), [25, 26, 27, 28, 29, 30, 31]);
      expect(find.text('Dec'), findsOneWidget);
      await tap(tester, on(2026, 12, 31));
      await tap(tester, on(2027, 1, 3));
      expect(shownDates(tester), [31, 1, 2, 3, 4, 5, 6]);
      expect(find.text('Dec–Jan'), findsOneWidget);
    });

    testWidgets('across a month', (tester) async {
      await pumpStrip(tester, today: DateTime(2026, 12, 1));
      await tap(tester, on(2026, 11, 29));
      expect(shownDates(tester), [26, 27, 28, 29, 30, 1, 2]);
      expect(find.text('Nov–Dec'), findsOneWidget);
    });

    testWidgets('a day picked elsewhere, as in the month, comes to the middle '
        'too, and the arrows still move a week', (tester) async {
      await pumpStrip(tester, picked: DateTime(2026, 11, 2));
      expect(shownDates(tester), [30, 31, 1, 2, 3, 4, 5]);
      await tap(tester, find.byKey(const ValueKey('day-strip-forward')));
      expect(shownDates(tester), [6, 7, 8, 9, 10, 11, 12]);
      await tap(tester, find.byKey(const ValueKey('day-strip-back')));
      expect(shownDates(tester), [30, 31, 1, 2, 3, 4, 5]);
    });

    testWidgets('slides there, or with less motion, is there at once', (
      tester,
    ) async {
      await pumpStrip(tester);
      await tester.tap(day(17));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(day(14), findsOneWidget, reason: 'coming in');
      expect(day(22), findsOneWidget, reason: 'going out');
      await tester.pumpAndSettle();
      expect(shownDates(tester), [14, 15, 16, 17, 18, 19, 20]);

      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.pump();
      await tester.tap(day(19));
      await tester.pump();
      expect(shownDates(tester), [16, 17, 18, 19, 20, 21, 22]);
      expect(tester.hasRunningAnimations, isFalse);
    });
  });

  testWidgets('‹ and › move a week at a time', (tester) async {
    await pumpStrip(tester);

    await tap(tester, find.byKey(const ValueKey('day-strip-back')));
    for (final date in [9, 10, 11, 12, 13, 14, 15]) {
      expect(day(date), findsOneWidget, reason: '$date November');
    }
    expect(day(16), findsNothing);

    await tap(tester, find.byKey(const ValueKey('day-strip-back')));
    await tap(tester, find.byKey(const ValueKey('day-strip-forward')));
    expect(day(9), findsOneWidget);

    await tap(tester, find.byKey(const ValueKey('day-strip-forward')));
    await tap(tester, find.byKey(const ValueKey('day-strip-forward')));
    for (final date in [23, 24, 25, 26, 27, 28, 29]) {
      expect(day(date), findsOneWidget, reason: '$date November');
    }
    expect(day(22), findsNothing);
  });

  testWidgets('the month says three letters, and its full name to a screen '
      'reader', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpStrip(tester);
    final month = find.byKey(const ValueKey('day-strip-month'));
    expect(
      find.descendant(of: month, matching: find.text('Nov')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('November'), findsOneWidget);
    expect(find.byTooltip('Pick a day'), findsOneWidget);

    await pumpStrip(tester, today: DateTime(2026, 12, 2));
    expect(find.bySemanticsLabel('November to December'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets("the month's today reads in the orange words colour, which has "
      'the contrast of text, not the accent', (tester) async {
    // Light, where the accent and its words differ; in dark they are one.
    await pumpStrip(tester, theme: KapyTheme.light());
    await tap(tester, find.byKey(const ValueKey('day-strip-month')));
    await tap(tester, inMonth(2));
    await tap(tester, find.byKey(const ValueKey('day-strip-month')));
    final palette = tester.element(inMonth(19)).palette;
    final today = tester.widget<TextButton>(inMonth(19));
    final ink = today.style!.foregroundColor!.resolve({});
    expect(ink, palette.accentText);
  });

  testWidgets('a week across two months names both, in three letters each', (
    tester,
  ) async {
    await pumpStrip(tester, today: DateTime(2026, 12, 2));
    expect(find.text('Nov–Dec'), findsOneWidget);
    expect(day(29), findsOneWidget);
    expect(day(3, month: 12), findsOneWidget);
  });

  testWidgets('the month picks a day as a click would, and brings it into '
      'view', (tester) async {
    final picks = await pumpStrip(
      tester,
      notes: [note('kickoff', 'Kickoff', DateTime(2026, 11, 2, 10))],
    );

    await tap(tester, find.byKey(const ValueKey('day-strip-month')));
    expect(find.text('November 2026'), findsOneWidget);
    // A day still to come can be picked, and so can a later month.
    expect(inMonth(19), findsOneWidget);
    expect(inMonth(28), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.descendant(
              of: find.byKey(const ValueKey('day-month-forward')),
              matching: find.byType(IconButton),
            ),
          )
          .onPressed,
      isNotNull,
    );

    await tap(tester, find.byKey(const ValueKey('day-month-back')));
    expect(find.text('October 2026'), findsOneWidget);
    expect(inMonth(31, month: 10), findsOneWidget);
    await tap(tester, find.byKey(const ValueKey('day-month-forward')));

    await tap(tester, inMonth(2));
    expect(picks.single.$1, DateTime(2026, 11, 2));
    expect(picks.single.$2, ['kickoff']);
    expect(day(2), findsOneWidget);
    expect(day(19), findsNothing);
  });

  testWidgets('a day has no hint and no tooltip about tabs, picked or not, '
      'and the picked one is only marked selected', (tester) async {
    final semantics = tester.ensureSemantics();
    final picks = await pumpStrip(
      tester,
      notes: [
        note('standup', 'Standup notes', DateTime(2026, 11, 18, 10, 5)),
        note('ideas', 'Book ideas', DateTime(2026, 11, 18, 22, 10)),
        note('pricing', 'Pricing ideas', DateTime(2026, 11, 17, 16, 20)),
      ],
    );
    expect(tester.getSemantics(day(18)), isSemantics(hint: ''));
    expect(tester.getSemantics(day(16)), isSemantics(hint: ''));

    await tap(tester, day(18));
    expect(picks.single.$1, DateTime(2026, 11, 18));
    expect(picks.single.$2, ['standup', 'ideas']);
    expect(tester.getSemantics(day(18)), isSemantics(isSelected: true));
    expect(
      find.descendant(of: day(18), matching: find.byType(Tooltip)),
      findsNothing,
    );
    semantics.dispose();
  });

  testWidgets('narrow, it is one button for the day that opens the month', (
    tester,
  ) async {
    await pumpStrip(tester, compact: true);
    expect(find.text('Today'), findsOneWidget);
    expect(day(19), findsNothing);

    // A day picked goes by its date, so the name stays true past midnight.
    for (final (date, label) in [
      (18, 'Wed 18'),
      (17, 'Tue 17'),
      (12, 'Thu 12 Nov'),
    ]) {
      await pumpStrip(tester, compact: true, picked: DateTime(2026, 11, date));
      expect(find.text(label), findsOneWidget);
    }
    await tap(tester, find.byKey(const ValueKey('day-strip-date')));
    expect(find.text('November 2026'), findsOneWidget);
  });

  testWidgets('a narrow page shows fewer days, always around today, and the '
      'month stays when the week gives way', (tester) async {
    final month = find.byKey(const ValueKey('day-strip-month'));
    final date = find.byKey(const ValueKey('day-strip-date'));
    int chips() => tester
        .widgetList<Widget>(find.byWidgetPredicate((widget) => true))
        .where(
          (widget) =>
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith(
                'day-strip-2026-',
              ),
        )
        .length;

    await pumpStrip(tester);
    expect(chips(), 7);

    await pumpStrip(tester, room: 500);
    expect(day(19), findsOneWidget, reason: 'today never leaves the middle');
    expect(chips(), 5);

    await pumpStrip(tester, room: 300);
    expect(day(19), findsOneWidget);
    expect(chips(), 3);

    await pumpStrip(tester, room: 110);
    expect(tester.takeException(), isNull);
    expect(chips(), 0, reason: 'no room for a week');
    expect(month, findsOneWidget, reason: 'the month still picks a day');

    await pumpStrip(tester, room: 110, compact: true);
    expect(month, findsNothing);
    expect(date, findsOneWidget, reason: 'one button for the day instead');
  });

  testWidgets('at every width it fits, with › or a button that picks a day', (
    tester,
  ) async {
    final forward = find.byKey(const ValueKey('day-strip-forward'));
    final month = find.byKey(const ValueKey('day-strip-month'));
    final date = find.byKey(const ValueKey('day-strip-date'));
    // Seven days from Sun 29 November say "Nov–Dec", and fewer around Wed 2
    // December only "Dec".
    for (var room = 200.0; room <= 760; room += 12) {
      for (final compact in [false, true]) {
        await pumpStrip(
          tester,
          today: DateTime(2026, 12, 2),
          room: room,
          compact: compact,
        );
        expect(tester.takeException(), isNull, reason: 'at $room');
        expect(
          (compact ? date : month),
          findsOneWidget,
          reason: 'a day can be picked at $room',
        );
        if (!compact && room >= 120) {
          expect(forward, findsOneWidget, reason: 'the next week at $room');
        }
      }
    }
  });

  testWidgets('each day is a 26 cell as wide as the widest label, 4 from the '
      'next; only the filled day reads in the text colour, and the dots are '
      'quiet, as 2KEM-0 draws the week (KAP-515)', (tester) async {
    await pumpStrip(
      tester,
      notes: [note('a', 'A', thursday), note('b', 'B', DateTime(2026, 11, 18))],
    );
    final palette = tester.element(day(19)).palette;
    Color labelOf(int date) => tester
        .widget<Text>(
          find.descendant(of: day(date), matching: find.byType(Text)),
        )
        .style!
        .color!;
    Color dotOf(int date) =>
        (tester.widget<Container>(dotsOf(day(date)).first).decoration!
                as BoxDecoration)
            .color!;

    expect(tester.getSize(day(19)).height, 26);
    expect(tester.getTopLeft(day(19)).dx - tester.getTopRight(day(18)).dx, 4);
    final label = tester.getSize(
      find.descendant(of: day(19), matching: find.byType(Text)),
    );
    final width = tester.getSize(day(19)).width;
    expect(width, greaterThanOrEqualTo(label.width + 20));
    for (final date in [16, 17, 18, 20, 21, 22]) {
      expect(tester.getSize(day(date)).width, width, reason: 'day $date');
    }
    expect(labelOf(19), palette.tonalForeground);
    expect(labelOf(18), palette.textSecondary);
    expect(dotOf(19), palette.textSecondary);
    expect(dotOf(18), palette.textDivider);
  });

  testWidgets('the week holds still while days are picked, whatever their '
      'weekday or how many figures their date has (KAP-745)', (tester) async {
    await pumpStrip(tester, picked: DateTime(2026, 11, 19));
    final back = find.byKey(const ValueKey('day-strip-back'));
    final forward = find.byKey(const ValueKey('day-strip-forward'));
    final left = tester.getTopLeft(back).dx;
    final right = tester.getTopRight(forward).dx;
    final month = tester.getTopLeft(
      find.byKey(const ValueKey('day-strip-month')),
    );
    for (final pick in [day(22), day(21), day(20), day(19), day(18)]) {
      await tap(tester, pick);
      expect(tester.getTopLeft(back).dx, left);
      expect(tester.getTopRight(forward).dx, right);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('day-strip-month'))),
        month,
      );
    }
    for (var step = 0; step < 4; step++) {
      await tap(tester, back);
      expect(tester.getTopLeft(back).dx, left, reason: 'week $step back');
      expect(tester.getTopRight(forward).dx, right);
    }
    for (var step = 0; step < 9; step++) {
      await tap(tester, forward);
      expect(tester.getTopLeft(back).dx, left, reason: 'week $step on');
      expect(tester.getTopRight(forward).dx, right);
    }
  });

  testWidgets('at 2× text the week gives up days rather than run past its '
      'room', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpStrip(tester, room: 560);
    expect(tester.takeException(), isNull);
    expect(day(19), findsOneWidget);
    expect(day(16), findsNothing);
  });

  group('a regular note strip', () {
    final picks = <DateTime>[];
    late ValueNotifier<DateTime?> picked;

    Future<void> pumpRegular(
      WidgetTester tester, {
      required double room,
      DateTime? pick,
      List<Note> notes = const [],
      double textScale = 1,
    }) async {
      picks.clear();
      picked = ValueNotifier(pick);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
            child: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: room,
                  child: ValueListenableBuilder(
                    valueListenable: picked,
                    builder: (context, current, _) => DayStrip(
                      regular: true,
                      place: (_, week) => week!,
                      today: thursday,
                      picked: current,
                      onPick: (day, _) => picks.add(day),
                      notes: notes,
                      displayTime: (at) => at,
                      firstWeekday: DateTime.monday,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    Iterable<int> shown(WidgetTester tester) => [
      for (var date = 1; date <= 30; date++)
        if (day(date).evaluate().isNotEmpty) date,
    ];

    double centreOf(WidgetTester tester, int date) =>
        tester.getCenter(day(date)).dx;

    test('shows seven days from 396, five from 308 and else three', () {
      expect(DayStrip.regularDaysIn(396), 7);
      expect(DayStrip.regularDaysIn(395), 5);
      expect(DayStrip.regularDaysIn(308), 5);
      expect(DayStrip.regularDaysIn(307), 3);
      expect(DayStrip.regularDaysIn(100), 3);
    });

    testWidgets('sideways, seven days with the picked one in the middle', (
      tester,
    ) async {
      // The Duo's note pane inside its safe area: 491 wide.
      await pumpRegular(tester, room: 491, pick: DateTime(2026, 11, 19));
      expect(shown(tester), [16, 17, 18, 19, 20, 21, 22]);
      expect(centreOf(tester, 19), moreOrLessEquals(491 / 2));
      expect(find.byKey(const ValueKey('day-strip-month')), findsNothing);
    });

    testWidgets('upright, five days with the picked one in the middle', (
      tester,
    ) async {
      await pumpRegular(tester, room: 333, pick: DateTime(2026, 11, 19));
      expect(shown(tester), [17, 18, 19, 20, 21]);
      expect(centreOf(tester, 19), moreOrLessEquals(333 / 2));
    });

    testWidgets('the count comes from the width, not from the way up', (
      tester,
    ) async {
      await pumpRegular(tester, room: 412, pick: DateTime(2026, 11, 19));
      expect(shown(tester), hasLength(7));
      await pumpRegular(tester, room: 411, pick: DateTime(2026, 11, 19));
      expect(shown(tester), hasLength(5));
      await pumpRegular(tester, room: 300, pick: DateTime(2026, 11, 19));
      expect(shown(tester), [18, 19, 20]);
    });

    testWidgets('with no day picked, today is in the middle and filled', (
      tester,
    ) async {
      await pumpRegular(tester, room: 491);
      expect(shown(tester), [16, 17, 18, 19, 20, 21, 22]);
      expect(centreOf(tester, 19), moreOrLessEquals(491 / 2));
    });

    testWidgets('the arrows move the days by as many as are shown and leave '
        'the pick alone', (tester) async {
      await pumpRegular(tester, room: 491, pick: DateTime(2026, 11, 19));
      await tap(tester, find.byKey(const ValueKey('day-strip-forward')));
      expect(shown(tester), [23, 24, 25, 26, 27, 28, 29]);
      expect(picks, isEmpty);
      expect(picked.value, DateTime(2026, 11, 19));
      await tap(tester, find.byKey(const ValueKey('day-strip-back')));
      await tap(tester, find.byKey(const ValueKey('day-strip-back')));
      expect(shown(tester), [9, 10, 11, 12, 13, 14, 15]);
      expect(picks, isEmpty);

      await pumpRegular(tester, room: 333, pick: DateTime(2026, 11, 19));
      await tap(tester, find.byKey(const ValueKey('day-strip-forward')));
      expect(shown(tester), [22, 23, 24, 25, 26]);
      await tap(tester, find.byKey(const ValueKey('day-strip-back')));
      expect(shown(tester), [17, 18, 19, 20, 21]);
    });

    testWidgets('a day turned to by the arrows still picks and recentres', (
      tester,
    ) async {
      await pumpRegular(tester, room: 491, pick: DateTime(2026, 11, 19));
      await tap(tester, find.byKey(const ValueKey('day-strip-forward')));
      await tap(tester, day(26));
      expect(picks, [DateTime(2026, 11, 26)]);
      expect(shown(tester), [23, 24, 25, 26, 27, 28, 29]);
      expect(centreOf(tester, 26), moreOrLessEquals(491 / 2));
    });

    testWidgets('a day at the edge picks and comes to the middle', (
      tester,
    ) async {
      await pumpRegular(tester, room: 491, pick: DateTime(2026, 11, 19));
      await tap(tester, day(16));
      expect(picks, [DateTime(2026, 11, 16)]);
      expect(shown(tester), [13, 14, 15, 16, 17, 18, 19]);
      expect(centreOf(tester, 16), moreOrLessEquals(491 / 2));
    });

    testWidgets('a tap on the picked day keeps it in the middle', (
      tester,
    ) async {
      await pumpRegular(tester, room: 333, pick: DateTime(2026, 11, 19));
      await tap(tester, find.byKey(const ValueKey('day-strip-forward')));
      await tap(tester, day(24));
      await tap(tester, day(24));
      expect(picks, [DateTime(2026, 11, 24), DateTime(2026, 11, 24)]);
      expect(centreOf(tester, 24), moreOrLessEquals(333 / 2));
    });

    testWidgets('a day picked from outside, as in the calendar, comes to the '
        'middle', (tester) async {
      await pumpRegular(tester, room: 491, pick: DateTime(2026, 11, 19));
      await tap(tester, find.byKey(const ValueKey('day-strip-forward')));
      picked.value = DateTime(2026, 12, 25);
      await tester.pumpAndSettle();
      expect(
        tester.getCenter(day(25, month: 12)).dx,
        moreOrLessEquals(491 / 2),
      );
      expect(day(22, month: 12), findsOneWidget);
      expect(picks, isEmpty, reason: 'the strip only follows the pick');
    });

    testWidgets("today's dots and the picked day's tile are drawn as the "
        "phone's week draws them", (tester) async {
      final notes = [
        for (var at = 0; at < 4; at++)
          note('n$at', 'Note $at', DateTime(2026, 11, 19, 9 + at)),
        note('m', 'Mon', DateTime(2026, 11, 17, 9)),
      ];
      await pumpRegular(
        tester,
        room: 491,
        pick: DateTime(2026, 11, 19),
        notes: notes,
      );
      expect(dotsOf(day(19)), findsNWidgets(3), reason: 'up to three');
      expect(dotsOf(day(17)), findsOneWidget);
      expect(dotsOf(day(18)), findsNothing);
      expect(
        find.bySemanticsLabel('Today, Thursday, 19 November, 4 notes'),
        findsOneWidget,
      );
    });

    testWidgets('every target is at least 44 by 44, at any width and size of '
        'text', (tester) async {
      for (final (room, scale) in const [
        (491.0, 1.0),
        (333.0, 1.0),
        (333.0, 1.3),
      ]) {
        await pumpRegular(
          tester,
          room: room,
          pick: DateTime(2026, 11, 19),
          textScale: scale,
        );
        for (final finder in [
          find.byKey(const ValueKey('day-strip-back')),
          find.byKey(const ValueKey('day-strip-forward')),
          for (final date in shown(tester)) day(date),
        ]) {
          final size = tester.getSize(finder);
          expect(size.width, greaterThanOrEqualTo(44), reason: '$finder');
          expect(size.height, greaterThanOrEqualTo(44), reason: '$finder');
        }
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('the arrows are named for what they do', (tester) async {
      await pumpRegular(tester, room: 491, pick: DateTime(2026, 11, 19));
      expect(find.byTooltip('Earlier days'), findsOneWidget);
      expect(find.byTooltip('Later days'), findsOneWidget);
    });
  });
}
