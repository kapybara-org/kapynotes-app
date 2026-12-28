import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/period_scope.dart';
import 'package:kapy_notes/core/theme.dart' show AppTimeline, CalcPalette;
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_board.dart';
import 'package:kapy_notes/data/time_zones.dart';
import 'package:kapy_notes/recaps/recap_period.dart';
import 'package:kapy_notes/recaps/recap_timeline.dart';
import 'package:kapy_notes/ui/day_strip.dart';
import 'package:kapy_notes/ui/notes_list.dart'
    show NotePinTile, NotesGroupHeading, PickDayHeading;
import 'package:kapy_notes/ui/recaps/recap_rail.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:kapy_notes/ui/sidebar_days.dart';
import 'package:material_ui/material_ui.dart';

import '../test_fonts.dart';
import 'recap_fixtures.dart' show RecapWorld;
import 'recap_maker_fixtures.dart' show GatedEngine;
import 'timeline_app_fixtures.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

/// The timeline's list, a phone's rail or a desktop's dates, scrolled down
/// until [target] is on screen.
Future<void> _reach(WidgetTester tester, Finder target) async {
  final list = find
      .ancestor(
        of: find
            .byWidgetPredicate(
              (widget) =>
                  widget is RecapRailLine || widget is NotesGroupHeading,
            )
            .first,
        matching: find.byType(Scrollable),
      )
      .first;
  await tester.scrollUntilVisible(target, 120, scrollable: list);
  await tester.pumpAndSettle();
}

/// Makes the window [height] tall, so the whole rail is laid out at once.
Future<void> _tall(WidgetTester tester, double height) async {
  tester.view.physicalSize = Size(tester.view.physicalSize.width, height);
  await tester.pumpAndSettle();
}

double _top(WidgetTester tester, String key) => tester.getTopLeft(_key(key)).dy;

