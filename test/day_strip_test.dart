import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/ui/back_forward.dart';
import 'package:kapy_notes/ui/chrome_capsule.dart';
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

  /// Pumps the navigator at the right of a 1200 row, as the toolbar puts
  /// it, and hands back every day it picked with the ids of its notes.
  Future<List<(DateTime, List<String>)>> pumpNavigator(
    WidgetTester tester, {
    List<Note> notes = const [],
    DateTime? picked,
    List<bool>? opened,
    ThemeData? theme,
  }) async {
    final picks = <(DateTime, List<String>)>[];
    var current = picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? KapyTheme.dark(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: StatefulBuilder(
              builder: (context, setState) => NotificationListener<GrowsOpen>(
                onNotification: (note) {
                  opened?.add(note.open);
                  return true;
                },
                child: DayNavigator(
                  today: thursday,
                  picked: current,
                  onPick: (day, notes) => setState(() {
                    picks.add((day, [for (final note in notes) note.id]));
                    current = day;
                  }),
                  notes: notes,
                  displayTime: (at) => at,
                  firstWeekday: DateTime.monday,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return picks;
  }

  final date = find.byKey(const ValueKey('day-strip-date'));
  final open = find.byKey(const ValueKey('day-navigator'));

  Future<TestGesture> hover(WidgetTester tester, Finder target) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(target));
    return mouse;
  }

  testWidgets('at rest it names the day, with ‹ and › a day either side', (
    tester,
  ) async {
    final picks = await pumpNavigator(
      tester,
      notes: [
        note('wed', 'Wed', DateTime(2026, 11, 18, 9)),
        note('fri', 'Fri', DateTime(2026, 11, 20, 9)),
      ],
    );
    Finder says(String label) =>
        find.descendant(of: date, matching: find.text(label));
    expect(says('Thu 19 Nov'), findsOneWidget);
    expect(open, findsNothing);

    await tap(tester, find.byKey(const ValueKey('day-strip-back')));
    expect(picks.last.$1, DateTime(2026, 11, 18));
    expect(picks.last.$2, ['wed']);
    expect(says('Wed 18 Nov'), findsOneWidget);
    await tap(tester, find.byKey(const ValueKey('day-strip-forward')));
    await tap(tester, find.byKey(const ValueKey('day-strip-forward')));
    expect(picks.last.$1, DateTime(2026, 11, 20));
    expect(picks.last.$2, ['fri']);
    expect(open, findsNothing);
  });

  testWidgets(
    'a pointer resting on it opens nothing and says what a click does; a '
    'click opens the week around the day, leftwards so the row never moves',
    (tester) async {
      final opened = <bool>[];
      await pumpNavigator(tester, opened: opened);
      final rest = tester.getRect(find.byType(DayNavigator));

      final mouse = await hover(tester, date);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(open, findsNothing, reason: 'resting on it opens nothing');
      expect(opened, isEmpty);
      expect(find.text('Show the week'), findsOneWidget);

      await mouse.down(tester.getCenter(date));
      await mouse.up();
      await tester.pumpAndSettle();
      expect(opened, [true]);
      expect(open, findsOneWidget);
      expect(find.text('Nov'), findsOneWidget);
      for (final date in [18, 19, 20]) {
        expect(day(date), findsOneWidget, reason: '$date November');
      }
      // It overhangs to the left of its place, which keeps its size.
      expect(tester.getRect(find.byType(DayNavigator)), rest);
      expect(tester.getTopLeft(open).dx, lessThan(rest.left));
      // Its right edge stays where the date's capsule ended.
      expect(
        tester
            .getRect(
              find
                  .ancestor(of: open, matching: find.byType(ChromeCapsule))
                  .first,
            )
            .right,
        rest.right,
      );

      await mouse.moveTo(Offset.zero);
      await tester.pump(DayNavigator.closeDelay);
      await tester.pumpAndSettle();
      expect(open, findsOneWidget, reason: 'clicked open, it stays open');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(open, findsNothing);
      expect(opened, [true, false]);

      await mouse.moveTo(tester.getCenter(date));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(open, findsNothing, reason: 'resting on it again opens nothing');
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets('open, a day picks with its notes, and ‹ › step one day', (
    tester,
  ) async {
    final picks = await pumpNavigator(
      tester,
      notes: [note('wed', 'Wed', DateTime(2026, 11, 18, 9))],
    );
    await tap(tester, date);
    expect(open, findsOneWidget);
    expect(dotsOf(day(18)), findsOneWidget);
    expect(dotsOf(day(19)), findsNothing);

    await tap(tester, day(18));
    expect(picks.last.$1, DateTime(2026, 11, 18));
    expect(picks.last.$2, ['wed']);
    // A day clicked is where the click was going: the keyboard goes back
    // to the page, and the navigator closes behind it.
    await tester.pump(DayNavigator.closeDelay);
    await tester.pumpAndSettle();
    expect(open, findsNothing);

    await tap(tester, date);
    expect(day(17), findsOneWidget, reason: 'the picked day is in the middle');
    await tap(tester, find.byKey(const ValueKey('day-nav-forward')));
    await tap(tester, find.byKey(const ValueKey('day-nav-forward')));
    expect(picks.last.$1, DateTime(2026, 11, 20));
    await tap(tester, find.byKey(const ValueKey('day-nav-back')));
    expect(picks.last.$1, DateTime(2026, 11, 19));
  });

  testWidgets('from the keys: focus opens it, ← and → step a day, Esc closes', (
    tester,
  ) async {
    final picks = await pumpNavigator(tester);
    await tap(tester, date);
    expect(open, findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(picks.last.$1, DateTime(2026, 11, 18));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(picks.last.$1, DateTime(2026, 11, 20));

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(open, findsNothing);
    expect(
      find.descendant(of: date, matching: find.text('Fri 20 Nov')),
      findsOneWidget,
    );
  });

  testWidgets('it is one stop for Tab, and Return opens its month', (
    tester,
  ) async {
    await pumpNavigator(tester);
    await tap(tester, date);
    final navigator = find.byType(DayNavigator);
    bool focusInside() {
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused == null) return false;
      var inside = false;
      focused.visitAncestorElements((element) {
        inside = element.widget is DayNavigator;
        return !inside;
      });
      return inside || focused.widget is DayNavigator;
    }

    expect(navigator, findsOneWidget);
    expect(focusInside(), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('November 2026'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('November 2026'), findsNothing);
    // Alone on the page, Tab comes straight back to it: its days, arrows and
    // month are no stops of their own.
    final stop = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, stop);
  });

  testWidgets('its month opens the calendar, which picks a day as a click '
      'would, and pages weeks and months', (tester) async {
    final picks = await pumpNavigator(
      tester,
      notes: [note('kickoff', 'Kickoff', DateTime(2026, 11, 2, 10))],
    );
    await tap(tester, date);
    await tap(tester, find.byKey(const ValueKey('day-strip-month')));
    expect(find.text('November 2026'), findsOneWidget);

    await tap(tester, find.byKey(const ValueKey('day-month-back')));
    expect(find.text('October 2026'), findsOneWidget);
    await tap(tester, find.byKey(const ValueKey('day-month-forward')));
    await tap(tester, inMonth(2));
    expect(picks.single.$1, DateTime(2026, 11, 2));
    expect(picks.single.$2, ['kickoff']);
    expect(find.text('November 2026'), findsNothing);
    expect(open, findsOneWidget, reason: 'the navigator stays open');
    expect(day(2), findsOneWidget);
  });

  testWidgets("the month's today reads in the orange words colour, which has "
      'the contrast of text, not the accent', (tester) async {
    // Light, where the accent and its words differ; in dark they are one.
    await pumpNavigator(tester, theme: KapyTheme.light());
    await tap(tester, date);
    await tap(tester, find.byKey(const ValueKey('day-strip-month')));
    await tap(tester, inMonth(2));
    await tap(tester, find.byKey(const ValueKey('day-strip-month')));
    final palette = tester.element(inMonth(19)).palette;
    final today = tester.widget<TextButton>(inMonth(19));
    final ink = today.style!.foregroundColor!.resolve({});
    expect(ink, palette.accentText);
  });

  for (final by in StepBy.values) {
    testWidgets('${by.name}: a swipe or the mouse buttons over the date step '
        'it a day, as ‹ and › do', (tester) async {
      asDesktop();
      final picks = await pumpNavigator(tester);
      final at = tester.getCenter(date);

      await stepAt(tester, at, BackForwardStep.back, by);
      expect(picks.last.$1, DateTime(2026, 11, 18));
      await stepAt(tester, at, BackForwardStep.forward, by);
      await stepAt(tester, at, BackForwardStep.forward, by);
      expect(picks.last.$1, DateTime(2026, 11, 20));
    }, variant: TargetPlatformVariant.desktop());
  }

  testWidgets('a screen reader hears the day and its notes', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpNavigator(
      tester,
      notes: [note('a', 'A', DateTime(2026, 11, 19, 9))],
    );
    expect(
      find.bySemanticsLabel(RegExp(r'^Date, Thursday, 19 November, 1 note')),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('with less motion it opens at once and only fades its face in, '
      'and lets the press light go out', (tester) async {
    await pumpNavigator(tester);
    tester.view.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
      tester.view.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
    await tester.pump();
    await tester.tap(date);
    await tester.pump();
    await tester.pump();
    expect(open, findsOneWidget);
    final capsule = find.ancestor(
      of: open,
      matching: find.byType(ChromeCapsule),
    );
    final first = tester.getRect(capsule.first);
    for (final transform in tester.widgetList<Transform>(
      find.descendant(of: capsule.first, matching: find.byType(Transform)),
    )) {
      expect(transform.transform, Matrix4.identity(), reason: 'no swell');
    }
    // The face's fade, then the press's light going out, which it keeps,
    // a frame at a time.
    const frame = Duration(microseconds: 16667);
    for (var i = 0; i < 9; i++) {
      await tester.pump(frame);
      expect(tester.getRect(capsule.first), first, reason: 'no spring');
    }
    for (var i = 0; i < 12; i++) {
      await tester.pump(frame);
    }
    expect(tester.hasRunningAnimations, isFalse);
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

    testWidgets("today's date is in the calendar's orange circle, picked or "
        "not, and the picked day keeps the grey tile (KAP-1049)", (
      tester,
    ) async {
      await pumpRegular(tester, room: 491, pick: DateTime(2026, 11, 17));
      final palette = tester.element(day(19)).palette;
      final circle = find.descendant(
        of: day(19),
        matching: find.byKey(const ValueKey('day-strip-today')),
      );
      expect(circle, findsOneWidget);
      final decoration =
          tester.widget<DecoratedBox>(circle).decoration as BoxDecoration;
      expect(decoration.color, palette.accentFill);
      expect(decoration.shape, BoxShape.circle);
      expect(tester.getSize(circle), const Size(26, 26));
      expect(
        tester
            .widget<Text>(
              find.descendant(of: day(19), matching: find.text('19')),
            )
            .style!
            .color,
        palette.onAccent,
      );
      for (final other in [17, 18]) {
        expect(
          find.descendant(
            of: day(other),
            matching: find.byKey(const ValueKey('day-strip-today')),
          ),
          findsNothing,
        );
      }
      await pumpRegular(tester, room: 491);
      expect(
        find.descendant(
          of: day(19),
          matching: find.byKey(const ValueKey('day-strip-today')),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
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
