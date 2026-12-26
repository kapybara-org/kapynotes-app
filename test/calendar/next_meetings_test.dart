import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_prefs.dart';
import 'package:kapy_notes/calendar/calendar_region.dart';
import 'package:kapy_notes/calendar/next_meetings.dart';

import '../notify/fakes.dart';

const _clock24 = CalendarRegion(firstWeekday: 1, use24Hour: true);
const _clock12 = CalendarRegion(firstWeekday: 1, use24Hour: false);

CalendarEvent _meeting(
  String title,
  DateTime start, {
  Duration length = const Duration(minutes: 30),
  bool allDay = false,
  Uri? link,
  String? place,
  String id = '',
}) => CalendarEvent(
  kind: CalendarKind.google,
  accountId: 'a',
  calendarId: 'c',
  eventId: id.isEmpty ? title : id,
  title: title,
  start: start.toUtc(),
  end: start.add(length).toUtc(),
  allDay: allDay,
  videoLink: link,
  location: place,
);

/// The calendars, as the menu bar reads them: what [meetings] holds, with
/// every read noted.
class _Calendars {
  List<CalendarEvent> meetings = [];
  final List<(DateTime, DateTime)> reads = [];
  bool fails = false;

  Future<List<CalendarEvent>> read(DateTime from, DateTime to) async {
    reads.add((from, to));
    if (fails) throw StateError('no calendar');
    return [
      for (final meeting in meetings)
        if (!meeting.start.isBefore(from) && meeting.start.isBefore(to))
          meeting,
    ];
  }
}