void main() {
  setUpAll(loadTestFonts);

  group('the rows', () {
    testWidgets(
      'on a desktop, today alone, then the rest of the month under Earlier '
      'in November beside their dates, then earlier months and years folded '
      'under their headings (E3)',
      (tester) async {
        final app = TimelineApp()..sample();
        await app.pump(tester, phone: false);
        await _tall(tester, 6000);

        final order = [
          'day-heading-2026-11-19',
          'recap-heading-month-2026-11-1',
          'day-heading-2026-11-18',
          'day-heading-2026-11-16',
          'day-heading-2026-11-15',
          'day-heading-2026-11-14',
          'day-heading-2026-11-8',
          'day-heading-2026-11-1',
          'recap-heading-year-2026-1-1',
          'recap-card-month-2026-10-1',
          'recap-card-month-2026-9-1',
          'recap-heading-years',
          'recap-card-year-2025-1-1',
          'recap-card-year-2024-1-1',
        ];
        final tops = [for (final key in order) _top(tester, key)];
        expect(tops, orderedEquals([...tops]..sort()), reason: '$order');
        expect(_key('day-heading-2026-11-17'), findsNothing);
        expect(find.text('November 2026'), findsOneWidget);
        expect(find.text('Earlier this year'), findsOneWidget);
        expect(find.text('Earlier years'), findsOneWidget);
        expect(find.byType(RecapRailLine), findsNothing);
        expect(find.byType(RecapNode), findsNothing);

        final today = _key('day-heading-2026-11-19');
        expect(
          find.descendant(of: today, matching: find.text('Today')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: _key('day-heading-2026-11-14'),
            matching: find.text('Sat 14'),
          ),
          findsOneWidget,
        );

        // The headings on the rows' marks, the names past them.
        final edge = tester.getTopLeft(find.byType(Sidebar)).dx;
        final morning = find.descendant(
          of: find.byType(Sidebar),
          matching: find.text('Morning pages'),
        );
        expect(
          tester
              .getTopLeft(
                find.descendant(of: today, matching: find.text('Today')),
              )
              .dx,
          edge + 8 + 8,
        );
        expect(tester.getTopLeft(morning).dx, edge + 8 + 8 + 16 + 8);
        expect(
          tester.getTopLeft(morning).dy,
          greaterThan(tester.getBottomLeft(today).dy),
          reason: 'under its heading',
        );
      },
    );

    testWidgets(
      "this week and this month by day, then earlier months and years "
      'folded under their headings (phone)',
      (tester) async {
        final app = TimelineApp()..sample();
        await app.pump(tester, phone: true);
        await _tall(tester, 6000);

        final order = [
          'recap-heading-day-2026-11-19',
          'recap-heading-day-2026-11-18',
          'recap-heading-day-2026-11-16',
          'recap-heading-day-2026-11-15',
          'recap-heading-month-2026-11-1',
          'recap-heading-day-2026-11-14',
          'recap-heading-day-2026-11-8',
          'recap-heading-day-2026-11-1',
          'recap-heading-year-2026-1-1',
          'recap-card-month-2026-10-1',
          'recap-card-month-2026-9-1',
          'recap-heading-years',
          'recap-card-year-2025-1-1',
          'recap-card-year-2024-1-1',
        ];
        final tops = [for (final key in order) _top(tester, key)];
        expect(tops, orderedEquals([...tops]..sort()), reason: '$order');
        expect(_key('recap-heading-day-2026-11-17'), findsNothing);
        expect(find.text('November 2026'), findsOneWidget);
        expect(find.text('Earlier this year'), findsOneWidget);
        expect(find.text('Earlier years'), findsOneWidget);

        final today = find.descendant(
          of: _key('recap-heading-day-2026-11-19'),
          matching: find.byType(RecapDayTitle),
        );
        expect(tester.widget<RecapDayTitle>(today).label, 'Today');
        final morning = find.descendant(
          of: find.byType(Sidebar),
          matching: find.text('Morning pages'),
        );
        expect(morning, findsOneWidget);
        expect(_key('recap-card-week-2026-11-8'), findsNothing);
        final earlier = find.descendant(
          of: _key('recap-heading-day-2026-11-14'),
          matching: find.byType(RecapDayTitle),
        );
        expect(tester.widget<RecapDayTitle>(earlier).label, 'Sat 14');

        const column = AppTimeline.column;
        final rail = tester.getRect(find.byType(RecapRailLine).first);
        final node = tester.getRect(find.byType(RecapNode).first);
        final title = tester.getTopLeft(morning);
        expect(title.dx, greaterThan(node.right));
        expect(node.center.dx - rail.left, closeTo(20 + column / 2, 1));
      },
    );

    testWidgets(
      "a day's words are only as wide as they are, so its line takes the "
      'rest (phone)',
      (tester) async {
        final app = TimelineApp()..sample();
        await app.pump(tester, phone: true);
        for (final day in ['2026-11-19', '2026-11-18']) {
          final title = find.descendant(
            of: _key('recap-heading-day-$day'),
            matching: find.byType(RecapDayTitle),
          );
          final words = find.descendant(
            of: title,
            matching: find.byType(RichText),
          );
          final right = [
            for (final e in words.evaluate())
              tester.getRect(find.byWidget(e.widget)).right,
          ].reduce((a, b) => a > b ? a : b);
          expect(tester.getRect(title).right, closeTo(right, 0.5), reason: day);
        }
      },
    );

    testWidgets(
      'on a phone on its side, which lays out as a tablet does, the pinned '
      "tiles and the rows start at the list's margin, the headings' words "
      "on the rows' marks, 12 in",
      (tester) async {
        final app = TimelineApp()..sample();
        await app.pump(tester, phone: true, sideways: true);
        app.notes.pinAll(['arjun'], pinned: true);
        await tester.pumpAndSettle();
        final list = find.byType(Sidebar);
        final edge =
            tester.getTopLeft(list).dx +
            MediaQuery.paddingOf(tester.element(list)).left;
        final today = _key('day-heading-2026-11-19');
        final tile = find.byType(NotePinTile);
        const margin = 8;
        expect(tile, findsOneWidget);
        expect(tester.getTopLeft(tile).dx, edge + margin);
        expect(tester.getTopLeft(today).dx, edge + margin);
        expect(
          tester
              .getTopLeft(
                find.descendant(of: today, matching: find.text('Today')),
              )
              .dx,
          edge + margin + 12,
        );
        expect(tester.getSize(tile).height, 44);
      },
    );

    testWidgets('a card opens on a tap to what it holds, and folds again', (
      tester,
    ) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: true);
      final semantics = tester.ensureSemantics();
      final card = _key('recap-card-month-2026-10-1');
      await _reach(tester, card);
      expect(
        tester.getSemantics(card),
        matchesSemantics(
          label: 'October, 10 notes, folded',
          hint: 'Double-tap to open.',
          isButton: true,
          hasTapAction: true,
        ),
      );

      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(card),
        matchesSemantics(
          label: 'October, 10 notes, open',
          hint: 'Double-tap to fold.',
          isButton: true,
          hasTapAction: true,
        ),
      );
      expect(_key('recap-card-week-2026-9-27'), findsNothing);
      expect(_key('recap-heading-day-2026-10-28'), findsOneWidget);
      final under = tester.getTopLeft(_key('recap-heading-day-2026-10-28'));
      expect(under.dy, greaterThan(tester.getBottomLeft(card).dy));
      final day = find.descendant(
        of: _key('recap-heading-day-2026-10-28'),
        matching: find.byType(RecapDayTitle),
      );
      expect(tester.widget<RecapDayTitle>(day).label, 'Wed 28');

      await tester.tap(card);
      await tester.pumpAndSettle();
      expect(_key('recap-heading-day-2026-10-28'), findsNothing);
      expect(find.text('October 28'), findsNothing);
      semantics.dispose();
    });

    testWidgets('on a desktop a month opened with none open before stays '
        'where it was, its card under the pointer', (tester) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: false);
      final september = _key('recap-card-month-2026-9-1');
      await _reach(tester, september);
      expect(find.byType(PeriodFoldRow), findsWidgets);
      expect(
        tester
            .widgetList<PeriodFoldRow>(find.byType(PeriodFoldRow))
            .where((row) => row.open),
        isEmpty,
      );
      final before = tester.getTopLeft(september).dy;
      await tester.tap(september);
      await tester.pumpAndSettle();
      expect(tester.widget<PeriodFoldRow>(september).open, isTrue);
      expect(tester.getTopLeft(september).dy, before);

      await tester.tap(september);
      await tester.pumpAndSettle();
      expect(tester.widget<PeriodFoldRow>(september).open, isFalse);
      expect(tester.getTopLeft(september).dy, before);
    });

    testWidgets('on a desktop the open note leaves its month folded, the card '
        'outlined as holding the open day, and a note found by search is '
        'revealed, its cards opened around it (E3)', (tester) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: false, opened: 'oct-4');
      final semantics = tester.ensureSemantics();
      final october = _key('recap-card-month-2026-10-1');
      await _reach(tester, october);
      expect(
        tester.getSemantics(october).label,
        'October, 10 notes, has the open day, folded',
      );
      expect(
        tester.widget<PeriodFoldRow>(october).openDay,
        DateTime(2026, 10, 4),
      );
      expect(
        tester.widget<PeriodFoldRow>(_key('recap-card-month-2026-9-1')).openDay,
        isNull,
      );

      final search = (ShortcutPrefs(
        app.store,
      )..load()).bindingFor(ShortcutAction.findNotes)!;
      final modifiers = [
        if (search.meta) LogicalKeyboardKey.metaLeft,
        if (search.control) LogicalKeyboardKey.controlLeft,
        if (search.alt) LogicalKeyboardKey.altLeft,
        if (search.shift) LogicalKeyboardKey.shiftLeft,
      ];
      for (final key in modifiers) {
        await tester.sendKeyDownEvent(key);
      }
      await tester.sendKeyEvent(search.logicalKey);
      for (final key in modifiers.reversed) {
        await tester.sendKeyUpEvent(key);
      }
      await tester.pumpAndSettle();
      await tester.enterText(_key('command-menu-field'), 'September 14');
      await tester.pumpAndSettle();
      await tester.tap(_key('command-menu-row-September 14'));
      await tester.pumpAndSettle();
      final september = _key('recap-card-month-2026-9-1');
      await _reach(tester, september);
      expect(tester.getSemantics(september).label, endsWith(', open'));
      await _reach(
        tester,
        find.descendant(
          of: find.byType(Sidebar),
          matching: find.text('September 14'),
        ),
      );
      expect(_key('day-heading-2026-9-14'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('on a desktop a note found by search again, after another '
        'was opened from the list, has its folded month opened again', (
      tester,
    ) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: false, opened: 'oct-4');
      Future<void> search(String title) async {
        final binding = (ShortcutPrefs(
          app.store,
        )..load()).bindingFor(ShortcutAction.findNotes)!;
        final modifiers = [
          if (binding.meta) LogicalKeyboardKey.metaLeft,
          if (binding.control) LogicalKeyboardKey.controlLeft,
          if (binding.alt) LogicalKeyboardKey.altLeft,
          if (binding.shift) LogicalKeyboardKey.shiftLeft,
        ];
        for (final key in modifiers) {
          await tester.sendKeyDownEvent(key);
        }
        await tester.sendKeyEvent(binding.logicalKey);
        for (final key in modifiers.reversed) {
          await tester.sendKeyUpEvent(key);
        }
        await tester.pumpAndSettle();
        await tester.enterText(_key('command-menu-field'), title);
        await tester.pumpAndSettle();
        await tester.tap(_key('command-menu-row-$title'));
        await tester.pumpAndSettle();
      }

      final semantics = tester.ensureSemantics();
      final september = _key('recap-card-month-2026-9-1');
      await search('September 14');
      await _reach(tester, september);
      expect(tester.getSemantics(september).label, endsWith(', open'));
      await tester.tap(september);
      await tester.pumpAndSettle();
      await _reach(tester, september);
      expect(tester.widget<PeriodFoldRow>(september).open, isFalse);

      final list = find
          .ancestor(
            of: find.byType(NotesGroupHeading).first,
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.descendant(
          of: find.byType(Sidebar),
          matching: find.text('Gym plan'),
        ),
        -120,
        scrollable: list,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(Sidebar),
          matching: find.text('Gym plan'),
        ),
      );
      await tester.pumpAndSettle();

      await search('September 14');
      await _reach(tester, september);
      expect(tester.widget<PeriodFoldRow>(september).open, isTrue);
      semantics.dispose();
    });

    for (final scale in [1.0, 1.3]) {
      testWidgets("on a desktop every day's heading takes the pointer down its "
          'whole height, at ${(scale * 100).round()}% text', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final app = TimelineApp()..sample();
        app.note('lunch', DateTime(2026, 11, 17, 13), 'Lunch with Meera');
        await app.pump(tester, phone: false);
        final dates = find.byWidgetPredicate(
          (widget) => widget is NotesGroupHeading && widget.onTap != null,
        );
        final list = tester.getRect(
          find
              .ancestor(of: dates.first, matching: find.byType(Scrollable))
              .first,
        );
        var checked = 0;
        for (final element in dates.evaluate()) {
          final box = element.renderObject! as RenderBox;
          final rect = box.localToGlobal(Offset.zero) & box.size;
          if (rect.top < list.top || rect.bottom > list.bottom - 40) continue;
          checked++;
          final day = (element.widget as NotesGroupHeading).label;
          for (var y = rect.top + 0.5; y < rect.bottom; y++) {
            final path = tester
                .hitTestOnBinding(Offset(rect.center.dx, y))
                .path;
            expect(
              path.any((entry) => identical(entry.target, box)) ||
                  path.any((entry) {
                    final target = entry.target;
                    if (target is! RenderObject) return false;
                    for (
                      RenderObject? at = target;
                      at != null;
                      at = at.parent
                    ) {
                      if (identical(at, box)) return true;
                    }
                    return false;
                  }),
              isTrue,
              reason: '$day, ${y - rect.top} down its ${rect.height}',
            );
          }
        }
        expect(checked, greaterThan(3));
      });
    }

    testWidgets('on a desktop a long day is built as it scrolls in, not all '
        'at once', (tester) async {
      final app = TimelineApp()..sample();
      for (var i = 0; i < 200; i++) {
        app.note(
          'many-$i',
          DateTime(2026, 11, 19, 5).add(Duration(minutes: i)),
          'Many $i',
        );
      }
      await app.pump(tester, phone: false);
      expect(
        find.byType(NoteRow, skipOffstage: false).evaluate().length,
        lessThan(60),
      );
    });

    testWidgets('on a phone, the note left is revealed back on Home', (
      tester,
    ) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: true, opened: 'oct-4');
      final semantics = tester.ensureSemantics();
      final october = _key('recap-card-month-2026-10-1');
      await _reach(tester, october);
      expect(tester.getSemantics(october).label, endsWith(', open'));
      semantics.dispose();
    });

    testWidgets('the rail and its nodes say nothing to a screen reader', (
      tester,
    ) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: true);
      for (final node in find.byType(RecapNode).evaluate()) {
        expect(
          find.descendant(
            of: find.byWidget(node.widget),
            matching: find.byType(ExcludeSemantics),
          ),
          findsOneWidget,
        );
      }
      final painted = find.descendant(
        of: find.byType(RecapRailLine).first,
        matching: find.byType(CustomPaint),
      );
      expect(painted, findsWidgets);
    });
  });

  group("a day's words on a phone's rail", () {
    /// Every day with a note, as the rail words it with every card open,
    /// keyed "Y-M-D", in a week that starts on [firstWeekday].
    Map<String, String> wordsOn(
      DateTime now,
      int firstWeekday,
      Iterable<DateTime> days,
    ) {
      final world = RecapWorld();
      for (final day in days) {
        world.note(
          '${day.year}-${day.month}-${day.day}',
          DateTime.utc(day.year, day.month, day.day, 12).toIso8601String(),
        );
      }
      final rail = RecapTimeline(
        notes: world.notes,
        tasks: TaskBoard.read(
          entries: world.index.entries,
          notes: world.notes,
          docOf: (id) => world.docs[id],
        ),
        displayTime: (instant) => AppTimeZones.convert(instant, 'UTC'),
        firstWeekday: firstWeekday,
        now: now,
      );
      final folds = RecapFolds();
      while (true) {
        final shut = [
          for (final row in rail.rows(folds))
            if (row is RecapGroupRow && !row.open) row.period,
        ];
        if (shut.isEmpty) break;
        folds.open(shut);
      }
      return {
        for (final row in rail.rows(folds))
          if (row is RecapDayRow)
            '${row.day.year}-${row.day.month}-${row.day.day}': () {
              final (:label, :date) = recapDayWords(row.day, today: rail.today);
              return [label, ?date].join(' | ');
            }(),
      };
    }

    List<DateTime> back(DateTime from, int count) => [
      for (var i = 0; i < count; i++)
        DateTime(from.year, from.month, from.day - i),
    ];

    test('say Yesterday on the first day of a Sunday week, and give every '
        'earlier day only its weekday and number', () {
      final today = DateTime(2026, 12, 20);
      expect(
        wordsOn(DateTime.utc(2026, 12, 20, 6), DateTime.sunday, back(today, 9)),
        {
          '2026-12-20': 'Today | Sun 20',
          '2026-12-19': 'Yesterday | Sat 19',
          '2026-12-18': 'Fri 18',
          '2026-12-17': 'Thu 17',
          '2026-12-16': 'Wed 16',
          '2026-12-15': 'Tue 15',
          '2026-12-14': 'Mon 14',
          '2026-12-13': 'Sun 13',
          '2026-12-12': 'Sat 12',
        },
      );
    });

    test('say Yesterday on the first day of a Monday week, and give every '
        'earlier day only its weekday and number', () {
      final today = DateTime(2026, 12, 21);
      expect(
        wordsOn(DateTime.utc(2026, 12, 21, 6), DateTime.monday, back(today, 9)),
        {
          '2026-12-21': 'Today | Mon 21',
          '2026-12-20': 'Yesterday | Sun 20',
          '2026-12-19': 'Sat 19',
          '2026-12-18': 'Fri 18',
          '2026-12-17': 'Thu 17',
          '2026-12-16': 'Wed 16',
          '2026-12-15': 'Tue 15',
          '2026-12-14': 'Mon 14',
          '2026-12-13': 'Sun 13',
        },
      );
    });

    test('say Yesterday mid-week as they always did', () {
      final today = DateTime(2026, 12, 23);
      for (final start in [DateTime.sunday, DateTime.monday]) {
        final words = wordsOn(
          DateTime.utc(2026, 12, 23, 6),
          start,
          back(today, 6),
        );
        expect(words['2026-12-23'], 'Today | Wed 23', reason: '$start');
        expect(words['2026-12-22'], 'Yesterday | Tue 22', reason: '$start');
        expect(words['2026-12-21'], isNot(contains('|')), reason: '$start');
        expect(words['2026-12-20'], isNot(contains('|')), reason: '$start');
        expect(words['2026-12-18'], 'Fri 18', reason: '$start');
      }
    });

    test('say Yesterday on the 1st of a month that starts a Monday week, from '
        "last month's card", () {
      final words = wordsOn(
        DateTime.utc(2027, 2, 1, 6),
        DateTime.monday,
        back(DateTime(2027, 2, 1), 4),
      );
      expect(words, {
        '2027-2-1': 'Today | Mon 1',
        '2027-1-31': 'Yesterday | Sun 31',
        '2027-1-30': 'Sat 30',
        '2027-1-29': 'Fri 29',
      });
    });

    test('say Yesterday on the 1st of a month that starts a Sunday week, from '
        "last month's card", () {
      final words = wordsOn(
        DateTime.utc(2026, 11, 1, 6),
        DateTime.sunday,
        back(DateTime(2026, 11, 1), 3),
      );
      expect(words, {
        '2026-11-1': 'Today | Sun 1',
        '2026-10-31': 'Yesterday | Sat 31',
        '2026-10-30': 'Fri 30',
      });
    });

    test('say Yesterday on 1 January that starts a Monday week, from last '
        "year's card", () {
      final words = wordsOn(
        DateTime.utc(2029, 1, 1, 6),
        DateTime.monday,
        back(DateTime(2029, 1, 1), 3),
      );
      expect(words, {
        '2029-1-1': 'Today | Mon 1',
        '2028-12-31': 'Yesterday | Sun 31',
        '2028-12-30': 'Sat 30',
      });
    });

    test('say Yesterday on 1 January mid-week', () {
      for (final start in [DateTime.sunday, DateTime.monday]) {
        final words = wordsOn(
          DateTime.utc(2027, 1, 1, 6),
          start,
          back(DateTime(2027, 1, 1), 5),
        );
        expect(words['2027-1-1'], 'Today | Fri 1', reason: '$start');
        expect(words['2026-12-31'], 'Yesterday | Thu 31', reason: '$start');
        expect(words['2026-12-30'], 'Wed 30', reason: '$start');
        expect(words['2026-12-28'], 'Mon 28', reason: '$start');
      }
    });
  });

  group("yesterday's heading on the phone's list", () {
    ({String label, String? date}) title(WidgetTester tester, String day) {
      final widget = tester.widget<RecapDayTitle>(
        find.descendant(
          of: _key('recap-heading-day-$day'),
          matching: find.byType(RecapDayTitle),
        ),
      );
      return (label: widget.label, date: widget.date);
    }

    TimelineApp appAt(DateTime now, Iterable<int> daysBack) {
      final app = TimelineApp(now: now);
      for (final back in daysBack) {
        final day = DateTime(now.year, now.month, now.day - back, 12);
        app.note('n$back', day, 'Note $back\nWords');
      }
      return app;
    }

    testWidgets('on Sun 20 Dec, where this week is only today, says Yesterday '
        'over Sat 19 and keeps the month under it', (tester) async {
      final app = appAt(DateTime(2026, 12, 20, 9, 41), [0, 1, 2, 3, 6, 7, 8]);
      await app.pump(tester, phone: true);
      await _tall(tester, 3000);

      expect(title(tester, '2026-12-20'), (label: 'Today', date: 'Sun 20'));
      expect(title(tester, '2026-12-19'), (label: 'Yesterday', date: 'Sat 19'));
      expect(title(tester, '2026-12-18'), (label: 'Fri 18', date: null));
      expect(title(tester, '2026-12-17'), (label: 'Thu 17', date: null));
      expect(title(tester, '2026-12-14'), (label: 'Mon 14', date: null));
      expect(find.text('December 2026'), findsOneWidget);
      expect(
        _top(tester, 'recap-heading-month-2026-12-1'),
        lessThan(_top(tester, 'recap-heading-day-2026-12-19')),
      );
    });

    testWidgets('on Fri 1 Jan, says Yesterday over Thu 31 Dec', (tester) async {
      final app = appAt(DateTime(2027, 1, 1, 9, 41), [0, 1, 2, 4]);
      await app.pump(tester, phone: true);
      await _tall(tester, 3000);

      expect(title(tester, '2027-1-1'), (label: 'Today', date: 'Fri 1'));
      expect(title(tester, '2026-12-31'), (label: 'Yesterday', date: 'Thu 31'));
      expect(title(tester, '2026-12-30'), (label: 'Wed 30', date: null));
      expect(title(tester, '2026-12-28'), (label: 'Mon 28', date: null));
    });

    testWidgets('on Sun 1 Nov, says Yesterday over Sat 31 Oct under October, '
        'which three days of notes are too few to fold (KAP-960)', (
      tester,
    ) async {
      final app = appAt(DateTime(2026, 11, 1, 9, 41), [0, 1, 2]);
      await app.pump(tester, phone: true);
      await _tall(tester, 3000);

      expect(title(tester, '2026-11-1'), (label: 'Today', date: 'Sun 1'));
      expect(find.text('October 2026'), findsOneWidget);
      expect(_key('recap-card-month-2026-10-1'), findsNothing);
      expect(title(tester, '2026-10-31'), (label: 'Yesterday', date: 'Sat 31'));
      expect(title(tester, '2026-10-30'), (label: 'Fri 30', date: null));
    });
  });

  group("an open month's header", () {
    testWidgets('stays at the top of a desktop list while its days scroll '
        'under it, and goes once they have', (tester) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: false);
      final october = _key('recap-card-month-2026-10-1');
      await _reach(tester, october);
      await tester.tap(october);
      await tester.pumpAndSettle();
      final held = _key('recap-held-card-month-2026-10-1');
      expect(held, findsNothing);

      await _reach(
        tester,
        find.descendant(
          of: find.byType(Sidebar),
          matching: find.text('October 1'),
        ),
      );
      expect(held, findsOneWidget);
      expect(
        tester.getTopLeft(held).dy,
        lessThan(tester.getTopLeft(find.text('October 1').last).dy),
      );
      await tester.tap(held);
      await tester.pumpAndSettle();
      expect(find.text('October 1'), findsNothing, reason: 'folded from it');

      await _reach(tester, _key('recap-card-year-2024-1-1'));
      expect(held, findsNothing);
    });
  });

  group('a row changed elsewhere', () {
    testWidgets('on a desktop sets its time in the title ink, says so on '
        'hover and aloud, and reads as seen once it has been open', (
      tester,
    ) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: false);
      final semantics = tester.ensureSemantics();
      final standup = app.notes.byId('standup')!;
      app.notes.applyRemote(
        notes: [
          standup.copyWith(
            body: 'Standup notes\nMoved to Friday',
            updatedAt: DateTime(2026, 11, 18, 17, 30).toUtc(),
          ),
        ],
      );
      await tester.pumpAndSettle();
      expect(app.notes.changedElsewhere('standup'), isTrue);

      final palette = Theme.of(
        tester.element(find.byType(Sidebar)),
      ).extension<CalcPalette>()!;
      Text time() => tester.widget<Text>(
        find.descendant(of: find.byType(Sidebar), matching: find.text('17:30')),
      );
      expect(time().style!.color, palette.textPrimary);
      expect(time().semanticsLabel, 'changed on another device, 17:30');
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Tooltip &&
              widget.message == 'Changed on another device',
        ),
        findsOneWidget,
      );
      final quiet = tester.widget<Text>(
        find.descendant(of: find.byType(Sidebar), matching: find.text('6:10')),
      );
      expect(quiet.style!.color, palette.textTertiary);
      double weight(Text text) => text.style!.fontVariations!
          .firstWhere((variation) => variation.axis == 'wght')
          .value;
      expect(weight(time()), greaterThan(weight(quiet)));

      await tester.tap(find.byKey(const ValueKey('standup')));
      await tester.pumpAndSettle();
      expect(
        time().style!.color,
        palette.textSecondary,
        reason: "open, in the open row's grey",
      );
      await tester.tap(
        find.descendant(
          of: find.byType(Sidebar),
          matching: find.text('Gym plan'),
        ),
      );
      await tester.pumpAndSettle();
      expect(app.notes.changedElsewhere('standup'), isFalse);
      expect(time().style!.color, palette.textTertiary);
      semantics.dispose();
    });
  });

  group('the recap icon', () {
    testWidgets('says what it will do in each state', (tester) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: false);
      final semantics = tester.ensureSemantics();
      await _tall(tester, 6000);

      String label(String key) => tester.getSemantics(_key(key)).label;
      expect(label('recap-icon-month-2026-11-1'), 'Recap of November so far');
      expect(
        find.descendant(
          of: _key('recap-icon-month-2026-11-1'),
          matching: _key('recap-going-pie'),
        ),
        findsOneWidget,
      );
      expect(label('recap-icon-month-2026-10-1'), 'Make a recap of October');
      expect(
        find.bySemanticsLabel('Too little in 2025 for a recap'),
        findsOneWidget,
      );
      expect(
        tester.getSize(_key('recap-icon-month-2026-10-1')),
        const Size(24, 24),
      );
      semantics.dispose();
    });

    testWidgets('resting the pointer on it says the same (KAP-1049)', (
      tester,
    ) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: false);
      await _tall(tester, 6000);
      final icon = _key('recap-icon-month-2026-10-1');
      await _reach(tester, icon);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(icon));
      await tester.pumpAndSettle(const Duration(seconds: 1));
      expect(find.text('Make a recap of October'), findsOneWidget);
    });

    for (final phone in [true, false]) {
      testWidgets("a month's drawer offers the month and the year, and ‹ steps "
          'to the month before (${phone ? 'phone' : 'desktop'})', (
        tester,
      ) async {
        final app = TimelineApp()..sample();
        await app.pump(tester, phone: phone);
        await _reach(tester, _key('recap-icon-month-2026-10-1'));
        await tester.tap(_key('recap-icon-month-2026-10-1'));
        await tester.pumpAndSettle();
        expect(find.text('October recap'), findsOneWidget);
        expect(_key('recap-period-month'), findsOneWidget);
        expect(_key('recap-period-year'), findsOneWidget);
        expect(_key('recap-period-day'), findsNothing);
        expect(_key('recap-period-week'), findsNothing);

        await tester.tap(_key('recap-period-month'));
        await tester.pumpAndSettle();
        await tester.tap(_key('recap-step-previous'));
        await tester.pumpAndSettle();
        expect(find.textContaining('September'), findsWidgets);
      });
    }

    testWidgets('is a 44 pt target on a phone', (tester) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: true);
      await _reach(tester, _key('recap-icon-month-2026-10-1'));
      expect(
        tester.getSize(_key('recap-icon-month-2026-10-1')),
        const Size(44, 44),
      );
    });

    testWidgets('too little opens the small drawer, where Ask Kapy AI is all '
        'there is', (tester) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: true);
      await _reach(tester, _key('recap-icon-year-2025-1-1'));
      await tester.tap(_key('recap-icon-year-2025-1-1'));
      await tester.pumpAndSettle();
      expect(_key('recap-drawer'), findsOneWidget);
      expect(find.textContaining('Ask Kapy AI'), findsWidgets);
      expect(find.text('Create recap'), findsNothing);
    });

    testWidgets('fills a pie while a recap is being made, then goes back', (
      tester,
    ) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: false);
      final semantics = tester.ensureSemantics();
      final engine = GatedEngine();
      app.ai.engine = engine;
      final maker = TimelineApp.makerOf(tester);
      final icon = _key('recap-icon-month-2026-10-1');
      await _reach(tester, icon);
      final october = RecapPeriod.containing(
        DateTime(2026, 10, 1),
        RecapKind.month,
        firstWeekday: DateTime.sunday,
      );

      final made = maker.make(maker.quote(october));
      await tester.pump();
      final progress = maker.progressOf(october)!;
      expect(
        tester.getSemantics(icon).label,
        'Making the recap of October, 0 of ${progress.parts} parts done',
      );
      expect(
        find.descendant(of: icon, matching: _key('recap-making-pie')),
        findsOneWidget,
      );

      while (engine.waiting.isNotEmpty) {
        engine.fail(StateError('offline'));
        await tester.pump();
      }
      await made;
      await tester.pumpAndSettle();
      expect(maker.progressOf(october), isNull);
      expect(tester.getSemantics(icon).label, 'Make a recap of October');
      expect(_key('recap-making-pie'), findsNothing);
      semantics.dispose();
    });

    testWidgets('is not there while Kapy AI is not in the build', (
      tester,
    ) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: true, kapyAi: false);
      expect(_key('recap-heading-day-2026-11-19'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) => switch (widget.key) {
            ValueKey<String>(:final value) => value.startsWith('recap-icon-'),
            _ => false,
          },
        ),
        findsNothing,
      );
    });

    testWidgets('is not on a day, only on a month and a year', (tester) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: false);
      await _tall(tester, 6000);
      final days = find.byWidgetPredicate(
        (widget) => switch (widget.key) {
          ValueKey<String>(:final value) => value.startsWith('recap-icon-day-'),
          _ => false,
        },
      );
      expect(days, findsNothing);
      expect(
        find.byWidgetPredicate(
          (widget) => switch (widget.key) {
            ValueKey<String>(:final value) => value.startsWith(
              'recap-icon-week-',
            ),
            _ => false,
          },
        ),
        findsNothing,
      );
      expect(_key('recap-icon-month-2026-11-1'), findsOneWidget);
      expect(_key('recap-icon-year-2025-1-1'), findsOneWidget);
    });

    testWidgets('is not there while Kapy AI is off', (tester) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: false);
      await _tall(tester, 6000);
      expect(_key('recap-icon-month-2026-10-1'), findsOneWidget);
      app.ai.enabled = false;
      await tester.pumpAndSettle();
      expect(_key('day-heading-2026-11-19'), findsOneWidget);
      expect(_key('recap-icon-month-2026-10-1'), findsNothing);
    });
  });

  group('the drawer from the icon', () {
    testWidgets('opens as a sheet on a phone, and Ask opens the ask box '
        'about the month (KAP-1000)', (tester) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: true);
      app.ai.periods = (period) => KapyPeriodRead.gather(
        period,
        store: app.notes,
        tasks: TaskBoard.read(
          entries: const [],
          notes: app.notes.notes,
          docOf: (_) => null,
        ),
        tags: TagStore(app.store),
        folders: FolderStore(app.store).tree,
        displayTime: (instant) => instant.toLocal(),
      );
      await _reach(tester, _key('recap-icon-month-2026-10-1'));
      await tester.tap(_key('recap-icon-month-2026-10-1'));
      await tester.pumpAndSettle();
      expect(_key('recap-drawer'), findsOneWidget);
      expect(
        find.ancestor(
          of: _key('recap-drawer'),
          matching: find.byType(BottomSheet),
        ),
        findsOneWidget,
      );
      expect(find.text('October recap'), findsWidgets);

      await tester.tap(_key('recap-ask'));
      await tester.pumpAndSettle();
      expect(_key('recap-drawer'), findsNothing);
      expect(_key('kapy-ask-box'), findsOneWidget);
      expect(_key('kapy-ask-period'), findsOneWidget);
      expect(app.ai.calls, isEmpty, reason: 'nothing is asked until sent');
      await tester.enterText(_key('kapy-ask-field'), 'What did I ship?');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pumpAndSettle();
      expect(app.ai.calls, contains('newChat'));
      expect(
        app.ai.calls.where((call) => call.startsWith('askPeriod:')),
        hasLength(1),
      );
      expect(
        TimelineApp.makerOf(tester).hasRecap(
          RecapPeriod.containing(
            DateTime(2026, 10, 1),
            RecapKind.month,
            firstWeekday: DateTime.sunday,
          ),
        ),
        isFalse,
      );
    });

    testWidgets("a day's date picks that day on a desktop, and a month's icon "
        'still opens its recap without picking a day (KAPY-153)', (
      tester,
    ) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: false);
      await _tall(tester, 6000);
      DateTime? picked() =>
          tester.widget<DayNavigator>(find.byType(DayNavigator)).picked;
      Finder date(String day) => _key('day-heading-$day');
      final shown = picked();

      await _reach(tester, _key('recap-icon-month-2026-10-1'));
      await tester.tap(_key('recap-icon-month-2026-10-1'));
      await tester.pumpAndSettle();
      expect(_key('recap-drawer'), findsOneWidget);
      expect(picked(), shown);
      await tester.tap(_key('recap-drawer-close'));
      await tester.pumpAndSettle();

      await tester.tap(date('2026-11-18'));
      await tester.pumpAndSettle();
      expect(picked(), DateTime(2026, 11, 18));
      expect(_key('recap-drawer'), findsNothing);
    });

    testWidgets("a day's words on a phone stay words", (tester) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: true);
      expect(
        tester
            .widgetList<PickDayHeading>(find.byType(PickDayHeading))
            .where((heading) => heading.onTap != null),
        isEmpty,
      );
    });

    testWidgets('opens as a popover beside the icon on a desktop', (
      tester,
    ) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: false);
      await _reach(tester, _key('recap-icon-month-2026-11-1'));
      final icon = tester.getRect(_key('recap-icon-month-2026-11-1'));
      await tester.tap(_key('recap-icon-month-2026-11-1'));
      await tester.pumpAndSettle();
      expect(_key('recap-drawer'), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      final drawer = tester.getRect(_key('recap-drawer'));
      final list = tester.getRect(find.byType(Sidebar));
      expect(drawer.left, greaterThanOrEqualTo(icon.right));
      expect(
        drawer.left,
        closeTo(list.right + 8, 1),
        reason: 'beside the list pane, not across its edge',
      );
      expect(drawer.top, icon.top - 24);
      expect(drawer.width, closeTo(372, 1));

      await tester.tap(_key('recap-drawer-close'));
      await tester.pumpAndSettle();
      expect(_key('recap-drawer'), findsNothing);
    });
  });
}
