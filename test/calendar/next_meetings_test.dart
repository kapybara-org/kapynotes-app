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
  List<CalendarPerson> people = const [],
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
  attendees: people,
);

const _me = CalendarPerson(name: 'Me', self: true);
const _priya = CalendarPerson(name: 'Priya');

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
        if (meeting.end.isAfter(from) && meeting.start.isBefore(to)) meeting,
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
      MenuBarChoice choice = const MenuBarChoice(),
    }) => meetingCountdown(meetings, now, region, choice: choice);
    const noTimeLeft = MenuBarChoice(timeLeft: false);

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
        onlyMeetings: false,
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
        onlyMeetings: false,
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

    test('with the time left off: now for its first ten minutes, then the '
        'next meeting or nothing', () {
      final standup = _meeting('Standup', DateTime(2027, 1, 8, 10, 30));
      final review = _meeting('Design review', DateTime(2027, 1, 8, 14));
      MeetingCountdown? at(DateTime now, List<CalendarEvent> meetings) =>
          meetingCountdown(meetings, now, _clock24, choice: noTimeLeft);
      expect(at(DateTime(2027, 1, 8, 10, 30), [standup]), (
        name: 'Standup',
        count: 1,
        when: 'now',
        at: 'now',
        now: true,
        onlyMeetings: false,
      ));
      expect(at(DateTime(2027, 1, 8, 10, 39, 59), [standup])?.when, 'now');
      expect(at(DateTime(2027, 1, 8, 10, 40), [standup]), isNull);
      expect(at(DateTime(2027, 1, 8, 10, 40), [standup, review]), (
        name: 'Design review',
        count: 1,
        when: 'in 3h',
        at: '14:00',
        now: false,
        onlyMeetings: false,
      ));
    });

    test('with the time left off, one in its first ten minutes stays now, '
        'however soon the next one starts', () {
      final standup = _meeting('Standup', DateTime(2027, 1, 8, 10, 30));
      final review = _meeting('Design review', DateTime(2027, 1, 8, 10, 40));
      final now = DateTime(2027, 1, 8, 10, 33);
      expect(meetingCountdown([standup, review], now, _clock24), (
        name: 'Design review',
        count: 1,
        when: 'in 7m',
        at: 'in 7 min',
        now: false,
        onlyMeetings: false,
      ), reason: 'with the time left on, the next one takes over');
      expect(
        meetingCountdown([standup, review], now, _clock24, choice: noTimeLeft),
        (
          name: 'Standup',
          count: 1,
          when: 'now',
          at: 'now',
          now: true,
          onlyMeetings: false,
        ),
      );
      expect(
        meetingCountdown(
          [standup, review],
          DateTime(2027, 1, 8, 10, 40),
          _clock24,
          choice: noTimeLeft,
        )?.name,
        'Design review',
      );
    });

    test('with the time left off, a meeting shorter than ten minutes is on '
        'now only until it ends', () {
      final quick = _meeting(
        'Quick check',
        DateTime(2027, 1, 8, 10, 30),
        length: const Duration(minutes: 5),
      );
      expect(
        at(DateTime(2027, 1, 8, 10, 34), [quick], choice: noTimeLeft)?.when,
        'now',
      );
      expect(
        at(DateTime(2027, 1, 8, 10, 35), [quick], choice: noTimeLeft),
        isNull,
      );
    });

    test('one that is on shows the time it has left until it ends, however '
        'long ago it started', () {
      final sync = _meeting(
        'Bengaluru sync',
        DateTime(2027, 1, 8, 10, 30),
        length: const Duration(minutes: 90),
      );
      expect(at(DateTime(2027, 1, 8, 11, 7), [sync]), (
        name: 'Bengaluru sync',
        count: 1,
        when: '53m left',
        at: '53 min left',
        now: true,
        onlyMeetings: false,
      ));
      expect(at(DateTime(2027, 1, 8, 10, 30), [sync])?.when, '1h 30m left');
      expect(at(DateTime(2027, 1, 8, 10, 30), [sync])?.at, 'until 12:00');
      expect(at(DateTime(2027, 1, 8, 11, 59, 30), [sync])?.when, '1m left');
      expect(at(DateTime(2027, 1, 8, 12), [sync]), isNull);
      final workshop = _meeting(
        'Workshop',
        DateTime(2027, 1, 8, 6),
        length: const Duration(hours: 9),
      );
      expect(
        at(DateTime(2027, 1, 8, 10, 18), [workshop])?.when,
        '5h left',
        reason: 'started four hours ago, it still counts',
      );
      expect(
        at(DateTime(2027, 1, 8, 10, 18), [workshop], region: _clock12)?.at,
        'until 3:00 PM',
      );
    });

    test('the next one, once it starts within ten minutes while another is '
        'still on', () {
      final sync = _meeting(
        'Bengaluru sync',
        DateTime(2027, 1, 8, 10, 30),
        length: const Duration(minutes: 90),
      );
      final standup = _meeting('Standup', DateTime(2027, 1, 8, 12));
      expect(
        at(DateTime(2027, 1, 8, 11, 49), [sync, standup])?.name,
        'Bengaluru sync',
      );
      expect(at(DateTime(2027, 1, 8, 11, 50), [sync, standup]), (
        name: 'Standup',
        count: 1,
        when: 'in 10m',
        at: 'in 10 min',
        now: false,
        onlyMeetings: false,
      ));
    });

    test('of two on at once, the one that started last', () {
      final morningBlock = _meeting(
        'Focus time',
        DateTime(2027, 1, 8, 9),
        length: const Duration(hours: 4),
      );
      final call = _meeting('Client call', DateTime(2027, 1, 8, 10));
      expect(at(morning, [morningBlock, call])?.name, 'Client call');
      expect(at(morning, [morningBlock, call])?.when, '12m left');
    });

    test('two on that started together stand together, with the time the '
        'first to end has left', () {
      final countdown = at(DateTime(2027, 1, 8, 11, 7), [
        _meeting(
          'Bengaluru sync',
          DateTime(2027, 1, 8, 10, 30),
          length: const Duration(minutes: 90),
        ),
        _meeting(
          'Hiring sync',
          DateTime(2027, 1, 8, 10, 30),
          length: const Duration(hours: 2),
        ),
      ]);
      expect(countdown?.count, 2);
      expect(countdown?.name, isNull);
      expect(countdown?.when, '53m left');
      expect(countdownLabel(countdown!, 8), '2 events');
      expect(meetingCountdownSentence(countdown), '2 events, 53 min left');
      expect(meetingCountdownSpoken(countdown), '2 events, 53 minutes left');
    });

    test('nothing until the next one is within Appears; one that is on '
        'shows whatever it says', () {
      final review = _meeting('Design review', DateTime(2027, 1, 8, 14));
      const hour = MenuBarChoice(appears: Duration(hours: 1));
      expect(at(morning, [review], choice: hour), isNull);
      expect(
        at(DateTime(2027, 1, 8, 13), [review], choice: hour)?.when,
        'in 1h',
      );
      expect(
        at(DateTime(2027, 1, 8, 14, 20), [review], choice: hour)?.when,
        '10m left',
      );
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
        onlyMeetings: false,
      ));
      expect(meetingCountdownSentence(countdown!), '2 events in 12 min');
      expect(meetingCountdownSpoken(countdown), '2 events, in 12 minutes');
      expect(countdownLabel(countdown, 8), '2 events');
      expect(
        countdownLabel(countdownNaming(countdown, null), 8),
        '2 events',
        reason: 'several are named by how many',
      );
      final meetingsOnly = at(morning, [
        _meeting('Standup', DateTime(2027, 1, 8, 10, 30)),
        _meeting('Hiring sync', DateTime(2027, 1, 8, 10, 30)),
      ], choice: const MenuBarChoice(onlyWithOthers: true));
      expect(meetingCountdownSentence(meetingsOnly!), '2 meetings in 12 min');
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
        onlyMeetings: false,
      );
      const later = (
        name: 'Standup',
        count: 1,
        when: '9:30',
        at: '9:30',
        now: false,
        onlyMeetings: false,
      );
      const tomorrow = (
        name: 'Standup',
        count: 1,
        when: 'tomorrow 9:30',
        at: 'tomorrow 9:30',
        now: false,
        onlyMeetings: false,
      );
      const started = (
        name: 'Standup',
        count: 1,
        when: 'now',
        at: 'now',
        now: true,
        onlyMeetings: false,
      );
      const unnamed = (
        name: null,
        count: 1,
        when: 'in 12m',
        at: 'in 12 min',
        now: false,
        onlyMeetings: false,
      );
      expect(meetingCountdownSentence(soon), 'Standup in 1 min');
      expect(meetingCountdownSentence(later), 'Standup at 9:30');
      expect(meetingCountdownSentence(started), 'Standup now');
      expect(meetingCountdownSentence(tomorrow), 'Standup tomorrow at 9:30');
      expect(meetingCountdownSpoken(tomorrow), 'Standup, tomorrow at 9:30');
      expect(meetingCountdownSentence(unnamed), 'Event in 12 min');
      expect(meetingCountdownSpoken(soon), 'Standup, in 1 minute');
      expect(meetingCountdownSpoken(later), 'Standup, at 9:30');
      expect(meetingCountdownSpoken(started), 'Standup, now');
      expect(meetingCountdownSpoken(unnamed), 'Next event, in 12 minutes');
      const left = (
        name: 'Standup',
        count: 1,
        when: '53m left',
        at: '53 min left',
        now: true,
        onlyMeetings: false,
      );
      const longLeft = (
        name: 'Standup',
        count: 1,
        when: '1h 20m left',
        at: 'until 12:00',
        now: true,
        onlyMeetings: false,
      );
      expect(meetingCountdownSentence(left), 'Standup, 53 min left');
      expect(meetingCountdownSpoken(left), 'Standup, 53 minutes left');
      expect(meetingCountdownSentence(longLeft), 'Standup until 12:00');
      expect(meetingCountdownSpoken(longLeft), 'Standup, until 12:00');
      expect(
        meetingCountdownSpoken((
          name: null,
          count: 1,
          when: 'in 1m',
          at: 'in 1 min',
          now: false,
          onlyMeetings: true,
        )),
        'Next meeting, in 1 minute',
      );
    });

    test('beside the icon, a name is cut to about the length in Sanjay\'s '
        'menu bar', () {
      MeetingCountdown named(String name) => (
        name: name,
        count: 1,
        when: '53m left',
        at: '53 min left',
        now: true,
        onlyMeetings: false,
      );
      expect(countdownLabel(named('Bengaluru sync'), 8), 'Bengalu…');
      expect(countdownLabel(named('Weekly design sync'), 8), 'Weekly…');
      expect(countdownLabel(named('Standup'), 8), 'Standup');
      expect(countdownLabel(named('Planning'), 8), 'Planning');
      expect(
        countdownLabel(countdownNaming(named('Standup'), null), 8),
        isNull,
      );
    });

    test('a row in the icon\'s menu says the time left once it has started, '
        'when the time left is on', () {
      final sync = _meeting(
        'Bengaluru sync',
        DateTime(2027, 1, 8, 10, 30),
        length: const Duration(minutes: 90),
      );
      final now = DateTime(2027, 1, 8, 11, 7);
      expect(
        meetingRowWhen(sync, now, _clock24, timeLeft: true),
        '53 min left',
      );
      expect(meetingRowWhen(sync, now, _clock24, timeLeft: false), 'now');
      expect(
        meetingRowWhen(
          _meeting('Standup', DateTime(2027, 1, 8, 12)),
          now,
          _clock24,
          timeLeft: true,
        ),
        'in 53 min',
      );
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

    test('a meeting on since long before the read still counts', () {
      fakeAsync((async) {
        calendars.meetings = [
          _meeting(
            'Workshop',
            DateTime(2027, 1, 8, 6),
            length: const Duration(hours: 9),
          ),
        ];
        on.value = true;
        final meetings = next()..start();
        async.flushMicrotasks();
        expect(meetings.meetings.map((m) => m.title), ['Workshop']);
        expect(meetings.countdown?.when, '5h left');
        meetings.dispose();
      }, initialTime: morning);
    });

    test('only meetings with other people, when the person asks: the list '
        'and the countdown both', () {
      fakeAsync((async) {
        var choice = const MenuBarChoice();
        final changes = ValueNotifier(0);
        calendars.meetings = [
          _meeting('Gym', DateTime(2027, 1, 8, 10, 30)),
          _meeting('Alone', DateTime(2027, 1, 8, 11), people: [_me]),
          _meeting('Pricing', DateTime(2027, 1, 8, 14), people: [_me, _priya]),
        ];
        on.value = true;
        final meetings = NextMeetings(
          read: calendars.read,
          isOn: () => on.value,
          switchChanges: on,
          readAgain: changes,
          choice: () => choice,
        )..start();
        async.flushMicrotasks();
        expect(meetings.meetings.map((m) => m.title), [
          'Gym',
          'Alone',
          'Pricing',
        ]);
        choice = const MenuBarChoice(onlyWithOthers: true);
        changes.value++;
        async.flushMicrotasks();
        expect(meetings.meetings.map((m) => m.title), ['Pricing']);
        expect(meetings.countdown?.name, 'Pricing');
        expect(meetings.countdown?.onlyMeetings, isTrue);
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

  test('what counts by the icon: every calendar, every event, a day ahead '
      'and the time left, until the person picks otherwise', () {
    final store = MemoryStore();
    final prefs = CalendarPrefs(store);
    const work = CalendarInfo(
      kind: CalendarKind.google,
      accountId: 'a',
      id: 'work',
      name: 'Work',
    );
    const home = CalendarInfo(
      kind: CalendarKind.google,
      accountId: 'a',
      id: 'home',
      name: 'Home',
    );
    expect(prefs.menuBarChoice, const MenuBarChoice());
    expect(prefs.menuBarAppears, const Duration(hours: 24));
    expect(prefs.inMenuBar(work), isTrue);
    var told = 0;
    prefs.addListener(() => told++);
    prefs.setInMenuBar(home, false);
    prefs.setInMenuBar(home, false);
    prefs.menuBarOnlyWithOthers = true;
    prefs.menuBarAppears = const Duration(hours: 1);
    prefs.menuBarAppears = const Duration(minutes: 7);
    prefs.menuBarTimeLeft = false;
    expect(told, 4);
    final again = CalendarPrefs(store);
    expect(again.inMenuBar(home), isFalse);
    expect(again.inMenuBar(work), isTrue);
    expect(
      again.menuBarChoice,
      const MenuBarChoice(
        onlyWithOthers: true,
        appears: Duration(hours: 1),
        timeLeft: false,
      ),
    );
    again.setInMenuBar(home, true);
    expect(CalendarPrefs(store).inMenuBar(home), isTrue);
    store.data[CalendarPrefs.storeKey] = {'menuBarAppears': 42};
    expect(
      CalendarPrefs(store).menuBarAppears,
      const Duration(hours: 24),
      reason: 'a time Settings never offered reads as a day',
    );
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
