import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_prefs.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/notify/app_reminders.dart';
import 'package:kapy_notes/notify/meeting_reminders.dart';
import 'package:kapy_notes/notify/reminder.dart';
import 'package:kapy_notes/notify/reminder_scheduler.dart';

import 'fakes.dart';

/// The calendars, as the meeting reminder reads them: what [meetings] holds,
/// with every read noted.
class _Calendars implements UpcomingMeetings {
  List<UpcomingMeeting> meetings = [];
  final List<(DateTime, DateTime)> reads = [];
  bool fails = false;

  @override
  Future<List<UpcomingMeeting>> between(DateTime from, DateTime to) async {
    reads.add((from, to));
    if (fails) throw StateError('no calendar');
    return [
      for (final meeting in meetings)
        if (!meeting.start.isBefore(from) && meeting.start.isBefore(to))
          meeting,
    ];
  }
}

/// Calendars whose reads land only when a test says, in any order.
class _HeldCalendars implements UpcomingMeetings {
  final List<Completer<List<UpcomingMeeting>>> reads = [];

  @override
  Future<List<UpcomingMeeting>> between(DateTime from, DateTime to) {
    final read = Completer<List<UpcomingMeeting>>();
    reads.add(read);
    return read.future;
  }
}

/// Settings that tell of the meeting-start switch turning and of every other
/// setting kept with it.
class _Settings extends ChangeNotifier {
  bool _meetingStart = false;

  bool get meetingStart => _meetingStart;

  set meetingStart(bool value) {
    _meetingStart = value;
    notifyListeners();
  }

  void otherChanged() => notifyListeners();
}

