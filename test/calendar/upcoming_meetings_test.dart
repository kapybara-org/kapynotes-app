import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_http.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_source.dart';
import 'package:kapy_notes/calendar/meeting_notes.dart';
import 'package:kapy_notes/calendar/upcoming_meetings.dart';
import 'package:kapy_notes/core/permissions.dart';
import 'package:kapy_notes/notify/meeting_reminders.dart';
import 'package:kapy_notes/notify/reminder.dart';

import 'calendar_fakes.dart';

/// The meeting reminder's reads: the next day's timed meetings on the
/// calendars the person shows, only while the switch is on, and nothing of
/// them kept.
void main() {
  final now = DateTime(2026, 12, 10, 9);
  final today = DateTime(2026, 12, 10);
  final workCal = calendar(googleAccount(), 'sam@rivera.studio', 'Work');
  final holidays = calendar(
    googleAccount(),
    'holidays',
    'Holidays',
    shownByDefault: false,
  );
  final teamCal = calendar(outlookAccount, 'team', 'Team');
  final homeCal = CalendarInfo(
    kind: CalendarKind.apple,
    accountId: deviceAccountId,
    id: 'home',
    name: 'Home',
  );

  late MemorySecureStore keychain;
  late FakeReader google;
  late FakeReader outlook;
  late FakeDeviceCalendar apple;

  setUp(() async {
    keychain = MemorySecureStore();
    await connectAccounts(keychain, [googleAccount(), outlookAccount]);
    keychain.reads = 0;
    google = FakeReader(
      [workCal, holidays],
      {
        'sam@rivera.studio': [
          event(workCal, 'standup', today.add(const Duration(hours: 10))),
          event(
            workCal,
            'declined',
            today.add(const Duration(hours: 11)),
            response: CalendarResponse.declined,
          ),
          event(
            workCal,
            'off',
            DateTime.utc(2026, 12, 10),
            length: const Duration(days: 1),
            allDay: true,
          ),
          event(
            workCal,
            'cancelled',
            today.add(const Duration(hours: 12)),
            cancelled: true,
          ),
          event(workCal, 'earlier', today.add(const Duration(hours: 8))),
          event(workCal, 'next-week', today.add(const Duration(days: 7))),
        ],
        'holidays': [
          event(holidays, 'h', today.add(const Duration(hours: 13))),
        ],
      },
    );
    outlook = FakeReader(
      [teamCal],
      {
        'team': [event(teamCal, 'review', today.add(const Duration(hours: 9)))],
      },
    );
    apple = FakeDeviceCalendar(access: PermissionState.allowed)
      ..list = [homeCal]
      ..all = [event(homeCal, 'dentist', today.add(const Duration(hours: 15)))];
  });

  CalendarSource make() => fakeSource(
    keychain: keychain,
    device: apple,
    readers: {googleAccount().key: google, outlookAccount.key: outlook},
    now: () => now,
  );

  int reads() => google.eventReads + outlook.eventReads + apple.eventReads;

  group('readMeetings', () {
    test('the timed meetings starting in the span on shown calendars, none '
        'cancelled or declined, soonest first', () async {
      final source = make()..prefs.deviceCalendarsOn = true;
      final meetings = await source.readMeetings(
        now,
        now.add(const Duration(hours: 24)),
      );
      expect(meetings.map((e) => e.eventId), ['review', 'standup', 'dentist']);
      expect(
        google.windows.single,
        CalendarWindow(now, now.add(const Duration(hours: 24))),
      );
      source.dispose();
    });

    test('for the menu bar: one on since before the span still counts, one '
        'that has ended does not, and only the calendars it accepts are '
        'read', () async {
      google.byCalendar['sam@rivera.studio']!.add(
        event(
          workCal,
          'workshop',
          today.add(const Duration(hours: 6)),
          length: const Duration(hours: 6),
        ),
      );
      final source = make()..prefs.deviceCalendarsOn = true;
      final starting = await source.readMeetings(
        now,
        now.add(const Duration(hours: 24)),
      );
      expect(starting.map((e) => e.eventId), isNot(contains('workshop')));
      expect(apple.eventReads, 1);
      final menuBar = await source.readMeetings(
        now,
        now.add(const Duration(hours: 24)),
        running: true,
        only: (calendar) => calendar.id != homeCal.id,
      );
      expect(menuBar.map((e) => e.eventId), ['workshop', 'review', 'standup']);
      expect(
        apple.eventReads,
        1,
        reason: 'a calendar left out is never read, not read and dropped',
      );
      expect(
        google.windows.last,
        CalendarWindow(now, now.add(const Duration(hours: 24))),
        reason: 'the span read is the same',
      );
      source.dispose();
    });

    test(
      'keeps nothing: the views still hold nothing until they read',
      () async {
        final source = make();
        await source.readMeetings(now, now.add(const Duration(hours: 24)));
        expect(
          source.eventsBetween(today, today.add(const Duration(days: 2))),
          isEmpty,
        );
        source.dispose();
      },
    );

    test("the phone's or computer's own calendars only while they're on and "
        'allowed, and asking nothing', () async {
      final source = make();
      await source.readMeetings(now, now.add(const Duration(hours: 24)));
      expect(apple.eventReads, 0);
      source.prefs.deviceCalendarsOn = true;
      apple.access = PermissionState.denied;
      await source.readMeetings(now, now.add(const Duration(hours: 24)));
      expect(apple.eventReads, 0);
      expect(apple.requests, 0);
      source.dispose();
    });

    test('an account that cannot be read is left out, the rest still read, '
        'and one needing reconnecting is not tried', () async {
      google.fail = const CalendarReadException(CalendarReadProblem.offline);
      final source = make();
      final meetings = await source.readMeetings(
        now,
        now.add(const Duration(hours: 24)),
      );
      expect(meetings.map((e) => e.eventId), ['review']);
      source.dispose();

      keychain = MemorySecureStore();
      await connectAccounts(keychain, [googleAccount(needsReconnecting: true)]);
      google.fail = null;
      final again = make();
      expect(
        await again.readMeetings(now, now.add(const Duration(hours: 24))),
        isEmpty,
      );
      expect(google.eventReads, 0);
      again.dispose();
    });
  });

  test('a calendar that shows all-day events and declined meetings still '
      'reminds of neither, nor of one already under way', () async {
    keychain = MemorySecureStore();
    await connectAccounts(keychain, [googleAccount()]);
    final reader = FakeReader(
      [workCal],
      {
        'sam@rivera.studio': [
          event(workCal, 'standup', DateTime(2026, 12, 10, 10)),
          event(
            workCal,
            'declined',
            DateTime(2026, 12, 10, 11),
            response: CalendarResponse.declined,
          ),
          event(
            workCal,
            'off',
            DateTime(2026, 12, 11),
            length: const Duration(days: 1),
            allDay: true,
          ),
          event(
            workCal,
            'running',
            DateTime(2026, 12, 10, 8, 30),
            length: const Duration(hours: 2),
          ),
        ],
      },
    );
    final source = fakeSource(
      keychain: keychain,
      readers: {googleAccount().key: reader},
      now: () => now,
    );
    addTearDown(source.dispose);
    source.prefs
      ..allDayEvents = true
      ..declinedMeetings = true;
    final meetings = await CalendarMeetings(
      source,
    ).between(now, now.add(const Duration(hours: 24)));
    expect([for (final m in meetings) m.title], ['Event standup']);
  });

  group('reminder ids', () {
    test('name the meeting and its start, an @ in its ids or not', () {
      final standup = event(
        workCal,
        'standup',
        today.add(const Duration(hours: 10)),
      );
      final id = meetingReminderId(standup)!;
      final back = meetingOfReminder(id)!;
      expect(back.key, eventMeetingKey(standup));
      expect(back.start.isAtSameMomentAs(standup.start), isTrue);
      expect(back.start.isUtc, isTrue);
    });

    test('one this build did not write names nothing', () {
      expect(meetingOfReminder(''), isNull);
      expect(meetingOfReminder('standup'), isNull);
      expect(meetingOfReminder('@12'), isNull);
      expect(meetingOfReminder('a@soon'), isNull);
    });
  });

  group('the meeting-start reminder', () {
    MeetingReminders remindersOf(CalendarSource source) => MeetingReminders(
      source: CalendarMeetings(source),
      isOn: () => source.prefs.meetingReminders,
      switchChanges: source.prefs,
      now: () => now,
    );

    test('with the switch off nothing is read: not at launch, not while it '
        'runs, not on a background refresh', () {
      fakeAsync((async) {
        final source = make()..prefs.deviceCalendarsOn = true;
        final reminders = remindersOf(source);
        reminders.start();
        async.elapse(const Duration(hours: 3));
        reminders.refresh();
        async.flushMicrotasks();
        expect(reads(), 0);
        expect(google.calendarReads, 0);
        expect(keychain.reads, 0);
        expect(reminders.reminders, isEmpty);
        reminders.dispose();
        source.dispose();
      });
    });

    test('turned on, it reads the next 24 hours every 5 minutes, and turned '
        'off, it stops and forgets them', () {
      fakeAsync((async) {
        final source = make();
        final reminders = remindersOf(source);
        reminders.start();
        async.flushMicrotasks();
        source.prefs.meetingReminders = true;
        async.flushMicrotasks();
        expect(google.eventReads, 1);
        expect(
          google.windows.single.end,
          now.add(const Duration(hours: 24)).toUtc(),
        );
        expect(
          [for (final r in reminders.reminders) r.title],
          ['Event review', 'Event standup'],
        );
        expect(reminders.reminders.first.kind, ReminderKind.meeting);
        expect(
          meetingOfReminder(reminders.reminders.first.recordId),
          isNotNull,
        );

        async.elapse(const Duration(minutes: 5));
        expect(google.eventReads, 2);

        source.prefs.meetingReminders = false;
        async.flushMicrotasks();
        expect(reminders.reminders, isEmpty);
        final before = reads();
        async.elapse(const Duration(hours: 1));
        expect(reads(), before);
        reminders.dispose();
        source.dispose();
      });
    });

    test(
      'a meeting moved earlier after the last read is a new one, and '
      'reminds when found late; one left where it was is not shown again',
      () {
        fakeAsync((async) {
          var clock = today.add(const Duration(hours: 8, minutes: 40));
          final source = make()
            ..prefs.meetingReminders = true
            ..prefs.meetingLead = const Duration(minutes: 10);
          MeetingReminders run() => MeetingReminders(
            source: CalendarMeetings(source),
            isOn: () => source.prefs.meetingReminders,
            lead: () => source.prefs.meetingLead,
            switchChanges: source.prefs,
            lastRead: () => source.prefs.meetingsRead,
            onRead: source.prefs.markMeetingsRead,
            now: () => clock,
          );
          final work = google.byCalendar['sam@rivera.studio']!;
          google.byCalendar['sam@rivera.studio'] = [
            event(workCal, 'moved', today.add(const Duration(hours: 15))),
            event(
              workCal,
              'stays',
              today.add(const Duration(hours: 10, minutes: 30)),
            ),
          ];
          final earlier = run()..start();
          async.flushMicrotasks();
          expect(source.prefs.meetingsRead?.reminded, hasLength(3));
          earlier.dispose();

          google.byCalendar['sam@rivera.studio'] = [
            event(
              workCal,
              'moved',
              today.add(const Duration(hours: 10, minutes: 30)),
            ),
            event(
              workCal,
              'stays',
              today.add(const Duration(hours: 10, minutes: 30)),
            ),
          ];
          clock = today.add(const Duration(hours: 10, minutes: 25));
          final later = run()..start();
          async.flushMicrotasks();
          expect(
            [for (final r in later.reminders) (r.title, r.body, r.immediate)],
            [('Event moved', 'Starts in 5 minutes', true)],
          );
          later.dispose();
          google.byCalendar['sam@rivera.studio'] = work;
          source.dispose();
        });
      },
    );
  });
}
