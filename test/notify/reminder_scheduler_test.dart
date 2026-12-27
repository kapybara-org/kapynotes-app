import 'dart:async';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/system_questions.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/notify/reminder.dart';
import 'package:kapy_notes/notify/reminder_scheduler.dart';

import 'fakes.dart';

Reminder note(String id, DateTime day, int minute, {String title = 'Trip'}) =>
    Reminder(
      kind: ReminderKind.note,
      recordId: id,
      noteId: id,
      day: day,
      minute: minute,
      title: title,
      body: 'Pack the charger',
    );

void main() {
  // 1 December 2026, 09:00 in India: 03:30 UTC.
  final now = DateTime.utc(2026, 12, 1, 3, 30);
  final today = DateTime(2026, 12, 1);
  late FakeHost host;
  late MemoryStore store;
  late List<Reminder> reminders;
  late Duration offset;

  DateTime instantOf(DateTime day, int minute) => DateTime.utc(
    day.year,
    day.month,
    day.day,
    minute ~/ 60,
    minute % 60,
  ).subtract(offset);

  ReminderScheduler scheduler({DateTime Function()? at}) => ReminderScheduler(
    host: host,
    store: store,
    read: () => reminders,
    now: at ?? () => now,
    instantOf: instantOf,
    zone: () => 'UTC$offset',
  );

  setUp(() {
    host = FakeHost();
    store = MemoryStore();
    reminders = [];
    offset = const Duration(hours: 5, minutes: 30);
  });

  group('where the system keeps the schedule', () {
    test('hands over only the next 60 still ahead, soonest first', () async {
      reminders = [
        note('past', today, 8 * 60),
        for (var i = 0; i < 70; i++) note('n$i', today, 10 * 60 + i),
      ];
      final s = scheduler();
      await s.refresh();
      s.dispose();

      expect(host.pending, hasLength(reminderWindow));
      final ids = {
        for (var i = 0; i < 60; i++) reminderId(ReminderKind.note, 'n$i'),
      };
      expect(host.pending.keys.toSet(), ids);
      expect(
        host.pending.containsKey(reminderId(ReminderKind.note, 'past')),
        isFalse,
      );
      expect(
        host.pending[reminderId(ReminderKind.note, 'n0')]!.at,
        DateTime.utc(2026, 12, 1, 4, 30),
      );
    });

    test('a tick cancels exactly its date, and daily tasks share the '
        'window', () async {
      Reminder date(String id, int day) => Reminder(
        kind: ReminderKind.task,
        recordId: id,
        noteId: 'n',
        day: DateTime(2026, 12, day),
        minute: 600,
        title: 'Water the plants',
        body: 'Home',
        repeats: true,
      );
      reminders = [
        for (var t = 0; t < 9; t++)
          for (var d = 1; d <= repeatReminders; d++) date('t$t', d),
      ];
      final s = scheduler();
      await s.refresh();
      expect(host.pending, hasLength(reminderWindow));
      expect(
        host.pending.containsKey(
          reminderId(ReminderKind.task, 't8:2026-12-01'),
        ),
        isTrue,
      );

      reminders = [
        for (var d = 2; d <= repeatReminders + 1; d++) date('t0', d),
        for (var t = 1; t < 9; t++)
          for (var d = 1; d <= repeatReminders; d++) date('t$t', d),
      ];
      host.scheduled.clear();
      host.cancelled.clear();
      await s.refresh();
      s.dispose();
      expect(
        host.cancelled,
        contains(reminderId(ReminderKind.task, 't0:2026-12-01')),
      );
      expect(
        host.scheduled,
        isNot(contains(reminderId(ReminderKind.task, 't0:2026-12-02'))),
      );
    });

    test('one further out is handed over once it enters the window', () async {
      reminders = [
        for (var i = 0; i < 61; i++) note('n$i', today, 10 * 60 + i),
      ];
      final s = scheduler();
      await s.refresh();
      final last = reminderId(ReminderKind.note, 'n60');
      expect(host.pending.containsKey(last), isFalse);

      reminders = reminders.sublist(1);
      await s.refresh();
      s.dispose();
      expect(host.pending.containsKey(last), isTrue);
      expect(host.cancelled, [reminderId(ReminderKind.note, 'n0')]);
    });

    test(
      'cancels what is gone, keeps what is unchanged, replaces what moved',
      () async {
        reminders = [note('a', today, 600), note('b', today, 660)];
        final s = scheduler();
        await s.refresh();
        expect(host.scheduled, hasLength(2));

        host.scheduled.clear();
        reminders = [note('b', today, 690)];
        await s.refresh();
        s.dispose();

        expect(host.cancelled, [reminderId(ReminderKind.note, 'a')]);
        expect(host.scheduled, [reminderId(ReminderKind.note, 'b')]);
        expect(host.pending.values.single.at, DateTime.utc(2026, 12, 1, 6));
      },
    );

    test('a pass with nothing changed hands nothing over', () async {
      reminders = [note('a', today, 600)];
      final s = scheduler();
      await s.refresh();
      host.scheduled.clear();
      await s.refresh();
      s.dispose();
      expect(host.scheduled, isEmpty);
      expect(host.cancelled, isEmpty);
    });

    test('new words go to the system under the same id', () async {
      reminders = [note('a', today, 600)];
      final s = scheduler();
      await s.refresh();
      reminders = [note('a', today, 600, title: 'Trip to Goa')];
      await s.refresh();
      s.dispose();
      expect(host.pending.values.single.title, 'Trip to Goa');
      expect(host.cancelled, isEmpty);
    });

    test(
      'a time-zone change keeps the wall clock and moves the instant',
      () async {
        reminders = [note('a', today, 600)];
        final s = scheduler();
        await s.refresh();
        expect(host.pending.values.single.at, DateTime.utc(2026, 12, 1, 4, 30));

        offset = Duration.zero;
        await s.refresh();
        s.dispose();
        expect(host.pending.values.single.at, DateTime.utc(2026, 12, 1, 10));
      },
    );

    test('the system telling of a clock change makes a pass', () async {
      reminders = [note('a', today, 600)];
      final s = scheduler();
      await s.start();
      offset = Duration.zero;
      host.onClockChanged!();
      await s.refresh();
      s.dispose();
      expect(host.pending.values.single.at, DateTime.utc(2026, 12, 1, 10));
    });

    test('without alarm access reminders go inexact and may come late, '
        'and go exact again once it is given', () async {
      reminders = [note('a', today, 600)];
      host.onTime = false;
      final s = scheduler();
      await s.refresh();
      expect(s.mayComeLate.value, isTrue);
      expect(host.pending.values.single.exact, isFalse);

      host.onTime = true;
      await s.refresh();
      expect(s.mayComeLate.value, isFalse);
      expect(host.pending.values.single.exact, isTrue);
      s.dispose();
    });

    test('one reminder the system refuses does not stop the rest', () async {
      reminders = [note('a', today, 600), note('b', today, 660)];
      host.refuse = {reminderId(ReminderKind.note, 'a')};
      final s = scheduler();
      await s.refresh();
      s.dispose();
      expect(host.pending.keys, [reminderId(ReminderKind.note, 'b')]);
    });

    test('never asks for permission at start or for a reminder that '
        'arrives by sync', () async {
      reminders = [note('a', today, 600)];
      final s = scheduler();
      await s.start();
      expect(host.asked, 0);

      // Set on another device and pulled in: the passes see a new reminder.
      reminders = [...reminders, note('b', today, 660)];
      await s.refresh();
      reminders = [...reminders, note('c', today, 720)];
      await s.refresh();
      s.dispose();
      expect(host.asked, 0);
      expect(s.hasAsked, isFalse);
      expect(host.pending, hasLength(3), reason: 'still kept and handed over');
    });

    test(
      'asks when the person sets a reminder here, once per install',
      () async {
        final s = scheduler();
        await s.start();
        await s.askPermission();
        await s.askPermission();
        expect(host.asked, 1);
        expect(s.hasAsked, isTrue);
        s.dispose();

        final again = scheduler();
        await again.start();
        await again.askPermission();
        again.dispose();
        expect(host.asked, 1);
      },
    );

    test("asking for permission quiets the app's own notices, and once it "
        'has asked there is nothing more to quiet', () async {
      SystemQuestions.debugReset();
      addTearDown(SystemQuestions.debugReset);
      final s = scheduler();
      await s.start();
      expect(SystemQuestions.recent, isFalse);
      await s.askPermission();
      expect(host.asked, 1);
      expect(SystemQuestions.recent, isTrue);

      SystemQuestions.debugReset();
      await s.askPermission();
      expect(SystemQuestions.recent, isFalse);
      s.dispose();
    });

    test('the saved plan is handed over again in a new zone with the app '
        'closed', () async {
      reminders = [note('a', today, 600)];
      final s = scheduler();
      await s.refresh();
      s.dispose();

      offset = Duration.zero;
      final plan = ReminderScheduler.savedPlan(store);
      expect(plan, reminders);
      final closed = ReminderScheduler(
        host: host,
        store: store,
        read: () => plan,
        now: () => now,
        instantOf: instantOf,
      );
      await closed.refresh();
      closed.dispose();
      expect(host.pending.values.single.at, DateTime.utc(2026, 12, 1, 10));
    });

    test('a tap that started the app is answered as soon as the system '
        'says, before its side is ready, and the first pass waits for '
        'it', () async {
      final tap = note('a', today, 600).tap;
      host
        ..launch = tap.payload(at: now, exact: true)
        ..initializeHeld = Completer();
      var readied = false;
      final s = ReminderScheduler(
        host: host,
        store: store,
        read: () => reminders,
        ready: () async => readied = true,
      );
      final started = s.start();
      expect(await s.readLaunch(), tap);
      expect(readied, isFalse, reason: 'the system is not ready yet');
      host.initializeHeld!.complete();
      await started;
      expect(readied, isTrue);
      s.dispose();
    });

    test('a tap that comes as the system readies, as an Android activity '
        'brought back from the background gets it, is the one that started '
        'the app', () async {
      final tap = note('a', today, 600).tap;
      host.initializeHeld = Completer();
      final s = scheduler();
      final launched = s.readLaunch();
      await pumpEventQueue();
      host.onTap!(tap.payload(at: now, exact: true), null);
      host.initializeHeld!.complete();
      expect(await launched, tap);
      s.dispose();
    });

    test('a tap the system records as the app\'s launch while its side '
        'readies, after it was first asked, still opens the app on it, as '
        'an iPhone or a Mac answers a tap that comes before initialize '
        'ends', () async {
      final tap = note('a', today, 600).tap;
      host.initializeHeld = Completer();
      final s = scheduler();
      final launched = s.readLaunch();
      await pumpEventQueue();
      // The plugin keeps a tap that comes before initialize ends as what
      // launched the app, and never sends it through onTap.
      host.launch = tap.payload(at: now, exact: true);
      host.initializeHeld!.complete();
      expect(await launched, tap);
      s.dispose();
    });

    test('a tap that started the app is offered once, and an older '
        'notification is not', () async {
      final tap = note('a', today, 600).tap;
      host.launch = tap.payload(at: now, exact: true);
      final s = scheduler();
      await s.start();
      expect(await s.readLaunch(), tap);
      expect(s.taps.take(), tap);
      expect(s.taps.take(), isNull);

      s.taps.offer('note-42');
      s.taps.offer(null);
      expect(s.taps.pending, isNull);
      host.onTap!(tap.payload(at: now, exact: false), null);
      expect(s.taps.take(), tap);
      s.dispose();
    });
  });

  group('where the app keeps the schedule', () {
    setUp(() => host = FakeHost(holdsSchedule: false));

    test(
      'shows a reminder at its time, once, and hands the system nothing',
      () {
        fakeAsync((async) {
          final start = clock.now();
          reminders = [
            Reminder(
              kind: ReminderKind.note,
              recordId: 'a',
              noteId: 'a',
              day: DateTime(start.year, start.month, start.day),
              minute: start.hour * 60 + start.minute + 5,
              title: 'Trip',
              body: 'Pack the charger',
            ),
          ];
          offset = Duration.zero;
          final s = ReminderScheduler(
            host: host,
            store: store,
            read: () => reminders,
            instantOf: (day, minute) => DateTime(
              day.year,
              day.month,
              day.day,
              minute ~/ 60,
              minute % 60,
            ),
            zone: () => 'here',
          );
          s.refresh();
          async.flushMicrotasks();
          expect(host.shown, isEmpty);

          async.elapse(const Duration(minutes: 4));
          expect(host.shown, isEmpty);
          async.elapse(const Duration(minutes: 1, seconds: 1));
          expect(host.shown.single.title, 'Trip');
          expect(host.shown.single.body, 'Pack the charger');

          async.elapse(const Duration(hours: 1));
          expect(host.shown, hasLength(1));
          expect(host.pending, isEmpty);
          s.dispose();
        });
      },
    );

    test('at start, one due in the last 12 hours shows once, saying when it '
        'was due, and never again after a restart', () async {
      RegionTime.current.value = const RegionTime(use24Hour: true);
      reminders = [
        note('missed', today, 7 * 60),
        note('too old', DateTime(2026, 11, 30), 20 * 60),
      ];
      final s = scheduler();
      await s.refresh();
      s.dispose();
      expect(host.shown.single.title, 'Trip');
      expect(host.shown.single.body, 'Was due at 7:00 · Pack the charger');
      expect(ReminderTap.parse(host.shown.single.payload)!.recordId, 'missed');

      final restarted = scheduler();
      await restarted.refresh();
      restarted.dispose();
      expect(host.shown, hasLength(1));
    });

    test('the late line follows a 12-hour clock', () async {
      RegionTime.current.value = const RegionTime(use24Hour: false);
      addTearDown(() => RegionTime.current.value = const RegionTime());
      reminders = [note('missed', today, 7 * 60)];
      final s = scheduler();
      await s.refresh();
      s.dispose();
      expect(host.shown.single.body, 'Was due at 7:00 AM · Pack the charger');
    });

    test('a reminder the desktop could not show is tried again', () async {
      reminders = [note('missed', today, 7 * 60)];
      host.refuse = {reminderId(ReminderKind.note, 'missed')};
      final s = scheduler();
      await s.refresh();
      expect(host.shown, isEmpty);
      host.refuse = {};
      await s.refresh();
      s.dispose();
      expect(host.shown, hasLength(1));
    });

    test('a wake from sleep shows what came due while asleep', () {
      fakeAsync((async) {
        var slept = Duration.zero;
        final start = clock.now();
        reminders = [
          Reminder(
            kind: ReminderKind.task,
            recordId: 't',
            noteId: 'a',
            day: DateTime(start.year, start.month, start.day),
            minute: start.hour * 60 + start.minute + 30,
            title: 'Call the bank',
            body: 'Errands',
          ),
        ];
        final s = ReminderScheduler(
          host: host,
          store: store,
          read: () => reminders,
          now: () => clock.now().add(slept),
          instantOf: (day, minute) =>
              DateTime(day.year, day.month, day.day, minute ~/ 60, minute % 60),
          zone: () => 'here',
        );
        s.refresh();
        async.flushMicrotasks();
        // The machine sleeps for two hours: the wall clock moves on while
        // timers stand still.
        slept = const Duration(hours: 2);
        async.elapse(const Duration(minutes: 1));
        async.flushMicrotasks();
        expect(host.shown.single.title, 'Call the bank');
        expect(host.shown.single.body, startsWith('Was due at '));
        expect(host.shown.single.body, endsWith(' · Errands'));
        s.dispose();
      });
    });
  });

  test('a time a clock change skips rings an hour later, and one it repeats '
      'rings once, in whatever zone the device is in', () {
    // In zones without clock changes every slot is its own wall time; run
    // with TZ=America/New_York or TZ=Europe/London to cross both changes.
    for (
      var day = DateTime(2027, 1, 1);
      day.year == 2027;
      day = DateTime(day.year, day.month, day.day + 1)
    ) {
      for (var minute = 0; minute < minutesInDay; minute += 30) {
        final at = localInstant(day, minute);
        final wall = at.hour * 60 + at.minute;
        expect([at.year, at.month, at.day], [day.year, day.month, day.day]);
        // Exactly the time, or an hour on when the clock skipped it.
        expect(
          wall == minute || wall == minute + 60,
          isTrue,
          reason: '$day $minute -> $at',
        );
        if (wall != minute) {
          expect(
            localInstant(day, minute + 60).isAtSameMomentAs(at),
            isTrue,
            reason: 'a skipped $minute rings with the hour after it',
          );
        }
      }
    }
  });

  test('a repeating task\'s dates are reminders of their own, and the plan '
      'keeps them so', () {
    Reminder date(int day) => Reminder(
      kind: ReminderKind.task,
      recordId: 't',
      noteId: 'n',
      day: DateTime(2026, 12, day),
      minute: 540,
      title: 'Water the plants',
      body: 'Home',
      repeats: true,
    );
    expect(date(1).id, isNot(date(2).id));
    expect(date(1).id, reminderId(ReminderKind.task, 't:2026-12-01'));
    expect(Reminder.fromJson(date(1).toJson()), date(1));
    expect(Reminder.fromJson({...date(1).toJson(), 'repeats': 'yes'}), isNull);
  });

  test('ids are stable, positive and differ between a note and a task', () {
    expect(
      reminderId(ReminderKind.note, 'x'),
      reminderId(ReminderKind.note, 'x'),
    );
    expect(
      reminderId(ReminderKind.note, 'x'),
      isNot(reminderId(ReminderKind.task, 'x')),
    );
    for (var i = 0; i < 1000; i++) {
      final id = reminderId(ReminderKind.task, 'task-$i');
      expect(id, inInclusiveRange(0, 0x7fffffff));
    }
  });

  test('a saved plan this build cannot read is left out', () {
    store.data['plan'] = [
      {'kind': 'alarm', 'id': 'x'},
      note('a', today, 600).toJson()..['minute'] = 1440,
      note('b', today, 600).toJson(),
      'junk',
    ];
    expect(ReminderScheduler.savedPlan(store).single.recordId, 'b');
  });

  test('taps tell their listeners', () {
    final taps = ReminderTaps();
    var told = 0;
    taps.addListener(() => told++);
    taps.offer(note('a', today, 600).tap.payload(at: now, exact: true));
    expect(told, 1);
    expect(taps.pending?.kind, ReminderKind.note);
    taps.dispose();
  });
}