void main() {
  // Fri 8 Jan 2027, 10:18 on this computer's clock.
  final morning = DateTime(2027, 1, 8, 10, 18);

  group('what stands beside the icon', () {
    MeetingCountdown? at(
      DateTime now,
      List<CalendarEvent> meetings, {
      CalendarRegion region = _clock24,
    }) => meetingCountdown(meetings, now, region);

    test('more than three hours away: whole hours to the nearest, with the '
        'exact time where there is room for it', () {
      final standup = _meeting('Standup', DateTime(2027, 1, 8, 9, 30));
      final evening = DateTime(2027, 1, 7, 14, 30);
      expect(at(evening, [standup]), (
        name: 'Standup',
        count: 1,
        when: 'in 19h',
        at: 'tomorrow 9:30',
        now: false,
      ));
      expect(
        at(evening.add(const Duration(minutes: 29)), [standup])?.when,
        'in 19h',
      );
      expect(
        at(evening.add(const Duration(minutes: 31)), [standup])?.when,
        'in 18h',
      );
      expect(
        at(evening.add(const Duration(hours: 5)), [standup])?.when,
        'in 14h',
      );
      expect(at(evening, [standup], region: _clock12)?.at, 'tomorrow 9:30 AM');
      expect(
        at(DateTime(2027, 1, 8, 5, 30), [standup])?.at,
        '9:30',
        reason: 'the same day says only the time',
      );
    });

    test('one to three hours away: hours and minutes', () {
      final review = _meeting('Design review', DateTime(2027, 1, 8, 12, 30));
      expect(at(DateTime(2027, 1, 8, 10, 20), [review]), (
        name: 'Design review',
        count: 1,
        when: 'in 2h 10m',
        at: '12:30',
        now: false,
      ));
      expect(at(DateTime(2027, 1, 8, 9, 30), [review])?.when, 'in 3h');
      expect(at(DateTime(2027, 1, 8, 9, 31), [review])?.when, 'in 2h 59m');
      expect(at(DateTime(2027, 1, 8, 10, 30), [review])?.when, 'in 2h');
    });

    test('the last hour counts down a minute at a time, part of a minute '
        'counting as a minute', () {
      final standup = _meeting('Standup', DateTime(2027, 1, 8, 10, 30));
      expect(at(DateTime(2027, 1, 8, 9, 30), [standup])?.when, 'in 1h');
      expect(at(DateTime(2027, 1, 8, 9, 30), [standup])?.at, '10:30');
      expect(at(DateTime(2027, 1, 8, 9, 31), [standup])?.when, 'in 59m');
      expect(at(DateTime(2027, 1, 8, 9, 31), [standup])?.at, 'in 59 min');
      expect(at(morning, [standup])?.when, 'in 12m');
      expect(at(DateTime(2027, 1, 8, 10, 29), [standup])?.when, 'in 1m');
      expect(at(DateTime(2027, 1, 8, 10, 29, 30), [standup])?.when, 'in 1m');
      final lastSecond = DateTime(2027, 1, 8, 10, 29, 59, 500);
      expect(
        at(lastSecond, [standup])?.when,
        'in 1m',
        reason: 'part of a second is part of a minute too, never "in 0m"',
      );
      expect(at(lastSecond, [standup])?.at, 'in 1 min');
    });

    test('now for its first ten minutes, then the next meeting or nothing', () {
      final standup = _meeting('Standup', DateTime(2027, 1, 8, 10, 30));
      final review = _meeting('Design review', DateTime(2027, 1, 8, 14));
      expect(at(DateTime(2027, 1, 8, 10, 30), [standup]), (
        name: 'Standup',
        count: 1,
        when: 'now',
        at: 'now',
        now: true,
      ));
      expect(at(DateTime(2027, 1, 8, 10, 39, 59), [standup])?.when, 'now');
      expect(at(DateTime(2027, 1, 8, 10, 40), [standup]), isNull);
      expect(at(DateTime(2027, 1, 8, 10, 40), [standup, review]), (
        name: 'Design review',
        count: 1,
        when: 'in 3h',
        at: '14:00',
        now: false,
      ));
    });

    test('a meeting shorter than ten minutes is on now only until it ends', () {
      final quick = _meeting(
        'Quick check',
        DateTime(2027, 1, 8, 10, 30),
        length: const Duration(minutes: 5),
      );
      expect(at(DateTime(2027, 1, 8, 10, 34), [quick])?.when, 'now');
      expect(at(DateTime(2027, 1, 8, 10, 35), [quick]), isNull);
    });

    test('two starting in the same minute stand together, unnamed', () {
      final countdown = at(morning, [
        _meeting('Standup', DateTime(2027, 1, 8, 10, 30)),
        _meeting('Hiring sync', DateTime(2027, 1, 8, 10, 30)),
        _meeting('Design review', DateTime(2027, 1, 8, 14)),
      ]);
      expect(countdown, (
        name: null,
        count: 2,
        when: 'in 12m',
        at: 'in 12 min',
        now: false,
      ));
      expect(meetingCountdownSentence(countdown!), '2 meetings in 12 min');
      expect(meetingCountdownSpoken(countdown), '2 meetings, in 12 minutes');
    });

    test('all-day events and meetings that have ended never stand there', () {
      expect(
        at(morning, [
          _meeting('Holiday', DateTime(2027, 1, 8), allDay: true),
          _meeting('Breakfast', DateTime(2027, 1, 8, 8)),
        ]),
        isNull,
      );
    });

    test(
      'a title with line breaks is one line, and an empty one a Meeting',
      () {
        expect(
          at(morning, [
            _meeting('Plan\nthe week', DateTime(2027, 1, 8, 11)),
          ])?.name,
          'Plan the week',
        );
        expect(
          at(morning, [_meeting('  ', DateTime(2027, 1, 8, 11))])?.name,
          'Meeting',
        );
      },
    );

    test('the sentence for a tooltip or a label, and what VoiceOver reads', () {
      const soon = (
        name: 'Standup',
        count: 1,
        when: 'in 1m',
        at: 'in 1 min',
        now: false,
      );
      const later = (
        name: 'Standup',
        count: 1,
        when: '9:30',
        at: '9:30',
        now: false,
      );
      const tomorrow = (
        name: 'Standup',
        count: 1,
        when: 'tomorrow 9:30',
        at: 'tomorrow 9:30',
        now: false,
      );
      const started = (
        name: 'Standup',
        count: 1,
        when: 'now',
        at: 'now',
        now: true,
      );
      const unnamed = (
        name: null,
        count: 1,
        when: 'in 12m',
        at: 'in 12 min',
        now: false,
      );
      expect(meetingCountdownSentence(soon), 'Standup in 1 min');
      expect(meetingCountdownSentence(later), 'Standup at 9:30');
      expect(meetingCountdownSentence(started), 'Standup now');
      expect(meetingCountdownSentence(tomorrow), 'Standup tomorrow at 9:30');
      expect(meetingCountdownSpoken(tomorrow), 'Standup, tomorrow at 9:30');
      expect(meetingCountdownSentence(unnamed), 'Meeting in 12 min');
      expect(meetingCountdownSpoken(soon), 'Standup, in 1 minute');
      expect(meetingCountdownSpoken(later), 'Standup, at 9:30');
      expect(meetingCountdownSpoken(started), 'Standup, now');
      expect(meetingCountdownSpoken(unnamed), 'Next meeting, in 12 minutes');
    });

    test('a long name is cut with an ellipsis, a short one left whole', () {
      expect(cutName('Standup', 24), 'Standup');
      expect(
        cutName('Quarterly planning with the whole design team', 24),
        'Quarterly planning with…',
      );
    });
  });

  group('reading', () {
    late _Calendars calendars;
    late ValueNotifier<bool> on;

    setUp(() {
      calendars = _Calendars();
      on = ValueNotifier(false);
    });

    NextMeetings next({Listenable? readAgain}) => NextMeetings(
      read: calendars.read,
      isOn: () => on.value,
      switchChanges: on,
      readAgain: readAgain,
    );

    test('off, nothing is read and nothing shows', () {
      fakeAsync((async) {
        calendars.meetings = [
          _meeting('Standup', DateTime(2027, 1, 8, 10, 30)),
        ];
        final meetings = next()..start();
        async.elapse(const Duration(hours: 1));
        expect(calendars.reads, isEmpty);
        expect(meetings.meetings, isEmpty);
        expect(meetings.countdown, isNull);
        meetings.dispose();
      }, initialTime: morning);
    });

    test('on, it reads what is on now and the next 24 hours, every five '
        'minutes, and drops it all when turned off', () {
      fakeAsync((async) {
        calendars.meetings = [
          _meeting('Standup', DateTime(2027, 1, 8, 10, 30)),
          _meeting('Planning', DateTime(2027, 1, 9, 11)),
        ];
        on.value = true;
        final meetings = next()..start();
        async.flushMicrotasks();
        expect(calendars.reads, [
          (
            morning.subtract(const Duration(hours: 1)),
            morning.add(const Duration(hours: 24)),
          ),
        ]);
        expect(meetings.meetings.map((m) => m.title), ['Standup']);
        expect(meetings.countdown?.when, 'in 12m');
        async.elapse(const Duration(minutes: 5));
        expect(calendars.reads, hasLength(2));
        on.value = false;
        async.flushMicrotasks();
        expect(meetings.meetings, isEmpty);
        expect(meetings.countdown, isNull);
        async.elapse(const Duration(minutes: 30));
        expect(calendars.reads, hasLength(2));
        meetings.dispose();
      }, initialTime: morning);
    });

    test(
      'it tells its listeners at most once a minute while counting down',
      () {
        fakeAsync((async) {
          calendars.meetings = [
            _meeting('Standup', DateTime(2027, 1, 8, 10, 30)),
          ];
          on.value = true;
          final meetings = next()..start();
          async.flushMicrotasks();
          var told = 0;
          meetings.addListener(() => told++);
          async.elapse(const Duration(minutes: 3));
          expect(told, 3);
          expect(meetings.countdown?.when, 'in 9m');
          meetings.dispose();
        }, initialTime: morning);
      },
    );

    test('two reads that overlap: the later one stands, whichever answers '
        'last', () {
      fakeAsync((async) {
        final answers = <Completer<List<CalendarEvent>>>[];
        on.value = true;
        final meetings = NextMeetings(
          read: (from, to) {
            final answer = Completer<List<CalendarEvent>>();
            answers.add(answer);
            return answer.future;
          },
          isOn: () => on.value,
          switchChanges: on,
        )..start();
        async.flushMicrotasks();
        unawaited(meetings.refresh());
        async.flushMicrotasks();
        expect(answers, hasLength(2));
        answers[1].complete([_meeting('Planning', DateTime(2027, 1, 8, 11))]);
        async.flushMicrotasks();
        answers[0].complete([
          _meeting('Standup', DateTime(2027, 1, 8, 10, 30)),
        ]);
        async.flushMicrotasks();
        expect(meetings.meetings.map((m) => m.title), ['Planning']);
        meetings.dispose();
      }, initialTime: morning);
    });

    test('a clock set back reads again, as one set forward does', () {
      fakeAsync((async) {
        var now = morning;
        on.value = true;
        final meetings = NextMeetings(
          read: calendars.read,
          isOn: () => on.value,
          switchChanges: on,
          now: () => now,
        )..start();
        async.flushMicrotasks();
        now = now.add(const Duration(seconds: 15));
        async.elapse(const Duration(seconds: 15));
        expect(calendars.reads, hasLength(1));
        now = now.subtract(const Duration(hours: 2));
        async.elapse(const Duration(seconds: 15));
        expect(calendars.reads, hasLength(2));
        meetings.dispose();
      }, initialTime: morning);
    });

    test('a change that leaves it on reads nothing more', () {
      fakeAsync((async) {
        final changes = ValueNotifier(0);
        final meetings = NextMeetings(
          read: calendars.read,
          isOn: () => true,
          switchChanges: changes,
        )..start();
        async.flushMicrotasks();
        expect(calendars.reads, hasLength(1));
        changes.value++;
        async.flushMicrotasks();
        expect(calendars.reads, hasLength(1));
        meetings.dispose();
      }, initialTime: morning);
    });

    test('an all-day event is never one of the meetings', () {
      fakeAsync((async) {
        calendars.meetings = [
          _meeting(
            'Holiday',
            DateTime(2027, 1, 9),
            length: const Duration(days: 1),
            allDay: true,
          ),
          _meeting('Standup', DateTime(2027, 1, 8, 10, 30)),
        ];
        on.value = true;
        final meetings = next()..start();
        async.flushMicrotasks();
        expect(meetings.meetings.map((m) => m.title), ['Standup']);
        meetings.dispose();
      }, initialTime: morning);
    });

    test('a later meeting renamed is listed by its new name', () {
      fakeAsync((async) {
        calendars.meetings = [
          _meeting('Standup', DateTime(2027, 1, 8, 10, 30)),
          _meeting('Planning', DateTime(2027, 1, 8, 14), id: 'p'),
        ];
        on.value = true;
        final meetings = next()..start();
        async.flushMicrotasks();
        var told = 0;
        meetings.addListener(() => told++);
        calendars.meetings = [
          _meeting('Standup', DateTime(2027, 1, 8, 10, 30)),
          _meeting('Planning, moved room', DateTime(2027, 1, 8, 14), id: 'p'),
        ];
        unawaited(meetings.refresh());
        async.flushMicrotasks();
        expect(told, 1);
        expect(meetings.meetings.map((m) => m.title), [
          'Standup',
          'Planning, moved room',
        ]);
        meetings.dispose();
      }, initialTime: morning);
    });

    test('far away, it tells its listeners once an hour', () {
      fakeAsync((async) {
        calendars.meetings = [_meeting('Standup', DateTime(2027, 1, 9, 9, 30))];
        on.value = true;
        final meetings = next()..start();
        async.flushMicrotasks();
        expect(meetings.countdown?.when, 'in 19h');
        var told = 0;
        meetings.addListener(() => told++);
        async.elapse(const Duration(hours: 3));
        expect(told, 3);
        expect(meetings.countdown?.when, 'in 16h');
        expect(meetings.countdown?.at, 'tomorrow 9:30');
        meetings.dispose();
      }, initialTime: DateTime(2027, 1, 8, 14, 30));
    });

    test('a read that fails keeps the last one', () {
      fakeAsync((async) {
        calendars.meetings = [
          _meeting('Standup', DateTime(2027, 1, 8, 10, 30)),
        ];
        on.value = true;
        final meetings = next()..start();
        async.flushMicrotasks();
        calendars.fails = true;
        async.elapse(const Duration(minutes: 5));
        expect(calendars.reads, hasLength(2));
        expect(meetings.meetings.map((m) => m.title), ['Standup']);
        meetings.dispose();
      }, initialTime: morning);
    });

    test('a clock that jumped, as after sleep, reads again at once', () {
      var now = morning;
      final meetings = NextMeetings(
        read: calendars.read,
        isOn: () => true,
        now: () => now,
      );
      fakeAsync((async) {
        calendars.meetings = [
          _meeting('Standup', DateTime(2027, 1, 8, 10, 30)),
        ];
        meetings.start();
        async.flushMicrotasks();
        expect(calendars.reads, hasLength(1));
        now = now.add(const Duration(seconds: 15));
        async.elapse(const Duration(seconds: 15));
        expect(calendars.reads, hasLength(1));
        // The computer slept for two hours: its next look is late.
        now = now.add(const Duration(hours: 2, seconds: 15));
        calendars.meetings = [_meeting('Lunch', DateTime(2027, 1, 8, 12, 29))];
        async.elapse(const Duration(seconds: 15));
        expect(calendars.reads, hasLength(2));
        expect(meetings.countdown?.name, 'Lunch');
        expect(meetings.countdown?.when, 'in 11m');
        meetings.dispose();
      });
    });

    test('refresh reads again now: the Mac woke or its time zone changed', () {
      fakeAsync((async) {
        on.value = true;
        final meetings = next()..start();
        async.flushMicrotasks();
        meetings.refresh();
        async.flushMicrotasks();
        expect(calendars.reads, hasLength(2));
        meetings.dispose();
      }, initialTime: morning);
    });

    test('a calendar shown or hidden reads again a moment later', () {
      fakeAsync((async) {
        final prefs = CalendarPrefs(MemoryStore());
        on.value = true;
        final meetings = next(readAgain: prefs)..start();
        async.flushMicrotasks();
        prefs.allDayEvents = false;
        prefs.declinedMeetings = true;
        async.elapse(const Duration(seconds: 2));
        expect(calendars.reads, hasLength(2));
        meetings.dispose();
      }, initialTime: morning);
    });

    test('a meeting that has ended leaves the list at the next look', () {
      fakeAsync((async) {
        calendars.meetings = [
          _meeting('Standup', DateTime(2027, 1, 8, 10)),
          _meeting('Design review', DateTime(2027, 1, 8, 14)),
        ];
        on.value = true;
        final meetings = next()..start();
        async.flushMicrotasks();
        expect(meetings.meetings.map((m) => m.title), [
          'Standup',
          'Design review',
        ]);
        async.elapse(const Duration(minutes: 13));
        expect(meetings.meetings.map((m) => m.title), ['Design review']);
        meetings.dispose();
      }, initialTime: morning);
    });
  });

  test('Name and time until the person picks another, kept on this device', () {
    final store = MemoryStore();
    final prefs = CalendarPrefs(store);
    expect(prefs.menuBarMeetings, MenuBarMeetings.nameAndTime);
    var told = 0;
    prefs.addListener(() => told++);
    prefs.menuBarMeetings = MenuBarMeetings.timeOnly;
    prefs.menuBarMeetings = MenuBarMeetings.timeOnly;
    expect(told, 1);
    expect(CalendarPrefs(store).menuBarMeetings, MenuBarMeetings.timeOnly);
    expect(
      [for (final shown in MenuBarMeetings.values) shown.label],
      ['Name and time', 'Only the time', 'Off'],
    );
  });
}
