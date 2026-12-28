import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/task_board.dart';
import 'package:kapy_notes/data/time_zones.dart';
import 'package:kapy_notes/recaps/recap_digest.dart';
import 'package:kapy_notes/recaps/recap_period.dart';
import 'package:kapy_notes/recaps/recap_record.dart';
import 'package:kapy_notes/recaps/recap_timeline.dart';
import 'package:kapy_notes/ui/recaps/recap_rail.dart' show recapSectionLabel;

import 'recap_fixtures.dart';

String _iso(DateTime day) =>
    '${day.year}-${day.month.toString().padLeft(2, '0')}-'
    '${day.day.toString().padLeft(2, '0')}';

/// The rows as lines: a day with its notes, a card folded (+) or open (-),
/// and a section heading, each indented once for every open card above it
/// that holds it.
List<String> _lay(List<RecapRow> rows) {
  final open = <RecapPeriod>[];
  String indent(DateTime first, DateTime last) {
    while (open.isNotEmpty &&
        (first.isBefore(open.last.first) || last.isAfter(open.last.last))) {
      open.removeLast();
    }
    return '  ' * open.length;
  }

  return [
    for (final row in rows)
      switch (row) {
        RecapDayRow(:final day) =>
          '${indent(day, day)}day ${_iso(day)} '
              '${row.notes.map((note) => note.id).join(',')}',
        RecapGroupRow(:final period) => () {
          final line =
              '${indent(period.first, period.last)}${row.open ? '-' : '+'} '
              '${period.kind.name} ${_iso(period.first)}';
          if (row.open) open.add(period);
          return line;
        }(),
        RecapSectionRow(:final period) => () {
          open.clear();
          return row.thisWeek
              ? 'earlier this week'
              : period == null
              ? 'earlier years'
              : 'earlier ${period.kind.name} ${_iso(period.first)}';
        }(),
      },
  ];
}

RecapPeriod _of(int year, int month, int day, RecapKind kind) =>
    RecapPeriod.containing(
      DateTime(year, month, day),
      kind,
      firstWeekday: DateTime.monday,
    );

