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
    expect(prefs.meetingReminders, isFalse);
    var told = 0;
    prefs.addListener(() => told++);
    prefs.meetingReminders = true;
    expect(told, 1);
    expect(CalendarPrefs(store).meetingReminders, isTrue);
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

  group('how early', () {
    late ValueNotifier<Duration> lead;
    MeetingsRead? before;
    late List<MeetingsRead> marks;

    setUp(() {
      lead = ValueNotifier(const Duration(minutes: 10));
      before = null;
      marks = [];
    });

    MeetingReminders early() => MeetingReminders(
      source: calendars,
      isOn: () => on.value,
      lead: () => lead.value,
      switchChanges: Listenable.merge([on, lead]),
      lastRead: () => before,
      onRead: marks.add,
    );

    test('a meeting reminds the chosen time before it starts, saying how '
        'long is left', () {
      fakeAsync((async) {
        on.value = true;
        calendars.meetings = [
          meeting('m1', 'Pricing review', const Duration(hours: 1)),
          meeting('m2', 'Retro', const Duration(hours: 3)),
        ];
        final reminders = early()..start();
        async.flushMicrotasks();
        expect(
          [for (final r in reminders.reminders) r.wallClock],
          [
            start.add(const Duration(minutes: 50)),
            start.add(const Duration(hours: 2, minutes: 50)),
          ],
        );
        expect(reminders.reminders.first.body, 'Starts in 10 minutes');
        expect(reminders.reminders.first.immediate, isFalse);

        lead.value = const Duration(hours: 1);
        async.flushMicrotasks();
        expect(calendars.reads, hasLength(1), reason: 'no new read');
        expect(
          reminders.reminders.last.wallClock,
          start.add(const Duration(hours: 2)),
        );
        expect(reminders.reminders.last.body, 'Starts in 1 hour');
        expect(
          reminders.reminders.first.body,
          'Starts in 1 hour',
          reason: 'due now: it goes now',
        );
        reminders.dispose();
      }, initialTime: start);
    });

    test('a meeting read after its reminder was due reminds straight away, '
        'once, with the time really left', () {
      fakeAsync((async) {
        on.value = true;
        calendars.meetings = [
          meeting(
            'm1',
            'Pricing review',
            const Duration(minutes: 2, seconds: 30),
          ),
        ];
        final reminders = early()..start();
        async.flushMicrotasks();
        final found = reminders.reminders.single;
        expect(found.immediate, isTrue);
        expect(found.wallClock, start);
        expect(found.body, 'Starts in 3 minutes');

        async.elapse(const Duration(seconds: 50));
        reminders.refresh();
        async.flushMicrotasks();
        expect(reminders.reminders.single, found, reason: 'the same one');

        async.elapse(const Duration(seconds: 20));
        expect(reminders.reminders, isEmpty);
        lead.value = const Duration(minutes: 30);
        reminders.refresh();
        async.flushMicrotasks();
        expect(
          reminders.reminders,
          isEmpty,
          reason: 'it went off: a new lead brings no second one',
        );
        reminders.dispose();
      }, initialTime: start);
    });

    test('a meeting under way never reminds, but for a moment at the start '
        'with "At the start"', () {
      fakeAsync((async) {
        on.value = true;
        calendars.meetings = [
          meeting('m1', 'Standup', const Duration(seconds: -30)),
        ];
        final reminders = early()..start();
        async.flushMicrotasks();
        expect(reminders.reminders, isEmpty);
        lead.value = Duration.zero;
        async.flushMicrotasks();
        expect(reminders.reminders.single.body, 'Starting now');
        expect(reminders.reminders.single.immediate, isFalse);
        reminders.dispose();
      }, initialTime: start);
    });

    test('turning the switch on, or choosing earlier, while a reminder is '
        'already due reminds straight away', () {
      fakeAsync((async) {
        calendars.meetings = [
          meeting('m1', 'Pricing review', const Duration(minutes: 20)),
        ];
        final reminders = early()..start();
        async.flushMicrotasks();
        on.value = true;
        async.flushMicrotasks();
        expect(reminders.reminders.single.immediate, isFalse);
        lead.value = const Duration(minutes: 30);
        async.flushMicrotasks();
        expect(reminders.reminders.single.immediate, isTrue);
        expect(reminders.reminders.single.body, 'Starts in 20 minutes');
        reminders.dispose();
      }, initialTime: start);
    });

    test('each read keeps only its time and the lead, and what an earlier '
        'run handed the system over is not shown again', () {
      fakeAsync((async) {
        on.value = true;
        calendars.meetings = [
          meeting('m1', 'Pricing review', const Duration(minutes: 5)),
        ];
        final m1 = {reminderId(ReminderKind.meeting, 'm1')};
        before = (
          at: start.subtract(const Duration(minutes: 20)),
          lead: const Duration(minutes: 10),
          reminded: m1,
        );
        final reminders = early()..start();
        async.flushMicrotasks();
        expect(reminders.reminders, isEmpty);
        expect(marks.single.at, start);
        expect(marks.single.lead, const Duration(minutes: 10));
        expect(marks.single.reminded, m1);
        reminders.dispose();

        before = (
          at: start.subtract(const Duration(minutes: 20)),
          lead: const Duration(minutes: 5),
          reminded: m1,
        );
        final other = early()..start();
        async.flushMicrotasks();
        expect(
          other.reminders.single.immediate,
          isTrue,
          reason: 'that run reminded at another time',
        );
        other.dispose();

        before = (
          at: start.subtract(const Duration(days: 2)),
          lead: const Duration(minutes: 10),
          reminded: m1,
        );
        final stale = early()..start();
        async.flushMicrotasks();
        expect(stale.reminders, hasLength(1), reason: 'not in its window');
        stale.dispose();
      }, initialTime: start);
    });

    for (final added in [true, false]) {
      test(
        added
            ? 'a meeting added after an earlier run last read reminds when '
                  'found late'
            : 'a meeting an earlier run read and handed over is not shown '
                  'again',
        () {
          fakeAsync((async) {
            on.value = true;
            final meetings = [
              meeting('m1', 'Pricing review', const Duration(minutes: 5)),
            ];
            calendars.meetings = added ? [] : meetings;
            final earlier = early()..start();
            async.flushMicrotasks();
            earlier.dispose();
            async.elapse(const Duration(minutes: 20));

            calendars.meetings = meetings;
            before = marks.last;
            final reminders = early()..start();
            async.flushMicrotasks();
            expect([
              for (final r in reminders.reminders) r.immediate,
            ], added ? [true] : isEmpty);
            reminders.dispose();
          }, initialTime: start.subtract(const Duration(minutes: 20)));
        },
      );
    }

    test('where the app keeps the schedule, an earlier run reminded only if '
        'it was still reading when the reminder was due', () {
      fakeAsync((async) {
        on.value = true;
        calendars.meetings = [
          meeting('m1', 'Pricing review', const Duration(minutes: 5)),
        ];
        for (final (ago, reminds) in const [
          (Duration(minutes: 20), true),
          (Duration(minutes: 2), false),
        ]) {
          before = (
            at: start.subtract(ago),
            lead: const Duration(minutes: 10),
            reminded: {reminderId(ReminderKind.meeting, 'm1')},
          );
          final reminders = early();
          reminders.start(heldBySystem: false);
          async.flushMicrotasks();
          expect(reminders.reminders.isNotEmpty, reminds, reason: '$ago');
          reminders.dispose();
        }
      }, initialTime: start);
    });

    for (final holds in [true, false]) {
      test(
        'the scheduler shows a reminder found late once, as it was '
        'found (${holds ? 'the system keeps the schedule' : 'the app does'})',
        () {
          fakeAsync((async) {
            on.value = true;
            calendars.meetings = [
              meeting('m1', 'Pricing review', const Duration(minutes: 4)),
            ];
            final host = FakeHost(holdsSchedule: holds);
            final reminders = early();
            final scheduler = ReminderScheduler(
              host: host,
              store: MemoryStore(),
              ready: () => reminders.start(heldBySystem: holds),
              changes: reminders,
              read: () => reminders.reminders,
            );
            scheduler.start();
            async.elapse(const Duration(seconds: 3));
            expect(
              [for (final s in host.shown) (s.title, s.body)],
              [('Pricing review', 'Starts in 4 minutes')],
            );
            expect(host.pending, isEmpty);
            async.elapse(const Duration(minutes: 10));
            expect(host.shown, hasLength(1));
            scheduler.dispose();
            reminders.dispose();
          }, initialTime: start);
        },
      );
    }

    test('what it says, by how long is left', () {
      expect(meetingStartsIn(Duration.zero), 'Starting now');
      expect(meetingStartsIn(const Duration(seconds: -5)), 'Starting now');
      expect(
        meetingStartsIn(const Duration(seconds: 20)),
        'Starts in 1 minute',
      );
      expect(
        meetingStartsIn(const Duration(minutes: 5)),
        'Starts in 5 minutes',
      );
      expect(
        meetingStartsIn(const Duration(minutes: 2, seconds: 1)),
        'Starts in 3 minutes',
      );
      expect(meetingStartsIn(const Duration(hours: 1)), 'Starts in 1 hour');
    });

    test('the lead is kept on this device, at the start until chosen, and '
        'turning the switch off forgets the last read', () {
      final store = MemoryStore();
      final prefs = CalendarPrefs(store);
      expect(prefs.meetingLead, Duration.zero);
      prefs.meetingLead = const Duration(minutes: 15);
      expect(CalendarPrefs(store).meetingLead, const Duration(minutes: 15));
      prefs.meetingLead = const Duration(minutes: 7);
      expect(
        prefs.meetingLead,
        const Duration(minutes: 15),
        reason: 'not offered',
      );
      final read = (
        at: start,
        lead: const Duration(minutes: 15),
        reminded: {reminderId(ReminderKind.meeting, 'm1')},
      );
      prefs.markMeetingsRead(read);
      expect(prefs.meetingsRead, isNull, reason: 'only while on');
      prefs.meetingReminders = true;
      var told = 0;
      prefs.addListener(() => told++);
      prefs.markMeetingsRead(read);
      expect(told, 0, reason: 'nothing shown changes');
      final kept = CalendarPrefs(store).meetingsRead!;
      expect(kept.at, read.at);
      expect(kept.lead, read.lead);
      expect(kept.reminded, read.reminded);
      expect(
        jsonEncode(store.data[CalendarPrefs.storeKey]),
        isNot(contains('Pricing')),
      );
      prefs.meetingReminders = false;
      expect(prefs.meetingsRead, isNull);
    });
  });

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
