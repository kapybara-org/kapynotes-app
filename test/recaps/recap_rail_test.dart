import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/period_scope.dart';
import 'package:kapy_notes/core/iconography.dart' show KapyIcon;
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_board.dart';
import 'package:kapy_notes/recaps/recap_period.dart';
import 'package:kapy_notes/ui/day_strip.dart';
import 'package:kapy_notes/ui/notes_list.dart'
    show NoteCardFace, PickDayHeading;
import 'package:kapy_notes/ui/recaps/recap_rail.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:material_ui/material_ui.dart';

import '../test_fonts.dart';
import 'recap_maker_fixtures.dart' show GatedEngine;
import 'timeline_app_fixtures.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

/// The rail's list, scrolled down until [target] is on screen.
Future<void> _reach(WidgetTester tester, Finder target) async {
  final list = find
      .ancestor(
        of: find.byType(RecapRailLine).first,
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
    for (final phone in [true, false]) {
      testWidgets(
        "this week and this month by day, then earlier months and years "
        'folded under their headings (${phone ? 'phone' : 'desktop'})',
        (tester) async {
          final app = TimelineApp()..sample();
          await app.pump(tester, phone: phone);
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
          expect(find.text('Earlier in November'), findsOneWidget);
          expect(find.text('Earlier in 2026'), findsOneWidget);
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

          final column = phone ? 24.0 : 20.0;
          final rail = tester.getRect(find.byType(RecapRailLine).first);
          final node = tester.getRect(find.byType(RecapNode).first);
          final title = tester.getTopLeft(morning);
          expect(title.dx, greaterThan(node.right));
          expect(
            node.center.dx - rail.left,
            closeTo((phone ? 20 : 16) + column / 2, 1),
          );
        },
      );
    }

    for (final phone in [true, false]) {
      testWidgets(
        "a day's words are only as wide as they are, so its line takes the "
        "rest (${phone ? 'phone' : 'desktop'})",
        (tester) async {
          final app = TimelineApp()..sample();
          await app.pump(tester, phone: phone);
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
            expect(
              tester.getRect(title).right,
              closeTo(right, 0.5),
              reason: day,
            );
          }
        },
      );
    }

    testWidgets(
      "on a desktop the pin sits 16 in from the list's margin, the word "
      "Pinned 34 in, 2 short of the days' words, and the cards at the margin "
      'with their titles 14 in',
      (tester) async {
        final app = TimelineApp()..sample();
        await app.pump(tester, phone: false);
        app.notes.pinAll(['arjun'], pinned: true);
        await tester.pumpAndSettle();
        final edge = tester.getTopLeft(find.byType(Sidebar)).dx;
        final heading = _key('sidebar-pinned-heading');
        final pinned = find.descendant(
          of: heading,
          matching: find.text('Pinned'),
        );
        final today = find.descendant(
          of: _key('recap-heading-day-2026-11-19'),
          matching: find.text('Today'),
        );
        final pin = find.descendant(
          of: heading,
          matching: find.byType(KapyIcon),
        );
        final card = find.byType(NoteCardFace);
        const margin = 16;
        expect(tester.getTopLeft(pin).dx, edge + margin + 16);
        expect(tester.getTopLeft(pinned).dx, edge + margin + 34);
        expect(tester.getTopLeft(today).dx, edge + margin + 36);
        expect(tester.getTopLeft(card).dx, edge + margin);
        expect(
          tester
              .getTopLeft(
                find.descendant(
                  of: card,
                  matching: find.text('Call with Arjun'),
                ),
              )
              .dx,
          edge + margin + 14,
        );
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

    testWidgets('the open note is revealed, its cards opened around it', (
      tester,
    ) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: false, opened: 'oct-4');
      final semantics = tester.ensureSemantics();
      final october = _key('recap-card-month-2026-10-1');
      await _reach(tester, october);
      expect(tester.getSemantics(october).label, endsWith(', open'));
      await _reach(
        tester,
        find.descendant(
          of: find.byType(Sidebar),
          matching: find.text('October 4'),
        ),
      );
      expect(find.text('October 4'), findsWidgets);
      expect(_key('recap-card-month-2026-9-1'), findsOneWidget);
      expect(
        tester.getSemantics(_key('recap-card-month-2026-9-1')).label,
        endsWith(', folded'),
      );
      semantics.dispose();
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
      expect(_key('recap-heading-day-2026-11-19'), findsOneWidget);
      expect(_key('recap-icon-month-2026-10-1'), findsNothing);
    });
  });

  group('the drawer from the icon', () {
    testWidgets('opens as a sheet on a phone, and Ask goes to Kapy AI', (
      tester,
    ) async {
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
      expect(app.ai.calls, contains('newChat'));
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

    testWidgets("a day's words pick that day on a desktop, and a month's icon "
        'still opens its recap without picking a day (KAPY-153)', (
      tester,
    ) async {
      final app = TimelineApp()..sample();
      await app.pump(tester, phone: false);
      await _tall(tester, 6000);
      DateTime? picked() =>
          tester.widget<DayStrip>(find.byType(DayStrip)).picked;
      Finder words(String day) => find.descendant(
        of: _key('recap-heading-day-$day'),
        matching: find.byType(PickDayHeading),
      );
      final shown = picked();

      await _reach(tester, _key('recap-icon-month-2026-10-1'));
      await tester.tap(_key('recap-icon-month-2026-10-1'));
      await tester.pumpAndSettle();
      expect(_key('recap-drawer'), findsOneWidget);
      expect(picked(), shown);
      await tester.tap(_key('recap-drawer-close'));
      await tester.pumpAndSettle();

      await tester.tap(words('2026-11-18'));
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