void main() {
  late RecapWorld world;
  late Map<String, DateTime> ownDays;
  var zone = 'Asia/Kolkata';

  setUp(() {
    world = RecapWorld();
    ownDays = {};
    zone = 'Asia/Kolkata';
  });

  DateTime displayTime(DateTime instant) => AppTimeZones.convert(instant, zone);

  TaskBoard board([List<Note>? notes]) => TaskBoard.read(
    entries: world.index.entries,
    notes: notes ?? world.notes,
    docOf: (id) => world.docs[id],
  );

  RecapTimeline timeline(
    String now, {
    List<Note>? notes,
    int firstWeekday = DateTime.monday,
    List<KapyChat> chats = const [],
    RecapProgress? Function(RecapPeriod period)? making,
    int daysInView = 0,
  }) => RecapTimeline(
    notes: notes ?? world.notes,
    tasks: board(notes),
    displayTime: displayTime,
    firstWeekday: firstWeekday,
    now: DateTime.parse(now),
    ownDay: (note) => ownDays[note.id],
    chats: chats,
    making: making,
    daysInView: daysInView,
  );

  void openAll(RecapTimeline timeline, RecapFolds folds) {
    while (true) {
      final shut = [
        for (final row in timeline.rows(folds))
          if (row is RecapGroupRow && !row.open) row.period,
      ];
      if (shut.isEmpty) return;
      folds.open(shut);
    }
  }

  RecapCounts counted(RecapPeriod period, [List<Note>? notes]) =>
      RecapCounts.of(
        period,
        notes: notes ?? world.notes,
        tasks: board(notes),
        displayTime: displayTime,
        ownDay: (note) => ownDays[note.id],
      );

  const now = '2026-11-19T06:00:00Z';

  group('the layout', () {
    setUp(() {
      world
        ..note('today', '2026-11-19T05:00:00Z')
        ..note('tue', '2026-11-17T06:00:00Z')
        ..note('late', '2026-11-15T18:45:00Z')
        ..note('nov12', '2026-11-12T06:00:00Z')
        ..note('nov3', '2026-11-03T06:00:00Z')
        ..note('oct28', '2026-10-28T06:00:00Z')
        ..note('oct10', '2026-10-10T06:00:00Z')
        ..note('sep1', '2026-09-01T06:00:00Z')
        ..note('dec30', '2025-12-30T06:00:00Z')
        ..note('jun1', '2025-06-01T06:00:00Z')
        ..note('mar3', '2024-03-03T06:00:00Z')
        ..note('secret', '2026-11-18T06:00:00Z', hidden: true)
        ..note(
          'gone',
          '2026-11-18T07:00:00Z',
          archivedAt: '2026-11-18T08:00:00Z',
        )
        ..note('old secret', '2023-05-05T06:00:00Z', hidden: true);
    });

    test('goes day by day this week and this month, then folds earlier '
        'months and years', () {
      expect(_lay(timeline(now).rows(RecapFolds())), [
        'day 2026-11-19 today',
        'day 2026-11-17 tue',
        'day 2026-11-16 late',
        'earlier month 2026-11-01',
        'day 2026-11-12 nov12',
        'day 2026-11-03 nov3',
        'earlier year 2026-01-01',
        '+ month 2026-10-01',
        '+ month 2026-09-01',
        'earlier years',
        '+ year 2025-01-01',
        '+ year 2024-01-01',
      ]);
    });

    test('each card carries its whole period\'s counts and its line', () {
      final rows = timeline(now).rows(RecapFolds());
      final october = rows.whereType<RecapGroupRow>().firstWhere(
        (row) => row.period == _of(2026, 10, 1, RecapKind.month),
      );
      expect(october.counts, const RecapCounts(notes: 2));
      expect(october.counts.line, '2 notes');
      final year = rows.whereType<RecapSectionRow>().firstWhere(
        (row) => row.period?.kind == RecapKind.year,
      );
      expect(year.period, _of(2026, 1, 1, RecapKind.year));
      expect(year.counts, const RecapCounts(notes: 8));
      expect(rows.whereType<RecapSectionRow>().last.counts, isNull);
      expect(rows.whereType<RecapSectionRow>().last.state, isNull);
    });

    test('opens a card in place, a level at a time, and folds it again', () {
      final folds = RecapFolds();
      final made = timeline(now);
      folds
        ..toggle(_of(2025, 1, 1, RecapKind.year))
        ..toggle(_of(2025, 6, 1, RecapKind.month));
      expect(_lay(made.rows(folds)), [
        'day 2026-11-19 today',
        'day 2026-11-17 tue',
        'day 2026-11-16 late',
        'earlier month 2026-11-01',
        'day 2026-11-12 nov12',
        'day 2026-11-03 nov3',
        'earlier year 2026-01-01',
        '+ month 2026-10-01',
        '+ month 2026-09-01',
        'earlier years',
        '- year 2025-01-01',
        '  + month 2025-12-01',
        '  - month 2025-06-01',
        '    day 2025-06-01 jun1',
        '+ year 2024-01-01',
      ]);
      folds.toggle(_of(2025, 1, 1, RecapKind.year));
      final folded = _lay(made.rows(folds));
      expect(folded, contains('+ year 2025-01-01'));
      expect(folded, isNot(contains('  - month 2025-06-01')));
      folds.toggle(_of(2025, 1, 1, RecapKind.year));
      expect(_lay(made.rows(folds)), contains('    day 2025-06-01 jun1'));
    });

    test('names the cards that fold a note away, outermost first', () {
      final made = timeline(now);
      expect(made.holding('jun1'), [
        _of(2025, 1, 1, RecapKind.year),
        _of(2025, 6, 1, RecapKind.month),
      ]);
      expect(made.holding('dec30'), [
        _of(2025, 1, 1, RecapKind.year),
        _of(2025, 12, 1, RecapKind.month),
      ]);
      expect(made.holding('oct28'), [_of(2026, 10, 1, RecapKind.month)]);
      expect(made.holding('nov12'), isEmpty);
      expect(made.holding('today'), isEmpty);
      expect(made.holding('late'), isEmpty);
      expect(made.holding('secret'), isEmpty);
      expect(made.holding('gone'), isEmpty);
      expect(made.holding('nobody'), isEmpty);
    });

    test('reveals a folded note by opening every card around it', () {
      final made = timeline(now);
      final folds = RecapFolds();
      var heard = 0;
      folds.addListener(() => heard++);
      folds.open(made.holding('dec30'));
      expect(heard, 1);
      expect(
        _lay(made.rows(folds)),
        containsAllInOrder([
          '- year 2025-01-01',
          '  - month 2025-12-01',
          '    day 2025-12-30 dec30',
        ]),
      );
      folds.open(made.holding('dec30'));
      folds.open(made.holding('today'));
      expect(heard, 1);
      folds.toggle(_of(2025, 12, 1, RecapKind.month));
      expect(heard, 2);
      expect(folds.isOpen(_of(2025, 12, 1, RecapKind.month)), isFalse);
    });

    test('every row counts what RecapCounts.of counts', () {
      world
        ..note('voice', '2026-11-11T06:00:00Z', attachments: [recapVoice()])
        ..note(
          'long voice',
          '2026-11-11T07:00:00Z',
          attachments: [recapVoice(hash: 'b', segments: 7)],
        )
        ..note('trip', '2026-10-05T06:00:00Z', body: 'Trip\n☐ Book\n☐ Pay');
      world.tick('2026-11-10T06:00:00Z', () {
        world.note('trip', '2026-10-05T06:00:00Z', body: 'Trip\n☑ Book\n☐ Pay');
      });
      ownDays['jun1'] = DateTime(2025, 7, 9);
      final made = timeline(now);
      final folds = RecapFolds();
      openAll(made, folds);
      final rows = made.rows(folds);
      expect(rows.length, greaterThan(20));
      for (final row in rows) {
        final (period, counts) = switch (row) {
          RecapDayRow(:final day) => () {
            final period = _of(day.year, day.month, day.day, RecapKind.day);
            return (period, made.countsOf(period));
          }(),
          RecapGroupRow() => (row.period, row.counts),
          RecapSectionRow() => (row.period, row.counts),
        };
        if (period == null) continue;
        expect(counts, counted(period), reason: '$period');
        expect(made.countsOf(period), counts);
      }
      expect(
        made.countsOf(_of(2026, 11, 9, RecapKind.week)),
        const RecapCounts(
          notes: 3,
          tasksDone: 1,
          voiceNotes: 2,
          voiceMinutes: 3,
        ),
      );
      expect(_lay(rows), contains('    day 2025-07-09 jun1'));
    });
  });

  group('from one build to the next (KAP-518)', () {
    test('an edit moves its note to the day it was made on', () {
      world
        ..note('a', '2026-11-10T05:00:00Z')
        ..note('b', '2026-11-10T06:00:00Z');
      final day10 = _of(2026, 11, 10, RecapKind.day);
      final day19 = _of(2026, 11, 19, RecapKind.day);
      expect(timeline(now).countsOf(day10), const RecapCounts(notes: 2));
      world.note('a', '2026-11-19T05:00:00Z');
      final after = timeline(now);
      expect(after.countsOf(day10), const RecapCounts(notes: 1));
      expect(after.countsOf(day19), const RecapCounts(notes: 1));
      expect(_lay(after.rows(RecapFolds())).first, 'day 2026-11-19 a');
    });

    test('a task ticked counts on the day it was ticked', () {
      world.tick('2026-11-12T05:00:00Z', () {
        world.note('list', '2026-11-12T05:00:00Z', body: 'List\n☐ Call');
      });
      final day = _of(2026, 11, 19, RecapKind.day);
      expect(timeline(now).countsOf(day).tasksDone, 0);
      world.tick('2026-11-19T05:00:00Z', () {
        world.note('list', '2026-11-19T05:00:00Z', body: 'List\n☑ Call');
      });
      expect(timeline(now).countsOf(day).tasksDone, 1);
    });
  });

  group('time zones', () {
    test('puts a note on the day it was in the person\'s own time', () {
      world
        ..note('late', '2026-11-15T18:45:00Z')
        ..note('today', '2026-11-19T05:00:00Z');
      expect(_lay(timeline(now).rows(RecapFolds())), [
        'day 2026-11-19 today',
        'day 2026-11-16 late',
      ]);
      zone = 'UTC';
      expect(_lay(timeline(now).rows(RecapFolds())), [
        'day 2026-11-19 today',
        'earlier month 2026-11-01',
        'day 2026-11-15 late',
      ]);
      zone = 'America/Los_Angeles';
      expect(_lay(timeline('2026-11-19T06:00:00Z').rows(RecapFolds())), [
        'day 2026-11-18 today',
        'earlier month 2026-11-01',
        'day 2026-11-15 late',
      ]);
    });

    test('starts over when the zone changes but keeps its name and offset', () {
      world.note('summer', '2026-07-01T06:30:00Z');
      List<String> summer() {
        final rail = timeline('2027-01-10T18:00:00Z');
        final folds = RecapFolds();
        openAll(rail, folds);
        return [
          for (final line in _lay(rail.rows(folds)))
            if (line.contains('summer')) line.trim(),
        ];
      }

      zone = 'America/Denver';
      expect(summer(), ['day 2026-07-01 summer']);
      zone = 'America/Phoenix';
      expect(summer(), ['day 2026-06-30 summer']);
    });

    test('keeps a day whole when the clocks go back', () {
      zone = 'America/New_York';
      world
        ..note('a', '2026-11-01T04:30:00Z')
        ..note('b', '2026-11-01T05:30:00Z')
        ..note('c', '2026-11-01T06:30:00Z')
        ..note('d', '2026-11-02T04:30:00Z')
        ..note('e', '2026-11-02T05:30:00Z');
      final made = timeline('2026-11-05T17:00:00Z');
      expect(_lay(made.rows(RecapFolds())), [
        'day 2026-11-02 e',
        'earlier month 2026-11-01',
        'day 2026-11-01 a,b,c,d',
      ]);
      expect(made.countsOf(_of(2026, 11, 1, RecapKind.day)).notes, 4);
    });

    test('measures how much of today has passed by the clock on the wall', () {
      zone = 'America/New_York';
      final made = timeline('2026-03-08T16:00:00Z');
      final today = _of(2026, 3, 8, RecapKind.day);
      expect(made.today, DateTime(2026, 3, 8));
      expect(made.stateOf(today).stage, RecapStage.going);
      expect(made.stateOf(today).passed, closeTo(0.5, 1e-9));
    });

    test('starts weeks on the day the person\'s weeks start', () {
      world
        ..note('sun', '2026-11-15T06:00:00Z')
        ..note('today', '2026-11-19T05:00:00Z');
      expect(
        _lay(timeline(now, firstWeekday: DateTime.sunday).rows(RecapFolds())),
        ['day 2026-11-19 today', 'day 2026-11-15 sun'],
      );
      expect(_lay(timeline(now).rows(RecapFolds())), [
        'day 2026-11-19 today',
        'earlier month 2026-11-01',
        'day 2026-11-15 sun',
      ]);
    });
  });

  group('period edges', () {
    test('puts each day under its own month, in a week across two', () {
      world
        ..note('sep29', '2026-09-29T06:00:00Z')
        ..note('oct2', '2026-10-02T06:00:00Z');
      final made = timeline(now);
      final folds = RecapFolds()
        ..open([
          _of(2026, 10, 1, RecapKind.month),
          _of(2026, 9, 1, RecapKind.month),
        ]);
      expect(_lay(made.rows(folds)), [
        'earlier year 2026-01-01',
        '- month 2026-10-01',
        '  day 2026-10-02 oct2',
        '- month 2026-09-01',
        '  day 2026-09-29 sep29',
      ]);
      expect(made.countsOf(_of(2026, 9, 1, RecapKind.month)).notes, 1);
      expect(made.countsOf(_of(2026, 9, 28, RecapKind.week)).notes, 2);
      expect(made.holding('sep29'), [_of(2026, 9, 1, RecapKind.month)]);
    });

    test('crosses the new year day by day, and folds the old year whole', () {
      world
        ..note('nyd', '2026-01-01T06:00:00Z')
        ..note('eve', '2025-12-31T06:00:00Z')
        ..note('mon', '2025-12-29T06:00:00Z')
        ..note('dec20', '2025-12-20T06:00:00Z')
        ..note('y24', '2024-12-31T06:00:00Z');
      final made = timeline('2026-01-02T06:00:00Z');
      final folds = RecapFolds()
        ..open([
          _of(2025, 1, 1, RecapKind.year),
          _of(2025, 12, 1, RecapKind.month),
        ]);
      expect(_lay(made.rows(folds)), [
        'day 2026-01-01 nyd',
        'day 2025-12-31 eve',
        'day 2025-12-29 mon',
        'earlier years',
        '- year 2025-01-01',
        '  - month 2025-12-01',
        '    day 2025-12-20 dec20',
        '+ year 2024-01-01',
      ]);
      expect(made.countsOf(_of(2025, 1, 1, RecapKind.year)).notes, 3);
      expect(made.holding('y24'), [
        _of(2024, 1, 1, RecapKind.year),
        _of(2024, 12, 1, RecapKind.month),
      ]);
      expect(made.holding('eve'), isEmpty);
    });

    for (final todayApart in [false, true]) {
      final layout = todayApart ? 'a computer' : 'a phone';

      test("on $layout on 8 January, January 2027 heads January's earlier "
          "days, with the month's counts and recap (KAP-984)", () {
        world
          ..note('fri', '2027-01-08T06:00:00Z')
          ..note('wed', '2027-01-06T06:00:00Z')
          ..note('sat', '2027-01-02T06:00:00Z')
          ..note('dec29', '2026-12-29T06:00:00Z');
        final made = timeline('2027-01-08T06:00:00Z');
        final rows = made.rows(RecapFolds(), todayApart: todayApart);
        expect(_lay(rows), [
          'day 2027-01-08 fri',
          if (todayApart) 'earlier month 2027-01-01',
          'day 2027-01-06 wed',
          if (!todayApart) 'earlier month 2027-01-01',
          'day 2027-01-02 sat',
          'earlier years',
          '+ year 2026-01-01',
        ]);
        final january = _of(2027, 1, 1, RecapKind.month);
        final heading = rows.whereType<RecapSectionRow>().first;
        expect(heading.period, january);
        expect(recapSectionLabel(heading.period), 'January 2027');
        expect(
          recapSectionLabel(heading.period, today: DateTime(2027, 1, 8)),
          'Earlier in January',
          reason: 'a computer\'s list, under Today (KAP-1049)',
        );
        expect(
          recapSectionLabel(heading.period, today: DateTime(2027, 2, 1)),
          'January 2027',
          reason: 'a month that is over keeps its name',
        );
        expect(heading.counts, made.countsOf(january));
        expect(heading.counts!.notes, 3);
        expect(heading.state!.stage, made.stateOf(january).stage);
        expect(made.holding('sat'), isEmpty);
        expect(made.holding('dec29'), [
          _of(2026, 1, 1, RecapKind.year),
          _of(2026, 12, 1, RecapKind.month),
        ]);
      });

      test('on $layout on 2 January, with the week reaching back into '
          'December, nothing reads Earlier this year (KAP-984)', () {
        world
          ..note('sat', '2027-01-02T06:00:00Z')
          ..note('fri', '2027-01-01T06:00:00Z')
          ..note('tue', '2026-12-29T06:00:00Z')
          ..note('dec20', '2026-12-20T06:00:00Z');
        final made = timeline('2027-01-02T06:00:00Z');
        expect(_lay(made.rows(RecapFolds(), todayApart: todayApart)), [
          'day 2027-01-02 sat',
          if (todayApart) 'earlier this week',
          'day 2027-01-01 fri',
          'day 2026-12-29 tue',
          'earlier years',
          '+ year 2026-01-01',
        ]);
      });

      test('on $layout in February, Earlier this year comes back over '
          'January (KAP-984)', () {
        world
          ..note('tue', '2027-02-09T06:00:00Z')
          ..note('feb3', '2027-02-03T06:00:00Z')
          ..note('jan20', '2027-01-20T06:00:00Z')
          ..note('dec5', '2026-12-05T06:00:00Z');
        final made = timeline('2027-02-10T06:00:00Z');
        expect(_lay(made.rows(RecapFolds(), todayApart: todayApart)), [
          if (todayApart) 'earlier month 2027-02-01',
          'day 2027-02-09 tue',
          if (!todayApart) 'earlier month 2027-02-01',
          'day 2027-02-03 feb3',
          'earlier year 2027-01-01',
          '+ month 2027-01-01',
          'earlier years',
          '+ year 2026-01-01',
        ]);
        expect(
          recapSectionLabel(_of(2027, 1, 1, RecapKind.year)),
          'Earlier this year',
        );
      });
    }

    test('gives the periods still going no row at the top', () {
      world
        ..note('nyd', '2029-01-01T06:00:00Z')
        ..note('old', '2028-12-20T06:00:00Z');
      expect(_lay(timeline('2029-01-01T06:00:00Z').rows(RecapFolds())), [
        'day 2029-01-01 nyd',
        'earlier years',
        '+ year 2028-01-01',
      ]);
    });

    test('gives an empty period no row, and a heading with nothing under '
        'it none', () {
      expect(timeline(now).rows(RecapFolds()), isEmpty);
      world.note('trip', '2026-11-17T06:00:00Z', body: 'Trip\n☐ Book');
      world.tick('2026-11-11T06:00:00Z', () {
        world.note('trip', '2026-11-17T06:00:00Z', body: 'Trip\n☑ Book');
      });
      world.note('may', '2026-05-12T06:00:00Z');
      final made = timeline(now);
      expect(_lay(made.rows(RecapFolds())), [
        'day 2026-11-17 trip',
        'earlier year 2026-01-01',
        '+ month 2026-05-01',
      ]);
      expect(
        made.countsOf(_of(2026, 11, 9, RecapKind.week)),
        const RecapCounts(tasksDone: 1),
      );
    });
  });

  group('notes that never count', () {
    test(
      'leaves out hidden, archived and deleted notes and what they hold',
      () {
        world
          ..note('kept', '2026-11-03T06:00:00Z')
          ..note('trash', '2026-11-03T07:00:00Z', attachments: [recapVoice()])
          ..note('secret', '2026-11-04T06:00:00Z', body: 'Bank\n☐ PIN')
          ..note('shelved', '2026-10-04T06:00:00Z', body: 'Old\n☐ Box');
        world.tick('2026-11-05T06:00:00Z', () {
          world
            ..note(
              'secret',
              '2026-11-04T06:00:00Z',
              body: 'Bank\n☑ PIN',
              attachments: [recapVoice(hash: 'secret')],
              hidden: true,
            )
            ..note(
              'shelved',
              '2026-10-04T06:00:00Z',
              body: 'Old\n☑ Box',
              archivedAt: '2026-11-05T06:00:00Z',
            );
        });
        return world.load().then((store) {
          store.holdDelete(['trash']);
          final active = store.notes;
          expect(active.map((note) => note.id), ['kept']);
          final made = timeline(now, notes: active);
          final folds = RecapFolds();
          openAll(made, folds);
          expect(_lay(made.rows(folds)), [
            'earlier month 2026-11-01',
            'day 2026-11-03 kept',
          ]);
          expect(
            made.countsOf(_of(2026, 1, 1, RecapKind.year)),
            const RecapCounts(notes: 1),
          );
          expect(made.holding('secret'), isEmpty);
          expect(made.holding('trash'), isEmpty);

          final given = timeline(now);
          expect(
            given.countsOf(_of(2026, 11, 2, RecapKind.week)),
            counted(_of(2026, 11, 2, RecapKind.week)),
          );
          expect(given.countsOf(_of(2026, 1, 1, RecapKind.year)).notes, 2);
          expect(given.countsOf(_of(2026, 1, 1, RecapKind.year)).tasksDone, 0);
        });
      },
    );
  });

  group('days as the notes list shows them', () {
    test('leaves a note waiting for a later day off until that day', () {
      world
        ..note('today', '2026-11-19T05:00:00Z')
        ..note('waits', '2026-11-03T06:00:00Z');
      ownDays['waits'] = DateTime(2026, 11, 24);
      return world.load().then((_) {
        final made = timeline(now);
        final folds = RecapFolds();
        openAll(made, folds);
        expect(_lay(made.rows(folds)), ['day 2026-11-19 today']);
        expect(made.holding('waits'), isEmpty);
        expect(made.countsOf(made.week).notes, 1);
      });
    });

    test('puts an edit from a clock ahead of this one under today', () {
      world
        ..note('today', '2026-11-19T05:00:00Z')
        ..note('ahead', '2026-11-21T05:00:00Z');
      return world.load().then((_) {
        final made = timeline(now);
        expect(_lay(made.rows(RecapFolds())), ['day 2026-11-19 today,ahead']);
        expect(made.countsOf(made.week).notes, 2);
      });
    });

    test('reveals a note once, opening its cards without telling anyone', () {
      world
        ..note('today', '2026-11-19T05:00:00Z')
        ..note('oct1', '2026-10-01T06:00:00Z')
        ..note('nov3', '2026-11-03T06:00:00Z');
      return world.load().then((_) {
        final made = timeline(now);
        final folds = RecapFolds();
        var heard = 0;
        folds.addListener(() => heard++);
        folds.reveal('oct1', made.holding);
        expect(heard, 0);
        final october = _of(2026, 10, 1, RecapKind.month);
        expect(folds.isOpen(october), isTrue);
        expect(made.holding('oct1'), [october]);
        folds.toggle(october);
        folds.reveal('oct1', made.holding);
        expect(
          folds.isOpen(october),
          isFalse,
          reason: 'folded again, it stays',
        );
        folds.reveal(null, made.holding);
        folds.reveal('today', made.holding);
        expect(folds.isOpen(october), isFalse);
        folds.reveal('oct1', made.holding);
        expect(folds.isOpen(october), isTrue, reason: 'revealed afresh');
        expect(heard, 1);
      });
    });
  });

  group('recap state', () {
    KapyChat recap(RecapPeriod period, DateTime at) => recapChat(
      null,
      record: RecapRecord(
        period: period,
        timeZone: 'Asia/Kolkata',
        firstWeekday: DateTime.monday,
        madeAt: at,
        numbers: const RecapNumbers(
          counts: RecapCounts(notes: 6),
          chart: [1, 1, 1, 1, 1, 1, 0],
          longestRun: 6,
          topics: [],
          previous: RecapCounts(),
        ),
        fingerprint: '0123456789abcdef',
      ),
      answer: 'TITLE: A week',
      model: KapyModel.cloud,
      now: at,
    );

    setUp(() {
      world.note('today', '2026-11-19T05:00:00Z');
      for (var day = 2; day <= 7; day++) {
        world.note('nov$day', '2026-11-0${day}T06:00:00Z');
      }
      world
        ..note('nov12', '2026-11-12T06:00:00Z')
        ..note('oct1', '2026-10-01T06:00:00Z');
      for (var day = 1; day <= 12; day++) {
        world.note(
          'sep$day',
          '2026-09-${day.toString().padLeft(2, '0')}T06:00:00Z',
        );
      }
      for (var day = 1; day <= 10; day++) {
        world.note(
          'aug$day',
          '2026-08-${day.toString().padLeft(2, '0')}T06:00:00Z',
        );
      }
    });

    final september = _of(2026, 9, 1, RecapKind.month);

    test('tells ready, made, too little and still going apart', () {
      final older = recap(september, DateTime.utc(2026, 11, 9));
      final newer = recap(september, DateTime.utc(2026, 11, 10));
      final plain = KapyChat(
        id: 'plain',
        title: 'Plans',
        createdAt: DateTime.utc(2026, 11, 9),
        updatedAt: DateTime.utc(2026, 11, 9),
        model: KapyModel.cloud,
      );
      final made = timeline(now, chats: [plain, newer, older]);
      final rows = {
        for (final row in made.rows(RecapFolds()))
          if (row
              case RecapGroupRow(:final period, :final state) ||
                  RecapSectionRow(period: final period?, :final state?))
            period: state,
      };
      expect(rows[september]!.stage, RecapStage.made);
      expect(rows[september]!.chat, same(newer));
      expect(
        rows[_of(2026, 10, 1, RecapKind.month)]!.stage,
        RecapStage.tooLittle,
      );
      expect(rows[_of(2026, 8, 1, RecapKind.month)]!.stage, RecapStage.ready);
      expect(
        rows.keys.where(
          (period) =>
              period.kind == RecapKind.day || period.kind == RecapKind.week,
        ),
        isEmpty,
        reason: 'only a month and a year have a recap to show',
      );

      final month = made
          .rows(RecapFolds())
          .whereType<RecapSectionRow>()
          .first
          .state!;
      expect(month.stage, RecapStage.going);
      expect(month.passed, closeTo((18 + 11.5 / 24) / 30, 1e-9));
    });

    test('shows the parts of a recap being made over every other state', () {
      final august = _of(2026, 8, 1, RecapKind.month);
      final november = _of(2026, 11, 19, RecapKind.month);
      final progress = <RecapPeriod, RecapProgress>{
        august: (made: 1, parts: 2),
        september: (made: 0, parts: 2),
        november: (made: 0, parts: 1),
      };
      final line = timeline(
        now,
        chats: [recap(september, DateTime.utc(2026, 11, 9))],
        making: (period) => progress[period],
      );
      for (final MapEntry(key: period, value: (:made, :parts))
          in progress.entries) {
        final state = line.stateOf(period);
        expect(state.stage, RecapStage.making);
        expect(state.made, made);
        expect(state.parts, parts);
      }
      progress.remove(september);
      expect(line.stateOf(september).stage, RecapStage.made);
    });

    test('marks only the period a recap was made of', () {
      final made = timeline(
        now,
        chats: [recap(september, DateTime.utc(2026, 11, 9))],
      );
      expect(made.stateOf(september).stage, RecapStage.made);
      expect(
        made.stateOf(_of(2026, 8, 1, RecapKind.month)).stage,
        RecapStage.ready,
      );
      expect(
        made.stateOf(_of(2026, 9, 1, RecapKind.year)).stage,
        isNot(RecapStage.made),
        reason: 'a year is not the month it holds',
      );
    });

    test('leaves a day or week recap an older build made alone', () {
      final old = [
        recap(_of(2026, 11, 2, RecapKind.week), DateTime.utc(2026, 11, 9)),
        recap(_of(2026, 11, 19, RecapKind.day), DateTime.utc(2026, 11, 20)),
      ];
      final bare = timeline(now);
      final made = timeline(now, chats: old);
      expect(
        [for (final row in made.rows(RecapFolds())) row.runtimeType],
        [for (final row in bare.rows(RecapFolds())) row.runtimeType],
      );
      for (final period in [september, _of(2026, 11, 19, RecapKind.month)]) {
        expect(made.stateOf(period).stage, bare.stateOf(period).stage);
      }
    });
  });

  group('keeps the last 15 days with notes in view (KAP-960)', () {
    RecapTimeline kept(String now, {int firstWeekday = DateTime.monday}) =>
        timeline(
          now,
          firstWeekday: firstWeekday,
          daysInView: RecapTimeline.keptInView,
        );

    /// A note on each of [days] days, one every [every] days back from
    /// [last], named by its day.
    void notesBack(String last, int days, {int every = 1}) {
      final start = DateTime.parse(last);
      for (var i = 0; i < days; i++) {
        final day = DateTime.utc(
          start.year,
          start.month,
          start.day - i * every,
        );
        world.note(_iso(day), '${_iso(day)}T06:00:00Z');
      }
    }

    test('on 2 January, the list reads today, this week and December with '
        'its days, and 2026 holds the months still folded, its counts the '
        'whole year', () {
      notesBack('2027-01-02', 120);
      final made = kept('2027-01-02T06:00:00Z');
      final lay = _lay(made.rows(RecapFolds(), todayApart: true));
      expect(lay.take(8), [
        'day 2027-01-02 2027-01-02',
        'earlier this week',
        'day 2027-01-01 2027-01-01',
        'day 2026-12-31 2026-12-31',
        'day 2026-12-30 2026-12-30',
        'day 2026-12-29 2026-12-29',
        'day 2026-12-28 2026-12-28',
        'earlier month 2026-12-01',
      ]);
      expect(lay.skip(8).take(27), [
        for (var day = 27; day >= 1; day--)
          'day 2026-12-${day.toString().padLeft(2, '0')} '
              '2026-12-${day.toString().padLeft(2, '0')}',
      ]);
      expect(lay.skip(35), ['earlier years', '+ year 2026-01-01']);
      final year = _of(2026, 1, 1, RecapKind.year);
      expect(made.countsOf(year), counted(year));
      expect(made.countsOf(year).notes, 118);

      final folds = RecapFolds()..open([year]);
      expect(_lay(made.rows(folds, todayApart: true)).skip(36), [
        '- year 2026-01-01',
        '  + month 2026-11-01',
        '  + month 2026-10-01',
        '  + month 2026-09-01',
      ]);
      final december = _of(2026, 12, 1, RecapKind.month);
      final november = _of(2026, 11, 1, RecapKind.month);
      expect(made.holding('2026-12-10'), isEmpty);
      expect(made.holding('2026-11-10'), [year, november]);
      expect(made.folds(year, DateTime(2026, 12, 10)), isFalse);
      expect(made.folds(december, DateTime(2026, 12, 10)), isFalse);
      expect(made.folds(year, DateTime(2026, 11, 10)), isTrue);
      expect(made.folds(november, DateTime(2026, 11, 10)), isTrue);
    });

    test('a phone shows the same whole months, under their names', () {
      notesBack('2027-01-02', 120);
      final lay = _lay(kept('2027-01-02T06:00:00Z').rows(RecapFolds()));
      expect(lay.where((line) => line.startsWith('earlier')), [
        'earlier month 2026-12-01',
        'earlier years',
      ]);
      expect(lay.last, '+ year 2026-01-01');
      expect(lay.where((line) => line.startsWith('day')).length, 33);
    });

    test('a rare writer opens months back until 15 days show, and the rest '
        'fold', () {
      notesBack('2026-11-19', 40, every: 6);
      final made = kept(now);
      final lay = _lay(made.rows(RecapFolds(), todayApart: true));
      final days = lay.where((line) => line.startsWith('day')).length;
      expect(days, greaterThanOrEqualTo(15));
      expect(days - 5, lessThan(15), reason: 'stops at the month that does it');
      expect(lay.where((line) => line.startsWith('earlier month')), [
        'earlier month 2026-11-01',
        'earlier month 2026-10-01',
        'earlier month 2026-09-01',
        'earlier month 2026-08-01',
      ]);
      expect(lay.skip(lay.indexOf('earlier year 2026-01-01')), [
        'earlier year 2026-01-01',
        '+ month 2026-07-01',
        '+ month 2026-06-01',
        '+ month 2026-05-01',
        '+ month 2026-04-01',
        '+ month 2026-03-01',
      ]);
    });

    test('fewer than 15 days with notes in all folds nothing', () {
      notesBack('2026-11-19', 14, every: 20);
      final rows = kept(now).rows(RecapFolds(), todayApart: true);
      expect(rows.whereType<RecapGroupRow>(), isEmpty);
      expect(rows.whereType<RecapDayRow>().length, 14);
    });

    test('a month without notes before this week is passed over, not '
        'shown empty', () {
      notesBack('2026-11-19', 1);
      notesBack('2026-09-20', 10);
      notesBack('2026-07-20', 10);
      for (final todayApart in [false, true]) {
        final lay = _lay(kept(now).rows(RecapFolds(), todayApart: todayApart));
        expect(lay.where((line) => line.startsWith('earlier month')), [
          'earlier month 2026-09-01',
          'earlier month 2026-07-01',
        ]);
        expect(lay.where((line) => line.startsWith('day')).length, 21);
      }
    });

    for (final (before, shows) in [
      (9, ['earlier month 2026-12-01']),
      (5, ['earlier month 2026-12-01', 'earlier month 2026-11-01']),
    ]) {
      test('a week reaching back into last month counts its days there once, '
          'with $before more days of notes in December', () {
        notesBack('2027-01-02', 6);
        notesBack('2026-12-0$before', before);
        notesBack('2026-11-20', 11);
        for (final todayApart in [false, true]) {
          final lay = _lay(
            kept(
              '2027-01-02T06:00:00Z',
            ).rows(RecapFolds(), todayApart: todayApart),
          );
          expect(lay.where((line) => line.startsWith('earlier month')), shows);
        }
      });
    }

    test('a year whose every month shows its days has no card', () {
      notesBack('2027-01-02', 14, every: 5);
      for (final todayApart in [false, true]) {
        final lay = _lay(
          kept(
            '2027-01-02T06:00:00Z',
          ).rows(RecapFolds(), todayApart: todayApart),
        );
        expect(lay, isNot(contains('earlier years')));
        expect(lay.where((line) => line.startsWith('day')).length, 14);
      }
    });

    test('an empty library has no rows', () {
      expect(kept(now).rows(RecapFolds()), isEmpty);
      expect(kept(now).rows(RecapFolds(), todayApart: true), isEmpty);
    });

    test('a month opened by hand before it came into view stays out of the '
        'way, and an older one opened by hand still opens', () {
      notesBack('2026-12-02', 90);
      final made = kept('2026-12-02T06:00:00Z');
      final november = _of(2026, 11, 1, RecapKind.month);
      final october = _of(2026, 10, 1, RecapKind.month);
      final folds = RecapFolds()..open([november, october]);
      final lay = _lay(made.rows(folds, todayApart: true));
      expect(lay, contains('earlier month 2026-11-01'));
      expect(lay, isNot(contains('- month 2026-11-01')));
      expect(lay, contains('- month 2026-10-01'));
      expect(lay, contains('  day 2026-10-15 2026-10-15'));
    });

    for (final firstWeekday in [
      DateTime.sunday,
      DateTime.monday,
      DateTime.saturday,
    ]) {
      for (final today in [
        '2027-01-01',
        '2027-01-02',
        '2027-01-04',
        '2027-01-16',
        '2027-01-31',
        '2026-11-30',
        '2026-12-01',
      ]) {
        for (final every in [1, 3, 9]) {
          test(
            'weeks from ${['', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][firstWeekday]}, '
            'on $today with a note every $every days: whole months, 15 days '
            'in view, and every folded note found',
            () {
              notesBack(today, 400 ~/ every, every: every);
              final made = kept(
                '${today}T06:00:00Z',
                firstWeekday: firstWeekday,
              );
              for (final todayApart in [false, true]) {
                final rows = made.rows(RecapFolds(), todayApart: todayApart);
                final shown = {
                  for (final row in rows.whereType<RecapDayRow>())
                    for (final note in row.notes) note.id,
                };
                expect(
                  shown.length,
                  greaterThanOrEqualTo(RecapTimeline.keptInView),
                );
                final months = {
                  for (final row in rows.whereType<RecapDayRow>())
                    _of(row.day.year, row.day.month, 1, RecapKind.month),
                };
                for (final note in world.notes) {
                  final itsMonth = _of(
                    note.updatedAt.year,
                    note.updatedAt.month,
                    1,
                    RecapKind.month,
                  );
                  final day = DateTime(
                    note.updatedAt.year,
                    note.updatedAt.month,
                    note.updatedAt.day,
                  );
                  final inWeek = !day.isBefore(made.week.first);
                  expect(
                    shown.contains(note.id),
                    inWeek || months.contains(itsMonth),
                    reason: '${note.id}: a month shows whole or not at all',
                  );
                  expect(
                    made.holding(note.id).isEmpty,
                    shown.contains(note.id),
                    reason: note.id,
                  );
                  if (!shown.contains(note.id)) {
                    final folds = RecapFolds()..open(made.holding(note.id));
                    expect(
                      made
                          .rows(folds, todayApart: todayApart)
                          .whereType<RecapDayRow>()
                          .any((row) => row.notes.contains(note)),
                      isTrue,
                      reason: '${note.id} revealed',
                    );
                    expect(
                      made.folds(made.holding(note.id).last, day),
                      isTrue,
                      reason: note.id,
                    );
                  }
                }
                final groups = rows.whereType<RecapGroupRow>();
                for (final group in groups) {
                  expect(months.contains(group.period), isFalse);
                }
                // No more months than it takes: without the oldest month
                // shown before this one, fewer than 15 days would show.
                final earlier = [
                  for (final month in months)
                    if (month.first.isBefore(made.month.first) &&
                        month.first.isBefore(made.week.first))
                      month,
                ]..sort((a, b) => a.first.compareTo(b.first));
                if (earlier.isNotEmpty) {
                  final oldest = earlier.first;
                  final days = rows.whereType<RecapDayRow>();
                  expect(
                    days
                        .where(
                          (row) =>
                              !oldest.contains(row.day) ||
                              !row.day.isBefore(made.week.first),
                        )
                        .length,
                    lessThan(RecapTimeline.keptInView),
                    reason: 'the oldest shown month is one too many',
                  );
                }
              }
            },
          );
        }
      }
    }
  });

  test('lays out 5,000 notes quickly', () {
    final notes = [
      for (var i = 0; i < 5000; i++)
        Note(
          id: 'n$i',
          body: 'Note $i',
          attachments: [if (i % 10 == 0) recapVoice(hash: 'v$i')],
          createdAt: DateTime.utc(
            2026,
            11,
            19,
          ).subtract(Duration(hours: 7 * i + 1)),
          updatedAt: DateTime.utc(
            2026,
            11,
            19,
          ).subtract(Duration(hours: 7 * i)),
        ),
    ];
    final watch = Stopwatch()..start();
    final made = RecapTimeline(
      notes: notes,
      tasks: TaskBoard.read(
        entries: const [],
        notes: notes,
        docOf: (_) => null,
      ),
      displayTime: displayTime,
      firstWeekday: DateTime.monday,
      now: DateTime.parse(now),
    );
    final folds = RecapFolds();
    final folded = made.rows(folds);
    openAll(made, folds);
    final rows = made.rows(folds);
    watch.stop();
    expect(folded.length, lessThan(40));
    expect(
      rows.whereType<RecapDayRow>().fold(
        0,
        (sum, row) => sum + row.notes.length,
      ),
      5000,
    );
    expect(watch.elapsedMilliseconds, lessThan(2000));
  });

  group("a desktop's layout, today apart (E3)", () {
    test('a week that starts in this month goes under its month\'s name, '
        'with the month\'s own days before the week', () {
      world
        ..note('dec6', '2026-12-06T05:00:00Z')
        ..note('dec5', '2026-12-05T06:00:00Z')
        ..note('dec3', '2026-12-03T06:00:00Z')
        ..note('dec1', '2026-12-01T06:00:00Z')
        ..note('nov20', '2026-11-20T06:00:00Z')
        ..note('jun1', '2025-06-01T06:00:00Z');
      final made = timeline(
        '2026-12-06T06:00:00Z',
        firstWeekday: DateTime.sunday,
      );
      expect(_lay(made.rows(RecapFolds(), todayApart: true)), [
        'day 2026-12-06 dec6',
        'earlier month 2026-12-01',
        'day 2026-12-05 dec5',
        'day 2026-12-03 dec3',
        'day 2026-12-01 dec1',
        'earlier year 2026-01-01',
        '+ month 2026-11-01',
        'earlier years',
        '+ year 2025-01-01',
      ]);
    });

    test('a week reaching into last month goes under Earlier this week, and '
        'last year rolls up whole under Earlier years', () {
      world
        ..note('jan2', '2027-01-02T05:00:00Z')
        ..note('jan1', '2027-01-01T06:00:00Z')
        ..note('dec31', '2026-12-31T06:00:00Z')
        ..note('dec28', '2026-12-28T06:00:00Z')
        ..note('dec20', '2026-12-20T06:00:00Z')
        ..note('jun1', '2025-06-01T06:00:00Z');
      final made = timeline('2027-01-02T06:00:00Z');
      final rows = made.rows(RecapFolds(), todayApart: true);
      expect(_lay(rows), [
        'day 2027-01-02 jan2',
        'earlier this week',
        'day 2027-01-01 jan1',
        'day 2026-12-31 dec31',
        'day 2026-12-28 dec28',
        'earlier years',
        '+ year 2026-01-01',
        '+ year 2025-01-01',
      ]);
      final week = rows.whereType<RecapSectionRow>().first;
      expect((week.period, week.counts, week.state), (null, null, null));
      final year = rows.whereType<RecapGroupRow>().first;
      expect(year.counts, const RecapCounts(notes: 3));
      expect(made.holding('dec31'), isEmpty);
      final y2026 = _of(2026, 1, 1, RecapKind.year);
      expect(made.folds(y2026, DateTime(2026, 12, 31)), isFalse);
      expect(made.folds(y2026, DateTime(2026, 12, 28)), isFalse);
      expect(made.folds(y2026, DateTime(2026, 12, 20)), isTrue);
      expect(
        made.folds(_of(2025, 1, 1, RecapKind.year), DateTime(2026, 12, 20)),
        isFalse,
      );
      expect(made.holding('dec20'), [
        _of(2026, 1, 1, RecapKind.year),
        _of(2026, 12, 1, RecapKind.month),
      ]);
    });

    test('no notes today leaves Today out, and the rest stays', () {
      world
        ..note('dec5', '2026-12-05T06:00:00Z')
        ..note('nov20', '2026-11-20T06:00:00Z');
      expect(
        _lay(
          timeline(
            '2026-12-06T06:00:00Z',
            firstWeekday: DateTime.sunday,
          ).rows(RecapFolds(), todayApart: true),
        ),
        [
          'earlier month 2026-12-01',
          'day 2026-12-05 dec5',
          'earlier year 2026-01-01',
          '+ month 2026-11-01',
        ],
      );
    });
  });
}