void main() {
  late _Calendars calendars;
  late ValueNotifier<bool> on;
  final start = DateTime(2026, 12, 10, 9);

  setUp(() {
    calendars = _Calendars();
    on = ValueNotifier(false);
  });

  MeetingReminders meetingReminders() => MeetingReminders(
    source: calendars,
    isOn: () => on.value,
    switchChanges: on,
  );

  UpcomingMeeting meeting(String id, String title, Duration from) =>
      (id: id, title: title, start: start.add(from));

  test('the switch is off until turned on, and stays as it was left', () {
    final store = MemoryStore();
    final prefs = CalendarPrefs(store);
    expect(prefs.meetingStartReminders, isFalse);
    var told = 0;
    prefs.addListener(() => told++);
    prefs.meetingStartReminders = true;
    expect(told, 1);
    expect(CalendarPrefs(store).meetingStartReminders, isTrue);
  });

  test('only the switch turning reads again, not every other setting the '
      'same settings tell of', () {
    fakeAsync((async) {
      final settings = _Settings();
      final reminders = MeetingReminders(
        source: calendars,
        isOn: () => settings.meetingStart,
        switchChanges: settings,
      );
      reminders.start();
      async.flushMicrotasks();
      expect(calendars.reads, isEmpty);
      settings.meetingStart = true;
      async.flushMicrotasks();
      expect(calendars.reads, hasLength(1));
      settings.otherChanged();
      settings.otherChanged();
      async.flushMicrotasks();
      expect(calendars.reads, hasLength(1));
      settings.meetingStart = false;
      settings.meetingStart = true;
      async.flushMicrotasks();
      expect(calendars.reads, hasLength(2));
      reminders.dispose();
    }, initialTime: start);
  });

  test('a slow read that lands after a newer one is dropped', () {
    fakeAsync((async) {
      final held = _HeldCalendars();
      on.value = true;
      final reminders = MeetingReminders(
        source: held,
        isOn: () => on.value,
        switchChanges: on,
      );
      reminders.start();
      reminders.refresh();
      async.flushMicrotasks();
      expect(held.reads, hasLength(2));
      held.reads[1].complete([
        meeting('new', 'Pricing review', const Duration(hours: 1)),
      ]);
      async.flushMicrotasks();
      held.reads[0].complete([
        meeting('old', 'Cancelled sync', const Duration(hours: 2)),
      ]);
      async.flushMicrotasks();
      expect([for (final r in reminders.reminders) r.recordId], ['new']);
      reminders.dispose();
    }, initialTime: start);
  });

  test('a title is cut at 80 characters, emoji whole, and a meeting with no '
      'id is left out', () {
    fakeAsync((async) {
      on.value = true;
      final long = '🗓️ Quarterly ${'planning ' * 12}';
      calendars.meetings = [
        meeting('', 'No id', const Duration(hours: 1)),
        meeting('m1', long, const Duration(hours: 2)),
      ];
      final reminders = meetingReminders()..start();
      async.flushMicrotasks();
      final title = reminders.reminders.single.title;
      expect(reminders.reminders.single.recordId, 'm1');
      expect(title.runes, hasLength(80));
      expect(long.trim(), startsWith(title));
      expect(title, startsWith('🗓️'));
      reminders.dispose();
    }, initialTime: start);
  });

  test("launch doesn't wait for the calendars: the notes' reminders are "
      'handed over while the first meeting read is still out', () {
    fakeAsync((async) {
      final store = MemoryStore();
      final notes = NotesStore(store, now: () => start);
      final days = NoteDayStore(store, now: () => start);
      final host = FakeHost();
      final reads = _HeldCalendars();
      on.value = true;
      final meetings = MeetingReminders(
        source: reads,
        isOn: () => on.value,
        switchChanges: on,
      );
      final scheduler = appReminders(
        notes: notes,
        days: days,
        meetings: meetings,
        host: host,
        store: MemoryStore(),
      );
      var started = false;
      scheduler.start().then((_) => started = true);
      async.flushMicrotasks();
      final note = notes.create(body: 'Quote for the deck');
      days.setTime(note.id, DateTime(2026, 12, 10), 10 * 60, alert: true);
      async.elapse(const Duration(seconds: 3));
      expect(reads.reads, hasLength(1));
      expect(reads.reads.single.isCompleted, isFalse);
      expect(
        started,
        isTrue,
        reason: 'the read never lands, and launch goes on',
      );
      expect(
        [for (final s in host.pending.values) s.title],
        ['Quote for the deck'],
      );
      scheduler.dispose();
      meetings.dispose();
    }, initialTime: start);
  });

  test('with the switch off the calendars are never read', () {
    fakeAsync((async) {
      final reminders = meetingReminders();
      calendars.meetings = [
        meeting('m1', 'Pricing review', const Duration(hours: 1)),
      ];
      reminders.start();
      async.elapse(const Duration(hours: 2));
      expect(calendars.reads, isEmpty);
      expect(reminders.reminders, isEmpty);
      reminders.refresh();
      async.flushMicrotasks();
      expect(calendars.reads, isEmpty, reason: 'nor by a background refresh');
      reminders.dispose();
    }, initialTime: start);
  });

  test('one reminder per meeting starting in the next 24 hours, read at '
      'start, every few minutes and as the switch turns on', () {
    fakeAsync((async) {
      final reminders = meetingReminders();
      calendars.meetings = [
        meeting('m1@1', 'Pricing review', const Duration(hours: 1)),
        meeting('m2@1', 'Standup\nnotes', const Duration(hours: 23)),
        meeting('m3@1', 'Next week', const Duration(hours: 25)),
      ];
      reminders.start();
      async.flushMicrotasks();
      expect(calendars.reads, isEmpty);

      on.value = true;
      async.flushMicrotasks();
      expect(calendars.reads, hasLength(1));
      final (from, to) = calendars.reads.single;
      expect(to.difference(from), const Duration(hours: 24, minutes: 1));
      final read = reminders.reminders;
      expect([for (final r in read) r.recordId], ['m1@1', 'm2@1']);
      final first = read.first;
      expect(first.kind, ReminderKind.meeting);
      expect(first.noteId, isEmpty);
      expect(first.title, 'Pricing review');
      expect(first.body, 'Starting now');
      expect(first.wallClock, start.add(const Duration(hours: 1)));
      expect(read[1].title, 'Standup notes', reason: 'one line');

      async.elapse(const Duration(minutes: 5));
      expect(calendars.reads, hasLength(2));
      async.elapse(const Duration(minutes: 10));
      expect(calendars.reads, hasLength(4));
      reminders.dispose();
    }, initialTime: start);
  });

  test('a read replaces the one before it, and switching off drops it', () {
    fakeAsync((async) {
      on.value = true;
      final reminders = meetingReminders();
      var told = 0;
      reminders.addListener(() => told++);
      calendars.meetings = [
        meeting('m1', 'Pricing review', const Duration(hours: 1)),
        meeting('m2', 'Retro', const Duration(hours: 2)),
      ];
      reminders.start();
      async.flushMicrotasks();
      expect([for (final r in reminders.reminders) r.recordId], ['m1', 'm2']);

      calendars.meetings = [
        meeting('m2', 'Retro, moved', const Duration(hours: 3)),
      ];
      async.elapse(const Duration(minutes: 5));
      final now = reminders.reminders;
      expect([for (final r in now) r.recordId], ['m2']);
      expect(now.single.title, 'Retro, moved');
      expect(now.single.wallClock, start.add(const Duration(hours: 3)));

      calendars.fails = true;
      async.elapse(const Duration(minutes: 5));
      expect(
        reminders.reminders.single.recordId,
        'm2',
        reason: 'a failed read keeps the last',
      );

      calendars.fails = false;
      on.value = false;
      async.flushMicrotasks();
      expect(reminders.reminders, isEmpty);
      final reads = calendars.reads.length;
      async.elapse(const Duration(hours: 1));
      expect(calendars.reads, hasLength(reads), reason: 'no more reads');
      expect(told, 3);
      reminders.dispose();
    }, initialTime: start);
  });

  test('a meeting long started no longer reminds', () {
    fakeAsync((async) {
      on.value = true;
      final reminders = meetingReminders();
      calendars.meetings = [
        meeting('m1', 'Pricing review', const Duration(minutes: 30)),
      ];
      reminders.start();
      async.flushMicrotasks();
      expect(reminders.reminders, hasLength(1));
      calendars.fails = true;
      async.elapse(const Duration(minutes: 32));
      expect(reminders.reminders, isEmpty);
      reminders.dispose();
    }, initialTime: start);
  });

  for (final holds in [true, false]) {
    test('the scheduler hands meetings over with the rest, writes none of '
        'them down and asks for nothing at launch '
        '(${holds ? 'the system keeps the schedule' : 'the app does'})', () {
      fakeAsync((async) {
        on.value = true;
        final host = FakeHost(holdsSchedule: holds);
        final store = MemoryStore();
        final reminders = meetingReminders();
        final note = Reminder(
          kind: ReminderKind.note,
          recordId: 'note-1',
          noteId: 'note-1',
          day: DateTime(2026, 12, 10),
          minute: 9 * 60 + 30,
          title: 'Quote for the deck',
          body: '',
        );
        calendars.meetings = [
          meeting('m1@1', 'Secret pricing review', const Duration(minutes: 20)),
        ];
        final scheduler = ReminderScheduler(
          host: host,
          store: store,
          ready: reminders.start,
          changes: reminders,
          read: () => [note, ...reminders.reminders],
        );
        scheduler.start();
        async.flushMicrotasks();
        expect(host.asked, 0);
        expect(scheduler.hasAsked, isFalse);

        if (holds) {
          final titles = [for (final s in host.pending.values) s.title];
          expect(
            titles,
            containsAll(['Quote for the deck', 'Secret pricing review']),
          );
          final meetingTap = ReminderTap.parse(
            host.pending.values
                .firstWhere((s) => s.title == 'Secret pricing review')
                .payload,
          )!;
          expect(meetingTap.kind, ReminderKind.meeting);
          expect(meetingTap.recordId, 'm1@1');
          final plan = ReminderScheduler.savedPlan(store);
          expect([for (final r in plan) r.recordId], ['note-1']);
        } else {
          async.elapse(const Duration(minutes: 21));
          expect(
            [for (final s in host.shown) s.title],
            ['Secret pricing review'],
          );
          async.elapse(const Duration(minutes: 10));
          expect(
            [for (final s in host.shown) s.title],
            ['Secret pricing review', 'Quote for the deck'],
            reason: 'each shows once',
          );
        }
        final written = jsonEncode(store.data);
        expect(written, isNot(contains('Secret pricing review')));
        expect(written, isNot(contains('m1@1')));

        on.value = false;
        async.elapse(const Duration(seconds: 3));
        if (holds) {
          expect(
            [for (final s in host.pending.values) s.title],
            ['Quote for the deck'],
            reason: 'turning it off takes the meetings back',
          );
        }
        scheduler.dispose();
        reminders.dispose();
      }, initialTime: start);
    });
  }

  test("Android's backups leave out the system's copy of a scheduled "
      "reminder, which holds a meeting's title", () {
    const rule =
        '<exclude domain="sharedpref" path="scheduled_notifications.xml"/>';
    final legacy = File(
      'android/app/src/main/res/xml/backup_rules.xml',
    ).readAsStringSync();
    final modern = File(
      'android/app/src/main/res/xml/data_extraction_rules.xml',
    ).readAsStringSync();
    expect(legacy, contains(rule));
    expect(RegExp(RegExp.escape(rule)).allMatches(modern), hasLength(2));
  });
}
