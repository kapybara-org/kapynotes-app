import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_agenda.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_times.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/stamped.dart';
import 'package:kapy_notes/data/task_board.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/ui/calendar/calendar_page.dart';

import '../app_test.dart' show MemoryStore;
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

  group('the times this build keeps', () {
    TaskItem timed(TaskItem item, TaskTime? time) => TaskItem(
      entry: item.entry.copyWith(time: Stamped(time, 2)),
      note: item.note,
      words: item.words,
      line: item.line,
    );

    test("a task's time and alert are read from its record", () {
      final times = KeptCalendarTimes(null);
      addTearDown(times.dispose);
      expect(times.ofTask(deck.entry), isNull);
      expect(
        times.ofTask(timed(deck, TaskTime(today, 600, alert: true)).entry),
        (day: today, minute: 600, alert: true),
      );
    });

    test(
      "a task's time is written through Tasks, and taken away with null",
      () {
        final written = <(TaskItem, TaskTime?)>[];
        final times = KeptCalendarTimes(
          null,
          setTaskTime: (task, time) => written.add((task, time)),
        );
        addTearDown(times.dispose);
        expect(
          times.setTask(deck, (
            day: DateTime(2026, 12, 10, 15, 20),
            minute: 600,
            alert: true,
          )),
          isTrue,
        );
        expect(times.setTask(deck, null), isTrue);
        expect(written.map((w) => w.$1), [deck, deck]);
        expect(written.first.$2, TaskTime(today, 600, alert: true));
        expect(written.last.$2, isNull);
      },
    );

    test('without Tasks, a task keeps no time', () {
      final times = KeptCalendarTimes(null);
      addTearDown(times.dispose);
      expect(
        times.setTask(deck, (day: today, minute: 600, alert: false)),
        isFalse,
      );
    });

    test("a note's time sits on its day; a drop into All day clears the "
        'time and keeps the day; a drop on an hour keeps the alert', () {
      final days = NoteDayStore(MemoryStore(), now: () => today);
      final times = KeptCalendarTimes(days);
      addTearDown(times.dispose);
      var told = 0;
      times.addListener(() => told++);
      expect(times.ofNote('standup'), isNull);
      expect(
        times.setNote('standup', today, (day: today, minute: 60, alert: true)),
        isTrue,
      );
      expect(times.ofNote('standup'), (day: today, minute: 60, alert: true));
      expect(told, greaterThan(0));
      final drop = dropOnCalendar(
        times,
        NoteDrag(
          AgendaNote(
            standup,
            day: today,
            time: (day: today, minute: 60, alert: true),
          ),
        ),
        yesterday,
        minute: 14 * 60,
      );
      expect(drop, isTrue);
      expect(times.ofNote('standup'), (
        day: yesterday,
        minute: 14 * 60,
        alert: true,
      ));
      expect(times.setNote('standup', today, null), isTrue);
      expect(times.ofNote('standup'), isNull);
      expect(days.dayOf('standup'), today);
      expect(days.timeOf('standup'), isNull);
    });

    test('without the notes\' days, nothing is written', () {
      final times = KeptCalendarTimes(null);
      addTearDown(times.dispose);
      expect(times.setNote('standup', today, null), isFalse);
      expect(
        times.setNote('standup', today, (day: today, minute: 1, alert: false)),
        isFalse,
      );
    });
  });

  test('calendarTimeStart is the minute on that local day', () {
    expect(
      calendarTimeStart((day: today, minute: 9 * 60 + 30, alert: false)),
      DateTime(2026, 12, 10, 9, 30),
    );
  });
}
