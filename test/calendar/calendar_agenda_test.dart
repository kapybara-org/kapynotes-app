import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_agenda.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_times.dart';
import 'package:kapy_notes/calendar/meeting_notes.dart';
import 'package:kapy_notes/data/stamped.dart';
import 'package:kapy_notes/data/task_board.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_repeat.dart';

import 'agenda_fixtures.dart';
import 'calendar_fakes.dart';

void main() {
  final today = DateTime(2026, 12, 10);
  final yesterday = DateTime(2026, 12, 9);
  final standup = agendaNote(
    'standup',
    'Standup notes\n☐ Review KAP-598',
    DateTime(2026, 12, 10, 9, 46),
  );
  final call = agendaNote(
    'call',
    'Call with Arjun\n☐ Book the train',
    DateTime(2026, 12, 9, 15),
  );
  final review = agendaItem(standup, 'Review KAP-598');
  final deck = agendaItem(call, 'Send the deck');
  final train = agendaItem(call, 'Book the train');
  final ticked = agendaItem(
    call,
    'Move the notes',
    doneAt: DateTime(2026, 12, 10, 8),
  );
  final tickedYesterday = agendaItem(
    call,
    'Old one',
    doneAt: DateTime(2026, 12, 9, 8),
  );

  group("the day's tasks", () {
    test('a task with a time is on its day, wherever its note is', () {
      final agenda = agendaOf(
        open: [deck, train],
        notes: [standup, call],
        times: FakeCalendarTimes(
          tasks: {'Send the deck': (day: today, minute: 720, alert: false)},
        ),
      );
      expect(agenda.timedTasksOn(today).map((t) => t.words), ['Send the deck']);
      expect(agenda.timedTasksOn(today).single.time!.minute, 720);
      expect(agenda.anytimeOn(yesterday).map((t) => t.words), [
        'Book the train',
      ]);
    });

    test('Anytime is the open ones of the day\'s notes, then those ticked on '
        'it, struck through', () {
      final agenda = agendaOf(
        open: [review, train],
        done: [ticked, tickedYesterday],
        notes: [standup, call],
      );
      final anytime = agenda.anytimeOn(today);
      expect(anytime.map((t) => t.words), ['Review KAP-598', 'Move the notes']);
      expect(anytime.map((t) => t.done), [false, true]);
      expect(agenda.anytimeOn(yesterday).map((t) => t.words), [
        'Book the train',
        'Old one',
      ]);
    });

    test('tasksOn lists the timed ones first, by time, then the rest', () {
      final agenda = agendaOf(
        open: [review, deck, train],
        notes: [standup, call],
        times: FakeCalendarTimes(
          tasks: {
            'Send the deck': (day: today, minute: 720, alert: false),
            'Book the train': (day: today, minute: 600, alert: true),
          },
        ),
      );
      expect(agenda.tasksOn(today).map((t) => t.words), [
        'Book the train',
        'Send the deck',
        'Review KAP-598',
      ]);
    });

    test('To plan holds open tasks with no time from other days only', () {
      final agenda = agendaOf(
        open: [review, deck, train],
        done: [tickedYesterday],
        notes: [standup, call],
        times: FakeCalendarTimes(
          tasks: {'Send the deck': (day: today, minute: 720, alert: false)},
        ),
      );
      expect(agenda.toPlan(today).map((t) => t.words), ['Book the train']);
      expect(agenda.toPlan(yesterday).map((t) => t.words), ['Review KAP-598']);
    });

    test('with nothing at all, every list is empty', () {
      final agenda = agendaOf();
      expect(agenda.tasksOn(today), isEmpty);
      expect(agenda.notesOn(today), isEmpty);
      expect(agenda.toPlan(today), isEmpty);
      expect(agenda.task('nope'), isNull);
      expect(agenda.note('nope'), isNull);
    });
  });

  group("the day's notes", () {
    test('a note is on the day it sits on, or its time\'s day, the last '
        'edited first; hidden, archived and trashed notes are left out', () {
      final hidden = agendaNote(
        'hidden',
        'Secret',
        DateTime(2026, 12, 10, 7),
      ).copyWith(hiddenAt: DateTime(2026, 12, 10));
      final quote = agendaNote(
        'quote',
        'Quote for the deck',
        DateTime(2026, 12, 8, 9),
      );
      final agenda = agendaOf(
        notes: [standup, call, hidden, quote],
        times: FakeCalendarTimes(
          notes: {'quote': (day: today, minute: 960, alert: true)},
        ),
      );
      expect(agenda.notesOn(today).map((n) => n.note.id), ['standup', 'quote']);
      expect(agenda.timedNotesOn(today).single.reminds, isTrue);
      expect(agenda.notesOn(yesterday).map((n) => n.note.id), ['call']);
    });
  });

  test('a meeting that starts before an earlier one ends overlaps it', () {
    final work = calendar(googleAccount(), 'work', 'Work');
    final hiring = event(
      work,
      'hiring',
      DateTime.utc(2026, 12, 14, 10),
      length: const Duration(hours: 1),
    );
    final acme = event(work, 'acme', DateTime.utc(2026, 12, 14, 10, 30));
    final lunch = event(work, 'lunch', DateTime.utc(2026, 12, 14, 12));
    final trip = event(
      work,
      'trip',
      DateTime.utc(2026, 12, 14),
      allDay: true,
      length: const Duration(days: 1),
    );
    expect(overlappingEvents([hiring, acme, lunch, trip]), {acme.key});
    expect(overlappingEvents(const <CalendarEvent>[]), isEmpty);
  });

  test('calendarTimeStart is the minute on that local day', () {
    expect(
      calendarTimeStart((day: today, minute: 9 * 60 + 30, alert: false)),
      DateTime(2026, 12, 10, 9, 30),
    );
  });

  group('a task on a day with no hour (KAP-1031)', () {
    final friday = DateTime(2026, 12, 11);

    test('is in its day\'s All day wherever its note is, not To plan, and a '
        'time wins over it', () {
      final agenda = agendaOf(
        open: [review, deck, train],
        notes: [standup, call],
        times: FakeCalendarTimes(
          days: {'Book the train': friday, 'Send the deck': today},
          tasks: {'Send the deck': (day: yesterday, minute: 600, alert: false)},
        ),
      );
      final onFriday = agenda.allDayOn(friday).single;
      expect(onFriday.words, 'Book the train');
      expect(onFriday.time, isNull);
      expect(onFriday.day, friday);
      expect(onFriday.placedDay, friday);
      expect(agenda.anytimeOn(friday), isEmpty);
      expect(agenda.anytimeOn(yesterday), isEmpty, reason: 'not its note\'s');
      expect(agenda.allDayOn(yesterday), isEmpty);
      expect(agenda.toPlan(today), isEmpty);
      expect(agenda.timedTasksOn(yesterday).single.words, 'Send the deck');
      expect(agenda.anytimeOn(today).map((t) => t.words), [
        'Review KAP-598',
      ], reason: 'a time makes Send the deck timed, whatever its day says');
      expect(agenda.allDayOn(today), isEmpty);
    });

    test('a repeating one shows ahead on each later day it falls on, in All '
        'day, and struck on each day ticked', () {
      final item = agendaItem(standup, 'Water the plants');
      final daily = TaskItem(
        entry: item.entry.copyWith(
          day: Stamped(today, 1),
          repeat: Stamped(
            TaskRepeat(every: RepeatEvery.day, start: DateTime(2026, 12, 1)),
            1,
          ),
          ticks: {
            '2026-12-09': DateTime(2026, 12, 9, 9).millisecondsSinceEpoch,
          },
        ),
        note: item.note,
        words: item.words,
        line: item.line,
      );
      final agenda = agendaOf(
        open: [daily],
        notes: [standup],
        times: FakeCalendarTimes(days: {'Water the plants': today}),
      );
      final live = agenda.allDayOn(today).single;
      expect(live.kind, AgendaTaskKind.live);
      final ahead = agenda.allDayOn(friday).single;
      expect(ahead.ahead, isTrue);
      expect(ahead.day, friday);
      expect(agenda.task(ahead.id)!.id, live.id);
      final tick = agenda.allDayOn(yesterday).single;
      expect(tick.tick, isTrue);
      expect(tick.done, isTrue);
      expect(agenda.timedTasksOn(today), isEmpty);
      for (final day in [yesterday, today, friday]) {
        expect(agenda.anytimeOn(day), isEmpty, reason: '$day');
      }
    });
  });

  group('the grid shows a task only with a day or a time of its own', () {
    final old = agendaNote(
      'old',
      'Groceries\n☐ Buy oat milk\n☐ Return the library books',
      DateTime(2026, 11, 2, 18),
    );
    final milk = agendaItem(old, 'Buy oat milk');
    final books = agendaItem(old, 'Return the library books');

    test('undated tasks in old notes are in To plan, and on no day\'s grid '
        'or Anytime but their note\'s', () {
      final agenda = agendaOf(
        open: [milk, books, review],
        notes: [old, standup],
        times: FakeCalendarTimes(),
      );
      expect(agenda.toPlan(today).map((t) => t.words), [
        'Buy oat milk',
        'Return the library books',
      ]);
      for (
        var day = DateTime(2026, 10, 26);
        day.isBefore(DateTime(2027, 1, 4));
        day = DateTime(day.year, day.month, day.day + 1)
      ) {
        expect(agenda.allDayOn(day), isEmpty, reason: '$day');
        expect(agenda.timedTasksOn(day), isEmpty, reason: '$day');
      }
      expect(agenda.anytimeOn(DateTime(2026, 11, 2)).map((t) => t.words), [
        'Buy oat milk',
        'Return the library books',
      ], reason: 'the note\'s own day keeps them in its list');
      expect(agenda.anytimeOn(today).map((t) => t.words), ['Review KAP-598']);
      expect(
        agenda.toPlan(today).map((t) => t.words),
        isNot(contains('Review KAP-598')),
        reason: 'today\'s note keeps its own in today\'s Anytime',
      );
    });

    test('a timed task of today\'s note taken off the calendar is in To '
        'plan and nowhere else', () {
      final times = FakeCalendarTimes(
        tasks: {'Review KAP-598': (day: today, minute: 600, alert: false)},
      );
      CalendarAgenda build() =>
          agendaOf(open: [review], notes: [standup], times: times);
      expect(build().timedTasksOn(today).single.words, 'Review KAP-598');
      expect(build().toPlan(today), isEmpty);

      expect(times.setTaskDay(review, null), isTrue);
      final agenda = build();
      expect(agenda.toPlan(today).single.words, 'Review KAP-598');
      for (final day in [yesterday, today, DateTime(2026, 12, 11)]) {
        expect(agenda.tasksOn(day), isEmpty, reason: '$day');
      }
      expect(
        agenda.toPlan(DateTime(2026, 12, 11)).single.words,
        'Review KAP-598',
        reason: 'whatever day it is',
      );
    });
  });

  group('a repeating task', () {
    // Every day at 9:00, on 10 Dec, ticked on 8 and 9 Dec, the 8th undone.
    TaskItem daily({DateTime? endsOn}) {
      final item = agendaItem(standup, 'Water the plants');
      return TaskItem(
        entry: item.entry.copyWith(
          time: Stamped(TaskTime(today, 540, alert: true), 1),
          repeat: Stamped(
            TaskRepeat(
              every: RepeatEvery.day,
              start: DateTime(2026, 12, 1),
              endsOn: endsOn,
            ),
            1,
          ),
          ticks: {
            '2026-12-08': -DateTime(2026, 12, 8, 9).millisecondsSinceEpoch,
            '2026-12-09': DateTime(2026, 12, 9, 9).millisecondsSinceEpoch,
          },
        ),
        note: item.note,
        words: item.words,
        line: item.line,
      );
    }

    CalendarAgenda agenda(TaskItem item) => agendaOf(
      open: [item],
      notes: [standup],
      times: FakeCalendarTimes(
        tasks: {'Water the plants': (day: today, minute: 540, alert: true)},
      ),
    );

    test('is itself on its date, ahead on each later date with no box, and '
        'struck on each day ticked', () {
      final shown = agenda(daily());
      final live = shown.timedTasksOn(today).single;
      expect(live.kind, AgendaTaskKind.live);
      expect(live.done, isFalse);

      final ahead = shown.timedTasksOn(DateTime(2026, 12, 14)).single;
      expect(ahead.ahead, isTrue);
      expect(ahead.time!.minute, 540);
      expect(ahead.id, isNot(live.id));
      expect(shown.task(ahead.id)!.id, live.id);

      final tick = shown.timedTasksOn(yesterday).single;
      expect(tick.tick, isTrue);
      expect(tick.done, isTrue);
      expect(tick.undoable, isTrue);
      expect(shown.timedTasksOn(DateTime(2026, 12, 8)), isEmpty);
      expect(shown.timedTasksOn(DateTime(2026, 12, 7)), isEmpty);
    });

    test('shows no date past its end', () {
      final shown = agenda(daily(endsOn: DateTime(2026, 12, 12)));
      expect(shown.timedTasksOn(DateTime(2026, 12, 12)), hasLength(1));
      expect(shown.timedTasksOn(DateTime(2026, 12, 13)), isEmpty);
    });
  });

  test("a meeting's notes are those made from it or from its copy in "
      'another calendar, the last edited first', () {
    final google = CalendarEvent(
      kind: CalendarKind.google,
      accountId: 'g-1',
      calendarId: 'work',
      eventId: 'pricing',
      title: 'Pricing review',
      start: DateTime.utc(2026, 12, 10, 9),
      end: DateTime.utc(2026, 12, 10, 10),
    );
    final apple = CalendarEvent(
      kind: CalendarKind.apple,
      accountId: deviceAccountId,
      calendarId: 'home',
      eventId: 'A-pricing',
      title: 'Pricing review',
      start: google.start,
      end: google.end,
    );
    final fromApple = agendaNote('a', 'Pricing', DateTime(2026, 12, 10, 9));
    final fromGoogle = agendaNote('g', 'Pricing', DateTime(2026, 12, 10, 10));
    final links = {'a': meetingCopyOf(apple)!, 'g': meetingCopyOf(google)!};
    final agenda = CalendarAgenda(
      open: const [],
      done: const [],
      notes: [fromApple, fromGoogle],
      dayOf: (note) => DateTime(
        note.updatedAt.year,
        note.updatedAt.month,
        note.updatedAt.day,
      ),
      dayOfInstant: (at) => DateTime(at.year, at.month, at.day),
      times: FakeCalendarTimes(),
      meetingOf: (id) => links[id],
    );
    expect(
      agenda.notesOfMeeting(google.withCopies([apple])).map((n) => n.note.id),
      ['g', 'a'],
    );
    expect(agenda.notesOfMeeting(apple).map((n) => n.note.id), ['a']);
  });
}
