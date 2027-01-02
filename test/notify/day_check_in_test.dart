import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/check_in_prefs.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/notify/day_check_in.dart';
import 'package:kapy_notes/notify/reminder.dart';
import 'package:kapy_notes/notify/reminder_scheduler.dart';

import 'fakes.dart';

Reminder note(String id, DateTime day, int minute) => Reminder(
  kind: ReminderKind.note,
  recordId: id,
  noteId: id,
  day: day,
  minute: minute,
  title: 'Trip',
  body: 'Pack the charger',
);

void main() {
  // 1 December 2026, 09:00 in India: 03:30 UTC.
  final now = DateTime.utc(2026, 12, 1, 3, 30);
  final today = DateTime(2026, 12, 1);
  const nine = 21 * 60;
  const offset = Duration(hours: 5, minutes: 30);

  DateTime instantOf(DateTime day, int minute) => DateTime.utc(
    day.year,
    day.month,
    day.day,
    minute ~/ 60,
    minute % 60,
  ).subtract(offset);

  group('the questions', () {
    test('one a day for two weeks from today, at the time, with Write and '
        'nothing of a note', () {
      final asked = checkInReminders(
        today: today,
        minute: nine,
        answered: false,
      );
      expect(asked, hasLength(checkInWindow));
      expect(asked.first.day, today);
      expect(asked.last.day, DateTime(2026, 12, 14));
      for (final question in asked) {
        expect(question.kind, ReminderKind.checkIn);
        expect(question.minute, nine);
        expect(question.title, 'How was your day?');
        expect(question.body, isEmpty);
        expect(question.noteId, isEmpty);
        expect(question.actions, [ReminderAction.write]);
      }
      expect(asked.map((q) => q.id).toSet(), hasLength(checkInWindow));
      expect(asked.first.id, checkInId(today));
    });

    test('a day already answered starts from tomorrow', () {
      final asked = checkInReminders(
        today: today,
        minute: nine,
        answered: true,
      );
      expect(asked.first.day, DateTime(2026, 12, 2));
      expect(asked, hasLength(checkInWindow - 1));
      expect(asked.map((q) => q.id), isNot(contains(checkInId(today))));
    });

    test('a month and a summer-time change keep the day and the clock', () {
      final asked = checkInReminders(
        today: DateTime(2027, 3, 25),
        minute: nine,
        answered: false,
      );
      expect(asked.map((q) => q.day), contains(DateTime(2027, 3, 28)));
      expect(asked.map((q) => q.day), contains(DateTime(2027, 4, 7)));
      expect(asked.every((q) => q.minute == nine), isTrue);
    });

    test('the days gone by are stale, and today once answered', () {
      final open = staleCheckIns(today: today, answered: false);
      expect(open, hasLength(checkInWindow));
      expect(open, contains(checkInId(DateTime(2026, 11, 30))));
      expect(open, contains(checkInId(DateTime(2026, 11, 17))));
      expect(open, isNot(contains(checkInId(today))));
      expect(
        staleCheckIns(today: today, answered: true),
        contains(checkInId(today)),
      );
    });

    test('its buttons survive the saved plan, and one this build does not '
        'know is dropped', () {
      final question = checkInReminders(
        today: today,
        minute: nine,
        answered: false,
      ).first;
      expect(Reminder.fromJson(question.toJson()), question);
      final json = {
        ...question.toJson(),
        'actions': ['write', 'dance'],
      };
      expect(Reminder.fromJson(json)!.actions, [ReminderAction.write]);
      expect(
        Reminder.fromJson({...question.toJson(), 'actions': 'write'}),
        isNull,
      );
    });

    test('a pressed button comes back with the tap, from the action or, on '
        'Windows, from the payload', () {
      final question = checkInReminders(
        today: today,
        minute: nine,
        answered: false,
      ).first;
      final payload = question.tap.payload(
        at: now,
        exact: true,
        actions: question.actions,
      );
      expect(ReminderTap.parse(payload)!.action, isNull);
      expect(
        ReminderTap.parse(payload, action: 'write')!.action,
        ReminderAction.write,
      );
      expect(ReminderTap.parse(payload, action: 'nope')!.action, isNull);
      final taps = ReminderTaps()..offer(payload, 'write');
      expect(taps.take()!.action, ReminderAction.write);
      final pressed = payload.replaceFirst('{', '{"pressed":"write",');
      expect(ReminderTap.parse(pressed)!.action, ReminderAction.write);
    });
  });

  group('the entry', () {
    Note made(String body, {DateTime? at}) => Note(
      id: body.hashCode.toString(),
      body: body,
      createdAt: at ?? DateTime(2026, 12, 1, 21),
      updatedAt: at ?? DateTime(2026, 12, 1, 21),
    );

    test('is named My day, and its name alone answers nothing, though as a '
        'note it is no more empty than any other named one', () {
      final bare = made(Note.dayEntryBody);
      expect(isDayEntry(bare), isTrue);
      expect(hasDayWords(bare), isFalse);
      expect(bare.isEmpty, isFalse, reason: 'somebody may have typed it');
      expect(bare.isBlank, isFalse, reason: 'so it syncs like any note');
      expect(
        bare.isUntouchedDayEntry,
        isTrue,
        reason: 'as the question made it',
      );
      final typed = Note(
        id: 'typed',
        body: Note.dayEntryBody,
        createdAt: DateTime(2026, 12, 1, 21),
        updatedAt: DateTime(2026, 12, 1, 21, 0, 4),
      );
      expect(typed.isUntouchedDayEntry, isFalse, reason: 'somebody typed it');
      expect(hasDayWords(made('My day\n\n   \n')), isFalse);

      final written = made('My day\nLong walk after work.');
      expect(isDayEntry(written), isTrue);
      expect(written.isEmpty, isFalse);
      expect(written.isBlank, isFalse);
      expect(hasDayWords(written), isTrue);
      expect(isDayEntry(made('Groceries\nMy day')), isFalse);
    });

    test("today's is the latest live one on today, never hidden", () {
      DateTime dayOf(Note note) => DateTime(
        note.createdAt.year,
        note.createdAt.month,
        note.createdAt.day,
      );
      final early = made('My day\nMorning', at: DateTime(2026, 12, 1, 8));
      final late = made('My day\nEvening', at: DateTime(2026, 12, 1, 22));
      final yesterday = made('My day\nOld', at: DateTime(2026, 11, 30, 21));
      final hidden = Note(
        id: 'hidden',
        body: 'My day\nSecret',
        createdAt: DateTime(2026, 12, 1, 23),
        updatedAt: DateTime(2026, 12, 1, 23),
        hiddenAt: DateTime(2026, 12, 1, 23),
      );
      final gone = Note(
        id: 'gone',
        body: 'My day\nGone',
        createdAt: DateTime(2026, 12, 1, 23),
        updatedAt: DateTime(2026, 12, 1, 23),
        trashedAt: DateTime(2026, 12, 1, 23),
      );
      expect(
        dayEntryOf([early, late, yesterday, hidden, gone], today, dayOf),
        late,
      );
      expect(dayEntryOf([yesterday], today, dayOf), isNull);
    });
  });

  group('on this device', () {
    late MemoryStore store;
    late NotesStore notes;
    late NoteDayStore days;
    late CheckInPrefs prefs;
    late DayCheckIn checkIn;

    setUp(() {
      store = MemoryStore();
      notes = NotesStore(store, now: () => DateTime(2026, 12, 1, 9));
      days = NoteDayStore(store, now: () => DateTime(2026, 12, 1, 9));
      prefs = CheckInPrefs(store);
      checkIn = DayCheckIn(
        prefs: prefs,
        notes: notes,
        days: days,
        now: () => DateTime(2026, 12, 1, 9),
      );
    });

    test('off until the person says yes, at 9:00 PM to begin with', () {
      expect(prefs.isOn, isFalse);
      expect(prefs.minute, CheckInPrefs.defaultMinute);
      expect(checkIn.reminders, isEmpty);
      expect(checkIn.stale, isEmpty, reason: 'nothing to take back');
    });

    test('a setting from a newer copy is kept through every change here', () {
      store.data[CheckInPrefs.storeKey] = {'fromNewer': 'kept'};
      prefs.armOffer();
      prefs.markOffered();
      prefs.isOn = true;
      prefs.minute = 22 * 60;
      prefs.callOffered = true;
      prefs.markCallIntroShown();
      prefs.isOn = false;
      expect(store.data[CheckInPrefs.storeKey], {
        'fromNewer': 'kept',
        'offer': 'done',
        'on': false,
        'minute': 22 * 60,
        'call': true,
        'callIntro': true,
      });
    });

    test('on, it asks from today; written in, from tomorrow, and takes '
        "today's back", () {
      var told = 0;
      prefs.addListener(() => told++);
      prefs.isOn = true;
      prefs.minute = 22 * 60 + 30;
      expect(told, 2);
      expect(store.data[CheckInPrefs.storeKey], {
        'on': true,
        'offer': 'done',
        'minute': 1350,
      });
      expect(prefs.offered, isTrue, reason: 'on, it is never offered again');
      expect(checkIn.reminders.first.day, today);
      expect(checkIn.reminders.first.minute, 1350);

      final entry = notes.create(body: Note.dayEntryBody, authored: false);
      expect(checkIn.todaysEntry?.id, entry.id);
      expect(checkIn.answered, isFalse, reason: 'its name alone');
      expect(checkIn.reminders.first.day, today);

      notes.updateBody(entry.id, 'My day\nLong walk after work.');
      expect(checkIn.answered, isTrue);
      expect(checkIn.reminders.first.day, DateTime(2026, 12, 2));
      expect(checkIn.stale, contains(checkInId(today)));
    });

    test('an entry moved to another day answers that day, not today', () {
      prefs.isOn = true;
      final entry = notes.create(body: 'My day\nWritten ahead');
      days.setDay(entry.id, DateTime(2026, 12, 3));
      expect(checkIn.answered, isFalse);
    });

    test('a time off the list or the day is never kept', () {
      prefs.minute = 24 * 60;
      prefs.minute = -1;
      expect(prefs.minute, CheckInPrefs.defaultMinute);
      store.data[CheckInPrefs.storeKey] = {'on': 'yes', 'minute': 'nine'};
      expect(prefs.isOn, isFalse);
      expect(prefs.minute, CheckInPrefs.defaultMinute);
    });
  });

  group('with the scheduler', () {
    late FakeHost host;
    late List<Reminder> reminders;
    late List<int> stale;

    ReminderScheduler scheduler({DateTime Function()? at}) => ReminderScheduler(
      host: host,
      store: MemoryStore(),
      read: () => reminders,
      stale: () => stale,
      now: at ?? () => now,
      instantOf: instantOf,
      zone: () => 'India',
    );

    setUp(() {
      host = FakeHost();
      reminders = [];
      stale = [];
    });

    test(
      'two weeks of questions take their place, and reminders the rest',
      () async {
        final questions = checkInReminders(
          today: today,
          minute: nine,
          answered: false,
        );
        final many = [
          for (var i = 0; i < 70; i++) note('n$i', today, 10 * 60 + i),
        ];
        reminders = [...many, ...questions];
        final s = scheduler();
        await s.refresh();
        expect(host.pending, hasLength(reminderWindow));
        final held = host.pending.values;
        expect(
          held.where((r) => r.kind == ReminderKind.checkIn),
          hasLength(checkInWindow),
        );
        expect(
          held.where((r) => r.kind == ReminderKind.note),
          hasLength(reminderWindow - checkInWindow),
        );

        reminders = many;
        await s.refresh();
        expect(host.pending, hasLength(reminderWindow));
        expect(
          host.pending.values.every((r) => r.kind == ReminderKind.note),
          isTrue,
          reason: 'off, reminders keep all sixty',
        );
        s.dispose();
      },
    );

    test('each is handed over with Write, on its own channel, gone at '
        'midnight', () async {
      reminders = checkInReminders(today: today, minute: nine, answered: false);
      final s = scheduler();
      await s.refresh();
      s.dispose();
      final first = host.pending[checkInId(today)]!;
      expect(first.at, DateTime.utc(2026, 12, 1, 15, 30));
      expect(first.title, 'How was your day?');
      expect(first.body, isEmpty);
      expect(first.kind, ReminderKind.checkIn);
      expect(first.actions, [ReminderAction.write]);
      expect(first.expires, DateTime.utc(2026, 12, 1, 18, 30));
    });

    test('answered, today goes from what is to come and from the screen, '
        'once; emptied and answered again, it goes again', () async {
      reminders = checkInReminders(today: today, minute: nine, answered: false);
      final s = scheduler();
      await s.refresh();
      expect(host.pending, contains(checkInId(today)));

      reminders = checkInReminders(today: today, minute: nine, answered: true);
      stale = staleCheckIns(today: today, answered: true);
      await s.refresh();
      expect(host.pending, isNot(contains(checkInId(today))));
      final taken = host.cancelled.where((id) => id == checkInId(today));
      expect(taken, isNotEmpty);
      final yesterday = checkInId(DateTime(2026, 11, 30));
      expect(host.cancelled.where((id) => id == yesterday), hasLength(1));

      final count = host.cancelled.length;
      await s.refresh();
      expect(host.cancelled, hasLength(count), reason: 'taken back once');

      reminders = checkInReminders(today: today, minute: nine, answered: false);
      stale = staleCheckIns(today: today, answered: false);
      await s.refresh();
      expect(host.pending, contains(checkInId(today)));

      reminders = checkInReminders(today: today, minute: nine, answered: true);
      stale = staleCheckIns(today: today, answered: true);
      host.cancelled.clear();
      await s.refresh();
      expect(host.cancelled, contains(checkInId(today)));
      expect(host.cancelled, isNot(contains(yesterday)));
      s.dispose();
    });

    test('a press that started the app comes with its tap', () async {
      final question = checkInReminders(
        today: today,
        minute: nine,
        answered: false,
      ).first;
      host
        ..launch = question.tap.payload(
          at: now,
          exact: true,
          actions: question.actions,
        )
        ..launchedBy = 'write';
      final s = scheduler();
      await s.start();
      final tap = await s.readLaunch();
      expect(tap?.kind, ReminderKind.checkIn);
      expect(tap?.action, ReminderAction.write);
      s.dispose();
    });

    group('where the app keeps the schedule', () {
      setUp(() => host = FakeHost(holdsSchedule: false));

      test('one missed earlier today still asks that day, as it is', () async {
        reminders = checkInReminders(
          today: today,
          minute: 8 * 60,
          answered: false,
        );
        final s = scheduler();
        await s.refresh();
        s.dispose();
        expect(host.shown, hasLength(1));
        expect(host.shown.single.body, isEmpty, reason: 'no "Was due at"');
        expect(host.shown.single.actions, [ReminderAction.write]);
      });

      test('opened the next morning, yesterday is never asked about', () async {
        reminders = checkInReminders(
          today: DateTime(2026, 11, 30),
          minute: nine,
          answered: false,
        );
        final s = scheduler();
        await s.refresh();
        s.dispose();
        expect(host.shown, isEmpty);
      });
    });
  });
}
