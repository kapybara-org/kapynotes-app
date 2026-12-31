import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/calendar/android_calendar.dart';
import 'package:kapy_notes/calendar/apple_calendar.dart';
import 'package:kapy_notes/calendar/calendar_http.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_oauth.dart';
import 'package:kapy_notes/calendar/calendar_tokens.dart';
import 'package:kapy_notes/calendar/calendar_writer.dart';
import 'package:kapy_notes/calendar/device_calendar.dart';
import 'package:kapy_notes/calendar/google_calendar.dart';
import 'package:kapy_notes/calendar/outlook_calendar.dart';

import 'calendar_fakes.dart';

/// What changing an event needs from each source's reads, and the writers,
/// against recorded answers: done, changed elsewhere, not allowed, gone, no
/// connection, one of a series, organizer and guest.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final work = calendar(googleAccount(), 'sam@rivera.studio', 'Work');
  final team = calendar(outlookAccount, 'AAMk=team', 'Team');
  final standup = DateTime.utc(2026, 12, 10, 3, 30);
  const sam = CalendarPerson(email: 'sam@rivera.studio', self: true);
  const priya = CalendarPerson(
    name: 'Priya',
    email: 'priya@acme.com',
    response: CalendarResponse.organizer,
  );

  CalendarEvent mine(
    CalendarInfo calendar, {
    String id = 'e1',
    String? occurrenceId,
    DateTime? occurrence,
    DateTime? start,
    String? version = 'v1',
    CalendarLock? lock,
    CalendarPerson? organizer,
    List<CalendarPerson> attendees = const [],
    CalendarResponse response = CalendarResponse.organizer,
    bool cancelled = false,
  }) {
    final at = start ?? occurrence ?? standup;
    return CalendarEvent(
      kind: calendar.kind,
      accountId: calendar.accountId,
      calendarId: calendar.id,
      eventId: id,
      title: 'Standup',
      start: at,
      end: at.add(const Duration(minutes: 30)),
      location: 'Room 2',
      occurrence: occurrence,
      occurrenceId: occurrenceId,
      version: version,
      lock: lock,
      organizer: organizer,
      attendees: attendees,
      response: response,
      cancelled: cancelled,
    );
  }

  CalendarChange later(
    CalendarEvent event, {
    Duration by = const Duration(hours: 1),
  }) => CalendarChange(
    title: event.title,
    start: event.start.add(by),
    end: event.end.add(by),
    location: event.location,
  );

  group('what an event says about changing it', () {
    test('it can be changed only unlocked, with a version, and not '
        'cancelled', () {
      expect(mine(work).canChange, isTrue);
      expect(mine(work, lock: CalendarLock.organizer).canChange, isFalse);
      expect(mine(work, version: null).canChange, isFalse);
      expect(mine(work, cancelled: true).canChange, isFalse);
    });

    test('the person organizes their own meeting, or one with no one else '
        'on it', () {
      expect(mine(work, organizer: sam).organizing, isTrue);
      expect(mine(work, organizer: priya).organizing, isFalse);
      expect(
        mine(
          work,
          response: CalendarResponse.accepted,
          attendees: const [
            sam,
            CalendarPerson(email: 'r@acme.com', room: true),
          ],
        ).organizing,
        isTrue,
      );
      expect(
        mine(
          work,
          response: CalendarResponse.accepted,
          attendees: const [
            sam,
            CalendarPerson(email: 'lee@acme.com'),
          ],
        ).organizing,
        isFalse,
      );
    });

    test('guests are everyone but the person, rooms and their other '
        'addresses, each once', () {
      final event = mine(
        work,
        organizer: priya,
        attendees: const [
          sam,
          CalendarPerson(email: 'PRIYA@acme.com'),
          CalendarPerson(email: 'lee@acme.com'),
          CalendarPerson(email: 'room2@acme.com', room: true),
          CalendarPerson(email: 'sam@acme.com'),
          CalendarPerson(name: 'No address'),
        ],
      );
      expect(event.guests(), 4);
      expect(event.guests(['Sam@Acme.com']), 3);
    });

    test('an occurrence names its series', () {
      expect(mine(work).seriesId, isNull);
      expect(mine(work, id: 's1', occurrence: standup).seriesId, 's1');
    });
  });

  group('refused before asking', () {
    test('locked is not allowed; no version or cancelled is refused', () {
      expect(
        calendarRefusal(
          mine(work, lock: CalendarLock.holidays),
          CalendarSpan.one,
        ),
        CalendarWriteResult.notAllowed,
      );
      expect(
        calendarRefusal(mine(work, version: null), CalendarSpan.one),
        CalendarWriteResult.refused,
      );
      expect(
        calendarRefusal(mine(work, cancelled: true), CalendarSpan.one),
        CalendarWriteResult.refused,
      );
      expect(calendarRefusal(mine(work), CalendarSpan.one), isNull);
    });

    test('an end before the start, or an all-day event of no days', () {
      final event = mine(work);
      expect(
        calendarRefusal(
          event,
          CalendarSpan.one,
          CalendarChange(
            title: 'x',
            start: standup,
            end: standup.subtract(const Duration(minutes: 1)),
          ),
        ),
        CalendarWriteResult.refused,
      );
      final day = DateTime.utc(2026, 12, 10);
      expect(
        calendarRefusal(
          event,
          CalendarSpan.one,
          CalendarChange(title: 'x', start: day, end: day, allDay: true),
        ),
        CalendarWriteResult.refused,
      );
      expect(
        calendarRefusal(
          event,
          CalendarSpan.one,
          CalendarChange(
            title: 'x',
            start: day,
            end: day.add(const Duration(days: 1)),
            allDay: true,
          ),
        ),
        isNull,
      );
    });

    test('all of a series keeps all day or timed, and all-day dates; a '
        'timed day is left to its writer, which knows the series\' zone', () {
      final third = mine(work, id: 's1', occurrence: standup);
      expect(calendarRefusal(third, CalendarSpan.all, later(third)), isNull);
      expect(
        calendarRefusal(
          third,
          CalendarSpan.all,
          later(third, by: const Duration(days: 1)),
        ),
        isNull,
      );
      final holiday = CalendarEvent(
        kind: work.kind,
        accountId: work.accountId,
        calendarId: work.id,
        eventId: 'h1',
        title: 'Offsite',
        start: DateTime.utc(2026, 12, 10),
        end: DateTime.utc(2026, 12, 11),
        allDay: true,
        occurrence: DateTime.utc(2026, 12, 10),
        version: 'v1',
        response: CalendarResponse.organizer,
      );
      expect(
        calendarRefusal(
          holiday,
          CalendarSpan.all,
          CalendarChange(
            title: 'Offsite',
            start: DateTime.utc(2026, 12, 11),
            end: DateTime.utc(2026, 12, 12),
            allDay: true,
          ),
        ),
        CalendarWriteResult.refused,
      );
      expect(
        calendarRefusal(
          holiday,
          CalendarSpan.all,
          CalendarChange(
            title: 'Offsite',
            start: DateTime.utc(2026, 12, 10),
            end: DateTime.utc(2026, 12, 12),
            allDay: true,
          ),
        ),
        isNull,
      );
      final day = DateTime.utc(2026, 12, 10);
      expect(
        calendarRefusal(
          third,
          CalendarSpan.all,
          CalendarChange(
            title: 'x',
            start: day,
            end: day.add(const Duration(days: 1)),
            allDay: true,
          ),
        ),
        CalendarWriteResult.refused,
      );
      expect(
        calendarRefusal(
          third,
          CalendarSpan.one,
          later(third, by: const Duration(days: 1)),
        ),
        isNull,
      );
      expect(
        calendarRefusal(
          mine(work),
          CalendarSpan.all,
          later(mine(work), by: const Duration(days: 1)),
        ),
        isNull,
        reason: 'an event that does not repeat is one, whatever was asked',
      );
    });
  });

  group('reading what changing needs', () {
    test('Google: a calendar is locked by its role, as holidays, subscribed '
        'or read only', () {
      CalendarLock? lock(String id, String role) => googleCalendar({
        'id': id,
        'summary': id,
        'accessRole': role,
      }, accountId: 'g-1')!.lock;
      expect(lock('sam@rivera.studio', 'owner'), isNull);
      expect(lock('team@rivera.studio', 'writer'), isNull);
      expect(
        lock('en.indian#holiday@group.v.calendar.google.com', 'reader'),
        CalendarLock.holidays,
      );
      expect(
        lock('addressbook#contacts@group.v.calendar.google.com', 'reader'),
        CalendarLock.holidays,
      );
      expect(
        lock('abc123@group.v.calendar.google.com', 'reader'),
        CalendarLock.subscribed,
      );
      expect(
        lock('xyz@import.calendar.google.com', 'reader'),
        CalendarLock.subscribed,
      );
      expect(lock('lee@acme.com', 'freeBusyReader'), CalendarLock.readOnly);
      expect(lock('lee@acme.com', 'somethingNew'), isNull);
    });

    test('Google: an event carries its etag, its occurrence id, and who may '
        'change it', () {
      Map<String, Object?> item([Map<String, Object?> more = const {}]) => {
        'id': 'e1',
        'etag': '"3181"',
        'status': 'confirmed',
        'summary': 'Standup',
        'start': {'dateTime': '2026-12-10T09:00:00+05:30'},
        'end': {'dateTime': '2026-12-10T09:30:00+05:30'},
        ...more,
      };
      final own = googleEvent(
        item({
          'organizer': {'email': 'sam@rivera.studio', 'self': true},
        }),
        work,
      )!;
      expect(own.version, '"3181"');
      expect(own.lock, isNull);
      expect(own.organizing, isTrue);
      expect(own.occurrenceId, isNull);

      final theirs = googleEvent(
        item({
          'organizer': {'email': 'priya@acme.com'},
        }),
        work,
      )!;
      expect(theirs.lock, CalendarLock.organizer);
      expect(theirs.canChange, isFalse);
      final open = googleEvent(
        item({
          'organizer': {'email': 'priya@acme.com'},
          'guestsCanModify': true,
        }),
        work,
      )!;
      expect(open.lock, isNull);
      expect(open.organizing, isFalse);

      expect(
        googleEvent(item({'eventType': 'birthday'}), work)!.lock,
        CalendarLock.holidays,
      );
      final shared = calendar(googleAccount(), 'lee@acme.com', 'Lee');
      final readOnly = CalendarInfo(
        kind: shared.kind,
        accountId: shared.accountId,
        id: shared.id,
        name: shared.name,
        lock: CalendarLock.readOnly,
      );
      expect(googleEvent(item(), readOnly)!.lock, CalendarLock.readOnly);

      final third = googleEvent(
        item({
          'id': 's1_20261212T033000Z',
          'recurringEventId': 's1',
          'originalStartTime': {'dateTime': '2026-12-12T03:30:00Z'},
        }),
        work,
      )!;
      expect(third.eventId, 's1');
      expect(third.seriesId, 's1');
      expect(third.occurrenceId, 's1_20261212T033000Z');
    });

    test('Outlook: a calendar it can\'t edit is read only; someone else\'s '
        'meeting is theirs; the change key is the version', () {
      expect(
        outlookCalendar({'id': 'c', 'canEdit': false}, accountId: 'o-1')!.lock,
        CalendarLock.readOnly,
      );
      expect(
        outlookCalendar({'id': 'c', 'canEdit': true}, accountId: 'o-1')!.lock,
        isNull,
      );
      Map<String, Object?> item([Map<String, Object?> more = const {}]) => {
        'id': 'AAMk=1',
        'changeKey': 'ck-1',
        'subject': 'Review',
        'isAllDay': false,
        'type': 'singleInstance',
        'start': {'dateTime': '2026-12-10T09:00:00.0000000', 'timeZone': 'UTC'},
        'end': {'dateTime': '2026-12-10T09:30:00.0000000', 'timeZone': 'UTC'},
        'organizer': {
          'emailAddress': {'address': 'sam@acme.com'},
        },
        'isOrganizer': true,
        ...more,
      };
      final own = outlookEvent(item(), team)!;
      expect(own.version, 'ck-1');
      expect(own.lock, isNull);
      expect(own.organizing, isTrue);
      final theirs = outlookEvent(
        item({
          'organizer': {
            'emailAddress': {'address': 'priya@acme.com'},
          },
          'isOrganizer': false,
        }),
        team,
      )!;
      expect(theirs.lock, CalendarLock.organizer);
      final third = outlookEvent(
        item({
          'id': 'AAMk=occ',
          'type': 'occurrence',
          'seriesMasterId': 'AAMk=master',
        }),
        team,
      )!;
      expect(third.eventId, 'AAMk=master');
      expect(third.occurrenceId, 'AAMk=occ');
    });

    test('Apple: lock and version come from the channel as they are', () {
      final info = appleCalendarInfo({
        'id': 'c',
        'name': 'Birthdays',
        'lock': 'holidays',
      })!;
      expect(info.lock, CalendarLock.holidays);
      expect(appleCalendarInfo({'id': 'c', 'lock': 'nonsense'})!.lock, isNull);
      final event = appleEvent({
        'id': 'ek1',
        'calendar': 'c',
        'title': 'Standup',
        'start': '2026-12-10T03:30:00Z',
        'end': '2026-12-10T04:00:00Z',
        'occurrence': '2026-12-10T03:30:00Z',
        'lock': 'organizer',
        'version': 'digest',
      })!;
      expect(event.lock, CalendarLock.organizer);
      expect(event.version, 'digest');
      expect(event.occurrenceId, isNull);
      expect(event.seriesId, 'ek1');
    });

    test('Android: lock and version as sent; a moved occurrence is its own '
        'row', () {
      expect(
        androidCalendarInfo({'id': '3', 'lock': 'subscribed'})!.lock,
        CalendarLock.subscribed,
      );
      Map<String, Object?> row([Map<String, Object?> more = const {}]) => {
        'id': '41',
        'calendar': '3',
        'begin': standup.millisecondsSinceEpoch,
        'end': standup.add(const Duration(minutes: 30)).millisecondsSinceEpoch,
        'title': 'Standup',
        'repeats': true,
        'lock': 'readOnly',
        'version': 'digest',
        ...more,
      };
      final plain = androidEvent(row())!;
      expect(plain.lock, CalendarLock.readOnly);
      expect(plain.version, 'digest');
      expect(plain.eventId, '41');
      expect(plain.occurrenceId, isNull);
      final moved = androidEvent(row({'id': '42', 'originalId': '41'}))!;
      expect(moved.eventId, '41');
      expect(moved.occurrenceId, '42');
    });
  });

  late List<http.Request> sent;
  late List<Object> answers;

  Future<CalendarHttp> connection(CalendarAccount account) async {
    final tokens = CalendarTokenStore(MemorySecureStore());
    await tokens.put(
      StoredCalendarAccount(
        account: account,
        refreshToken: 'r',
        accessToken: 'a',
        expiresAt: DateTime.utc(2100),
      ),
    );
    final provider = testProvider(account.kind);
    final client = MockClient((request) async {
      if (request.url == provider.tokenUrl) {
        return http.Response(
          jsonEncode({'access_token': 'fresh', 'expires_in': 3600}),
          200,
        );
      }
      sent.add(request);
      final answer = switch (answers.removeAt(0)) {
        final Object Function(http.Request) answering => answering(request),
        final answer => answer,
      };
      if (answer is http.ClientException) throw answer;
      if (answer is int) return http.Response('{}', answer);
      if (answer is http.Response) return answer;
      return http.Response(jsonEncode(answer), 200);
    });
    return CalendarHttp(
      provider: provider,
      accountKey: account.key,
      tokens: tokens,
      signIn: CalendarSignIn(client: client),
      client: client,
      pause: (_) async {},
    );
  }

  setUp(() {
    sent = [];
    answers = [];
  });

  group('Google', () {
    Future<GoogleCalendarWriter> writer() async =>
        GoogleCalendarWriter(await connection(googleAccount()));

    Map<String, Object?> item(
      String id,
      String etag, {
      String title = 'Standup',
    }) => {
      'id': id,
      'etag': etag,
      'status': 'confirmed',
      'summary': title,
      'start': {'dateTime': '2026-12-10T09:00:00+05:30'},
      'end': {'dateTime': '2026-12-10T09:30:00+05:30'},
    };

    test('a change sends only what changed, over the etag read, and says '
        'whether guests are told', () async {
      final google = await writer();
      expect(google.guestNotice, CalendarGuestNotice.asked);
      final event = mine(work);
      answers.add({'etag': 'v2'});
      final result = await google.change(event, later(event));
      expect(result.outcome, CalendarWriteOutcome.done);
      expect(result.version, 'v2');
      final request = sent.single;
      expect(request.method, 'PATCH');
      expect(request.url.pathSegments.skip(2), [
        'calendars',
        'sam@rivera.studio',
        'events',
        'e1',
      ]);
      expect(request.url.queryParameters['sendUpdates'], 'all');
      expect(request.headers['If-Match'], 'v1');
      expect(jsonDecode(request.body), {
        'start': {'dateTime': '2026-12-10T04:30:00.000Z', 'date': null},
        'end': {'dateTime': '2026-12-10T05:00:00.000Z', 'date': null},
      });

      answers.add({'etag': 'v3'});
      await google.change(
        event,
        CalendarChange(
          title: 'Standup, short',
          start: event.start,
          end: event.end,
          location: event.location,
        ),
        tellGuests: false,
      );
      expect(sent.last.url.queryParameters['sendUpdates'], 'none');
      expect(jsonDecode(sent.last.body), {'summary': 'Standup, short'});
    });

    test('all day is sent as dates with the time cleared', () async {
      final google = await writer();
      answers.add({'etag': 'v2'});
      final day = DateTime.utc(2026, 12, 10);
      await google.change(
        mine(work),
        CalendarChange(
          title: 'Standup',
          start: day,
          end: day.add(const Duration(days: 1)),
          allDay: true,
          location: 'Room 2',
        ),
      );
      expect(jsonDecode(sent.single.body), {
        'start': {'date': '2026-12-10', 'dateTime': null},
        'end': {'date': '2026-12-11', 'dateTime': null},
      });
    });

    test('nothing changed asks nothing', () async {
      final event = mine(work);
      final result = await (await writer()).change(
        event,
        CalendarChange.of(event),
      );
      expect(result.outcome, CalendarWriteOutcome.done);
      expect(result.version, 'v1');
      expect(sent, isEmpty);
    });

    test('a 412 is changed elsewhere, with the event as it is now', () async {
      final event = mine(work);
      answers.addAll([412, item('e1', 'v9', title: 'Standup, moved')]);
      final result = await (await writer()).change(event, later(event));
      expect(result.outcome, CalendarWriteOutcome.changedElsewhere);
      expect(result.event!.title, 'Standup, moved');
      expect(result.event!.version, 'v9');
      expect(sent.map((r) => r.method), ['PATCH', 'GET']);
    });

    test('gone, not allowed, needs permission and no connection', () async {
      final google = await writer();
      final event = mine(work);
      Future<CalendarWriteOutcome> answering(Object answer) async {
        answers.add(answer);
        return (await google.change(event, later(event))).outcome;
      }

      expect(await answering(404), CalendarWriteOutcome.gone);
      expect(await answering(410), CalendarWriteOutcome.gone);
      expect(
        await answering(
          http.Response(
            '{"error":{"errors":[{"reason":"forbiddenForNonOrganizer"}]}}',
            403,
          ),
        ),
        CalendarWriteOutcome.notAllowed,
      );
      expect(
        await answering(
          http.Response(
            '{"error":{"errors":[{"reason":"insufficientPermissions"}]}}',
            403,
          ),
        ),
        CalendarWriteOutcome.needsPermission,
      );
      expect(
        await answering(
          http.Response(
            '{"error":{"errors":[{"reason":"rateLimitExceeded"}]}}',
            403,
          ),
        ),
        CalendarWriteOutcome.noConnection,
      );
      expect(await answering(503), CalendarWriteOutcome.noConnection);
      expect(
        await answering(http.ClientException('offline')),
        CalendarWriteOutcome.noConnection,
      );
      expect(await answering(400), CalendarWriteOutcome.refused);
      expect(answers, isEmpty, reason: 'nothing is tried again');
    });

    test('someone else\'s meeting is not allowed without asking; a guest '
        'the organizer lets change it writes', () async {
      final google = await writer();
      final theirs = mine(work, organizer: priya, lock: CalendarLock.organizer);
      expect(
        (await google.change(theirs, later(theirs))).outcome,
        CalendarWriteOutcome.notAllowed,
      );
      expect(
        (await google.delete(theirs)).outcome,
        CalendarWriteOutcome.notAllowed,
      );
      expect(sent, isEmpty);
      final open = mine(
        work,
        organizer: priya,
        response: CalendarResponse.accepted,
      );
      answers.add({'etag': 'v2'});
      expect(
        (await google.change(open, later(open))).outcome,
        CalendarWriteOutcome.done,
      );
    });

    test('this one of a series goes to the occurrence', () async {
      final third = mine(
        work,
        id: 's1',
        occurrenceId: 's1_20261212T033000Z',
        occurrence: DateTime.utc(2026, 12, 12, 3, 30),
      );
      answers.add({'etag': 'o2'});
      await (await writer()).change(
        third,
        later(third, by: const Duration(days: 1)),
      );
      expect(sent.single.url.pathSegments.last, 's1_20261212T033000Z');
      expect(sent.single.headers['If-Match'], 'v1');
    });

    test('all of a series checks the occurrence, then moves the series in '
        'its own zone over the series\' etag', () async {
      final third = mine(
        work,
        id: 's1',
        occurrenceId: 's1_20261212T033000Z',
        occurrence: DateTime.utc(2026, 12, 12, 3, 30),
      );
      answers.addAll([
        item('s1_20261212T033000Z', 'v1'),
        {
          'id': 's1',
          'etag': 's-1',
          'start': {
            'dateTime': '2026-12-10T09:00:00+05:30',
            'timeZone': 'Asia/Kolkata',
          },
          'end': {
            'dateTime': '2026-12-10T09:30:00+05:30',
            'timeZone': 'Asia/Kolkata',
          },
        },
        {'etag': 's-2'},
      ]);
      final result = await (await writer()).change(
        third,
        later(third),
        span: CalendarSpan.all,
      );
      expect(result.outcome, CalendarWriteOutcome.done);
      expect(result.version, 's-2');
      expect(sent.map((r) => r.url.pathSegments.last), [
        's1_20261212T033000Z',
        's1',
        's1',
      ]);
      expect(sent.last.headers['If-Match'], 's-1');
      expect(jsonDecode(sent.last.body), {
        'start': {
          'dateTime': '2026-12-10T04:30:00.000Z',
          'date': null,
          'timeZone': 'Asia/Kolkata',
        },
        'end': {
          'dateTime': '2026-12-10T05:00:00.000Z',
          'date': null,
          'timeZone': 'Asia/Kolkata',
        },
      });
    });

    test('all of a series never moves to another day in its own zone, '
        'whatever day it is here', () async {
      // Monday 22:30 in New York, which is Tuesday in India.
      final monday = DateTime.utc(2026, 12, 8, 3, 30);
      final third = mine(
        work,
        id: 's1',
        occurrenceId: 's1_20261208T033000Z',
        occurrence: monday,
      );
      Map<String, Object?> series() => {
        'id': 's1',
        'etag': 's-1',
        'start': {
          'dateTime': '2026-12-07T22:30:00-05:00',
          'timeZone': 'America/New_York',
        },
        'end': {
          'dateTime': '2026-12-07T23:00:00-05:00',
          'timeZone': 'America/New_York',
        },
      };
      answers.addAll([item('s1_20261208T033000Z', 'v1'), series()]);
      final midnight = await (await writer()).change(
        third,
        later(third, by: const Duration(minutes: 90)),
        span: CalendarSpan.all,
      );
      expect(midnight.outcome, CalendarWriteOutcome.refused);
      expect(midnight.otherDay, isTrue);
      expect(midnight.zone, 'America/New_York');
      expect(sent.map((r) => r.method), ['GET', 'GET']);

      sent.clear();
      answers.addAll([
        item('s1_20261208T033000Z', 'v1'),
        series(),
        {'etag': 's-2'},
      ]);
      final earlier = await (await writer()).change(
        third,
        later(third, by: const Duration(hours: -4)),
        span: CalendarSpan.all,
      );
      expect(
        earlier.outcome,
        CalendarWriteOutcome.done,
        reason: 'Monday 18:30 in New York, though the day before in UTC',
      );
      expect((jsonDecode(sent.last.body) as Map)['start'], {
        'dateTime': '2026-12-07T23:30:00.000Z',
        'date': null,
        'timeZone': 'America/New_York',
      });

      sent.clear();
      final floating = series()
        ..['start'] = {'dateTime': '2026-12-07T22:30:00-05:00'};
      answers.addAll([item('s1_20261208T033000Z', 'v1'), floating]);
      expect(
        (await (await writer()).change(
          third,
          later(third),
          span: CalendarSpan.all,
        )).outcome,
        CalendarWriteOutcome.refused,
        reason: 'a series with no zone of its own is never guessed at',
      );

      // This Monday was moved to 09:00 on its own; three hours later is still
      // Monday for it, but Tuesday 01:30 for the series.
      sent.clear();
      final moved = mine(
        work,
        id: 's1',
        occurrenceId: 's1_20261208T033000Z',
        occurrence: monday,
        start: DateTime.utc(2026, 12, 7, 14),
      );
      answers.addAll([item('s1_20261208T033000Z', 'v1'), series()]);
      expect(
        (await (await writer()).change(
          moved,
          later(moved, by: const Duration(hours: 3)),
          span: CalendarSpan.all,
        )).outcome,
        CalendarWriteOutcome.refused,
        reason: 'the series\' own day decides, not the occurrence that is open',
      );
      expect(sent.map((r) => r.method), ['GET', 'GET']);
    });

    test('all of a series stops when the occurrence changed since', () async {
      final third = mine(
        work,
        id: 's1',
        occurrenceId: 's1_x',
        occurrence: standup,
      );
      answers.add(item('s1_x', 'v7', title: 'Moved'));
      final result = await (await writer()).delete(
        third,
        span: CalendarSpan.all,
      );
      expect(result.outcome, CalendarWriteOutcome.changedElsewhere);
      expect(sent.single.method, 'GET');
    });

    test('a delete is over the etag read, and tells guests as asked', () async {
      answers.add(204);
      final result = await (await writer()).delete(
        mine(work),
        tellGuests: false,
      );
      expect(result.outcome, CalendarWriteOutcome.done);
      expect(sent.single.method, 'DELETE');
      expect(sent.single.headers['If-Match'], 'v1');
      expect(sent.single.url.queryParameters['sendUpdates'], 'none');
    });

    test('a sign-in that no longer works needs permission', () async {
      final google = await writer();
      answers.addAll([401, 401]);
      expect(
        (await google.delete(mine(work))).outcome,
        CalendarWriteOutcome.needsPermission,
      );
    });
  });

  group('Outlook', () {
    Future<OutlookCalendarWriter> writer() async =>
        OutlookCalendarWriter(await connection(outlookAccount));

    Map<String, Object?> item(
      String id,
      String changeKey, {
      String title = 'Standup',
    }) => {
      'id': id,
      'changeKey': changeKey,
      'subject': title,
      'isAllDay': false,
      'type': 'singleInstance',
      'start': {'dateTime': '2026-12-10T03:30:00.0000000', 'timeZone': 'UTC'},
      'end': {'dateTime': '2026-12-10T04:00:00.0000000', 'timeZone': 'UTC'},
    };

    test('reads the change key again, then writes over it', () async {
      final outlook = await writer();
      expect(outlook.guestNotice, CalendarGuestNotice.byCalendar);
      final event = mine(team);
      answers.addAll([
        item('e1', 'v1'),
        {'changeKey': 'v2'},
      ]);
      final result = await outlook.change(event, later(event));
      expect(result.outcome, CalendarWriteOutcome.done);
      expect(result.version, 'v2');
      expect(sent.map((r) => r.method), ['GET', 'PATCH']);
      expect(sent.last.url.pathSegments.skip(1), ['me', 'events', 'e1']);
      expect(sent.last.headers['If-Match'], 'W/"v1"');
      expect(jsonDecode(sent.last.body), {
        'isAllDay': false,
        'start': {'dateTime': '2026-12-10T04:30:00', 'timeZone': 'UTC'},
        'end': {'dateTime': '2026-12-10T05:00:00', 'timeZone': 'UTC'},
      });
    });

    test('a change key that moved is changed elsewhere, before or at the '
        'write', () async {
      final outlook = await writer();
      final event = mine(team);
      answers.add(item('e1', 'v9', title: 'Moved'));
      final before = await outlook.change(event, later(event));
      expect(before.outcome, CalendarWriteOutcome.changedElsewhere);
      expect(before.event!.title, 'Moved');
      expect(sent.single.method, 'GET');

      for (final status in [409, 412]) {
        sent.clear();
        answers.addAll([
          item('e1', 'v1'),
          status,
          item('e1', 'v9', title: 'Moved'),
        ]);
        final at = await outlook.delete(event);
        expect(at.outcome, CalendarWriteOutcome.changedElsewhere);
        expect(sent.map((r) => r.method), ['GET', 'DELETE', 'GET']);
      }
    });

    test('gone, needs permission and no connection', () async {
      final outlook = await writer();
      final event = mine(team);
      Future<CalendarWriteOutcome> answering(List<Object> these) async {
        answers.addAll(these);
        return (await outlook.change(event, later(event))).outcome;
      }

      expect(await answering([404]), CalendarWriteOutcome.gone);
      expect(
        await answering([item('e1', 'v2')..['isCancelled'] = true]),
        CalendarWriteOutcome.gone,
      );
      expect(
        await answering([item('e1', 'v1'), 404]),
        CalendarWriteOutcome.gone,
      );
      expect(
        await answering([item('e1', 'v1'), 403]),
        CalendarWriteOutcome.needsPermission,
      );
      expect(
        await answering([http.ClientException('offline')]),
        CalendarWriteOutcome.noConnection,
      );
      expect(
        await answering([item('e1', 'v1'), 503]),
        CalendarWriteOutcome.noConnection,
      );
      expect(
        await answering([item('e1', 'v1'), 400]),
        CalendarWriteOutcome.refused,
      );
      expect(answers, isEmpty, reason: 'nothing is tried again');
    });

    test('someone else\'s meeting is not allowed without asking', () async {
      final theirs = mine(team, organizer: priya, lock: CalendarLock.organizer);
      expect(
        (await (await writer()).change(theirs, later(theirs))).outcome,
        CalendarWriteOutcome.notAllowed,
      );
      expect(sent, isEmpty);
    });

    test('this one of a series goes to the occurrence', () async {
      final third = mine(
        team,
        id: 'master',
        occurrenceId: 'occ',
        occurrence: standup,
      );
      answers.addAll([item('occ', 'v1'), 204]);
      expect(
        (await (await writer()).delete(third)).outcome,
        CalendarWriteOutcome.done,
      );
      expect(sent.map((r) => r.url.pathSegments.last), ['occ', 'occ']);
      expect(sent.last.headers['If-Match'], 'W/"v1"');
    });

    /// The master as Graph answers it: in the zone `Prefer` asks for, or in
    /// UTC without it.
    Object Function(http.Request) master(
      String zone,
      String wall, {
      required String utc,
    }) => (request) {
      final asked = request.headers['Prefer'] == 'outlook.timezone="$zone"';
      String plus30(String at) =>
          '${at.substring(0, 14)}${(int.parse(at.substring(14, 16)) + 30).toString().padLeft(2, '0')}:00';
      return {
        'id': 'master',
        'changeKey': 'm-1',
        'start': {
          'dateTime': '${asked ? wall : utc}.0000000',
          'timeZone': asked ? zone : 'UTC',
        },
        'end': {
          'dateTime': '${plus30(asked ? wall : utc)}.0000000',
          'timeZone': asked ? zone : 'UTC',
        },
      };
    };

    test('all of a series moves the master in its own zone, over its '
        'change key', () async {
      final third = mine(
        team,
        id: 'master',
        occurrenceId: 'occ',
        occurrence: standup,
      );
      answers.addAll([
        item('occ', 'v1'),
        {'originalStartTimeZone': 'India Standard Time'},
        master(
          'India Standard Time',
          '2026-12-08T09:00:00',
          utc: '2026-12-08T03:30:00',
        ),
        {'changeKey': 'm-2'},
      ]);
      final result = await (await writer()).change(
        third,
        later(third),
        span: CalendarSpan.all,
      );
      expect(result.outcome, CalendarWriteOutcome.done);
      expect(result.version, 'm-2');
      expect(sent.map((r) => r.url.pathSegments.last), [
        'occ',
        'master',
        'master',
        'master',
      ]);
      expect(sent[1].url.queryParameters[r'$select'], 'originalStartTimeZone');
      expect(
        sent[2].headers['Prefer'],
        'outlook.timezone="India Standard Time"',
      );
      expect(sent.last.headers['If-Match'], 'W/"m-1"');
      expect(jsonDecode(sent.last.body), {
        'start': {
          'dateTime': '2026-12-08T10:00:00',
          'timeZone': 'India Standard Time',
        },
        'end': {
          'dateTime': '2026-12-08T10:30:00',
          'timeZone': 'India Standard Time',
        },
      });
    });

    test('all of a series never moves to another day in its own zone, nor '
        'without that zone', () async {
      // Monday 22:30 in New York, which is Tuesday in India.
      final third = mine(
        team,
        id: 'master',
        occurrenceId: 'occ',
        occurrence: DateTime.utc(2026, 12, 8, 3, 30),
      );
      answers.addAll([
        item('occ', 'v1'),
        {'originalStartTimeZone': 'Eastern Standard Time'},
        master(
          'Eastern Standard Time',
          '2026-12-07T22:30:00',
          utc: '2026-12-08T03:30:00',
        ),
      ]);
      final midnight = await (await writer()).change(
        third,
        later(third, by: const Duration(minutes: 90)),
        span: CalendarSpan.all,
      );
      expect(midnight.outcome, CalendarWriteOutcome.refused);
      expect(midnight.otherDay, isTrue);
      expect(midnight.zone, 'Eastern Standard Time');
      expect(sent.map((r) => r.method), ['GET', 'GET', 'GET']);

      sent.clear();
      answers.addAll([
        item('occ', 'v1'),
        {'originalStartTimeZone': 'Eastern Standard Time'},
        master('Elsewhere', '2026-12-07T22:30:00', utc: '2026-12-08T03:30:00'),
      ]);
      expect(
        (await (await writer()).change(
          third,
          later(third, by: const Duration(minutes: -60)),
          span: CalendarSpan.all,
        )).outcome,
        CalendarWriteOutcome.refused,
        reason: 'an answer not in the series\' zone is never written back',
      );
      expect(sent.map((r) => r.method), ['GET', 'GET', 'GET']);
    });

    test('deleting all of a series deletes the master', () async {
      final third = mine(
        team,
        id: 'master',
        occurrenceId: 'occ',
        occurrence: standup,
      );
      answers.addAll([
        item('occ', 'v1'),
        {'id': 'master', 'changeKey': 'm-1'},
        204,
      ]);
      expect(
        (await (await writer()).delete(third, span: CalendarSpan.all)).outcome,
        CalendarWriteOutcome.done,
      );
      expect(sent.last.method, 'DELETE');
      expect(sent.last.url.pathSegments.last, 'master');
      expect(sent.last.headers['If-Match'], 'W/"m-1"');
    });
  });

  group('this device', () {
    const channel = MethodChannel('kapynotes/calendar');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    late List<MethodCall> calls;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    void answering(Object? Function(MethodCall call) answer) {
      calls = [];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return answer(call);
      });
    }

    final phone = CalendarInfo(
      kind: CalendarKind.apple,
      accountId: deviceAccountId,
      id: 'c',
      name: 'Home',
    );

    test('a change names the event as read and what it becomes', () async {
      answering((_) => {'outcome': 'done', 'version': 'd2'});
      final writer = DeviceCalendarWriter(AppleCalendarChannel());
      expect(writer.guestNotice, CalendarGuestNotice.byCalendar);
      final event = mine(phone, id: 'ek1', occurrence: standup);
      final result = await writer.change(
        event,
        later(event),
        span: CalendarSpan.all,
      );
      expect(result.outcome, CalendarWriteOutcome.done);
      expect(result.version, 'd2');
      expect(calls.single.method, 'change');
      expect(calls.single.arguments, {
        'calendar': 'c',
        'id': 'ek1',
        'occurrenceId': null,
        'occurrenceMillis': standup.millisecondsSinceEpoch,
        'atMillis': standup.millisecondsSinceEpoch,
        'version': 'v1',
        'span': 'all',
        'title': 'Standup',
        'location': 'Room 2',
        'allDay': false,
        'startMillis': standup
            .add(const Duration(hours: 1))
            .millisecondsSinceEpoch,
        'endMillis': standup
            .add(const Duration(minutes: 90))
            .millisecondsSinceEpoch,
        'startDay': null,
        'endDay': null,
        'shiftMillis': const Duration(hours: 1).inMilliseconds,
        'lengthMillis': const Duration(minutes: 30).inMilliseconds,
      });
    });

    test('all day sends its dates; one that does not repeat is one', () async {
      answering((_) => {'outcome': 'done'});
      final day = DateTime.utc(2026, 12, 10);
      await DeviceCalendarWriter(AppleCalendarChannel()).change(
        mine(phone),
        CalendarChange(
          title: 'Off',
          start: day,
          end: day.add(const Duration(days: 2)),
          allDay: true,
        ),
        span: CalendarSpan.all,
      );
      final arguments = calls.single.arguments as Map;
      expect(arguments['span'], 'one');
      expect(arguments['startDay'], '2026-12-10');
      expect(arguments['endDay'], '2026-12-12');
    });

    test(
      'changed elsewhere comes back as the event the channel reads',
      () async {
        answering(
          (_) => {
            'outcome': 'changedElsewhere',
            'event': {
              'id': 'ek1',
              'calendar': 'c',
              'title': 'Moved',
              'start': '2026-12-10T05:00:00Z',
              'end': '2026-12-10T05:30:00Z',
              'version': 'd9',
            },
          },
        );
        final result = await DeviceCalendarWriter(
          AppleCalendarChannel(),
        ).delete(mine(phone, id: 'ek1'));
        expect(calls.single.method, 'delete');
        expect(result.outcome, CalendarWriteOutcome.changedElsewhere);
        expect(result.event!.title, 'Moved');
        expect(result.event!.version, 'd9');
      },
    );

    test('every outcome the native side says is read as it is', () async {
      for (final outcome in CalendarWriteOutcome.values) {
        answering((_) => {'outcome': outcome.name});
        expect(
          (await DeviceCalendarWriter(
            AndroidCalendarChannel(),
          ).delete(mine(phone))).outcome,
          outcome,
        );
      }
    });

    test('Android\'s moved occurrence is named by its own row', () async {
      answering((_) => {'outcome': 'done'});
      final android = CalendarInfo(
        kind: CalendarKind.android,
        accountId: deviceAccountId,
        id: '3',
        name: 'Work',
      );
      await DeviceCalendarWriter(AndroidCalendarChannel()).delete(
        mine(android, id: '41', occurrenceId: '42', occurrence: standup),
      );
      expect((calls.single.arguments as Map)['occurrenceId'], '42');
    });

    test(
      'an answer it can\'t read, a failure, or no native side is refused',
      () async {
        answering((_) => {'outcome': 'maybe'});
        expect(
          (await DeviceCalendarWriter(
            AppleCalendarChannel(),
          ).delete(mine(phone))).outcome,
          CalendarWriteOutcome.refused,
        );
        answering((_) => throw PlatformException(code: 'EKErrorDomain'));
        expect(
          (await DeviceCalendarWriter(
            AppleCalendarChannel(),
          ).delete(mine(phone))).outcome,
          CalendarWriteOutcome.refused,
        );
        messenger.setMockMethodCallHandler(channel, null);
        expect(
          (await DeviceCalendarWriter(
            AppleCalendarChannel(),
          ).delete(mine(phone))).outcome,
          CalendarWriteOutcome.refused,
        );
      },
    );

    test('locked or never read with a version asks nothing', () async {
      answering((_) => {'outcome': 'done'});
      final writer = DeviceCalendarWriter(AppleCalendarChannel());
      expect(
        (await writer.delete(
          mine(phone, lock: CalendarLock.subscribed),
        )).outcome,
        CalendarWriteOutcome.notAllowed,
      );
      expect(
        (await writer.delete(mine(phone, version: null))).outcome,
        CalendarWriteOutcome.refused,
      );
      expect(calls, isEmpty);
    });
  });
}
