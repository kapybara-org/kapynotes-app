import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/android_calendar.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/core/permissions.dart';

/// What PhoneCalendar.kt sends, read in Dart: Instances with their
/// attendees, and calendars under their accounts. All-day dates must come
/// out the same in any zone, so this file runs under TZ east and west of UTC
/// too (see all_day_test.dart).
void main() {
  final standup = DateTime.utc(2026, 12, 10, 4);

  Map<String, Object?> instance([Map<String, Object?> more = const {}]) => {
    'id': '41',
    'calendar': '3',
    'begin': standup.millisecondsSinceEpoch,
    'end': standup.add(const Duration(minutes: 15)).millisecondsSinceEpoch,
    'allDay': false,
    'title': 'Standup',
    'repeats': false,
    'owner': 'sam@rivera.studio',
    'attendees': const <Object?>[],
    ...more,
  };

  group('calendars', () {
    test('a Google calendar is filed under its address, a local one under '
        'the phone, and Android\'s own shown choice is where it starts', () {
      final google = androidCalendarInfo({
        'id': '3',
        'name': 'Work',
        'color': '#6D88BE',
        'account': 'sam@rivera.studio',
        'accountType': 'com.google',
        'visible': true,
      })!;
      expect(google.kind, CalendarKind.android);
      expect(google.accountId, deviceAccountId);
      expect(google.key, 'android:$deviceAccountId:3');
      expect(google.group, 'sam@rivera.studio');
      expect(google.color, const Color(0xFF6D88BE));
      expect(google.shownByDefault, isTrue);

      final local = androidCalendarInfo({
        'id': '9',
        'name': 'Gym',
        'account': 'Phone',
        'accountType': 'LOCAL',
        'visible': false,
      })!;
      expect(local.group, androidLocalGroup);
      expect(local.shownByDefault, isFalse);
      expect(local.color, isNull);
    });

    test('a calendar with no id is left out, and one with no name is '
        '"Calendar"', () {
      expect(androidCalendarInfo({'name': 'x'}), isNull);
      expect(androidCalendarInfo({'id': ''}), isNull);
      expect(androidCalendarInfo({'id': 4})!.name, 'Calendar');
    });
  });

  group('instances', () {
    test('a room booked for the meeting is marked as one', () {
      final event = androidEvent(
        instance({
          'attendees': [
            {'name': 'Arjun Mehta', 'email': 'arjun@x.com', 'type': 1},
            {'name': 'Room 2', 'email': 'room2@x.com', 'type': 3},
          ],
        }),
      )!;
      expect([for (final p in event.attendees) p.room], [false, true]);
    });

    test('a timed meeting keeps its instants, place, call and people', () {
      final event = androidEvent(
        instance({
          'location': 'Room 2',
          'description': 'Join: https://meet.google.com/abc-defg-hij',
          'selfStatus': 1,
          'organizer': 'arjun@rivera.studio',
          'attendees': [
            {
              'name': 'Arjun Mehta',
              'email': 'arjun@rivera.studio',
              'status': 1,
              'relationship': 2,
            },
            {
              'name': 'Sam',
              'email': 'SAM@rivera.studio',
              'status': 1,
              'relationship': 1,
            },
            {'name': 'Nadia Khan', 'email': 'nadia@x.com', 'status': 4},
            {'email': 'raj@x.com', 'status': 2},
          ],
        }),
      )!;
      expect(event.kind, CalendarKind.android);
      expect(event.calendarKey, 'android:$deviceAccountId:3');
      expect(event.start, standup);
      expect(event.start.isUtc, isTrue);
      expect(event.end, standup.add(const Duration(minutes: 15)));
      expect(event.allDay, isFalse);
      expect(event.occurrence, isNull);
      expect(event.location, 'Room 2');
      expect(
        event.videoLink.toString(),
        'https://meet.google.com/abc-defg-hij',
      );
      expect(event.organizer!.name, 'Arjun Mehta');
      expect(event.organizer!.response, CalendarResponse.organizer);
      expect(event.organizer!.self, isFalse);
      expect(
        [for (final a in event.attendees) a.email],
        ['SAM@rivera.studio', 'nadia@x.com', 'raj@x.com'],
      );
      expect([for (final a in event.attendees) a.self], [true, false, false]);
      expect(
        [for (final a in event.attendees) a.response],
        [
          CalendarResponse.accepted,
          CalendarResponse.tentative,
          CalendarResponse.declined,
        ],
      );
      expect(event.response, CalendarResponse.accepted);
      expect(event.cancelled, isFalse);
    });

    test('the person\'s own answer: declined, tentative, invited, and '
        'organizer when the calendar is theirs', () {
      CalendarResponse answer(Map<String, Object?> more) =>
          androidEvent(instance(more))!.response;
      expect(answer({'selfStatus': 2}), CalendarResponse.declined);
      expect(answer({'selfStatus': 4}), CalendarResponse.tentative);
      expect(answer({'selfStatus': 3}), CalendarResponse.none);
      expect(answer({'selfStatus': null}), CalendarResponse.none);
      expect(
        answer({'organizer': 'Sam@Rivera.Studio', 'selfStatus': 1}),
        CalendarResponse.organizer,
      );
    });

    test('with no organizer among the attendees, ORGANIZER names one', () {
      final event = androidEvent(instance({'organizer': 'ana@x.com'}))!;
      expect(event.organizer!.email, 'ana@x.com');
      expect(event.organizer!.response, CalendarResponse.organizer);
    });

    test('a cancelled meeting says so', () {
      expect(androidEvent(instance({'status': 2}))!.cancelled, isTrue);
      expect(androidEvent(instance({'status': 1}))!.cancelled, isFalse);
    });

    test('repeats: each occurrence keeps the series\' id and is named by its '
        'start; a moved one by the start it replaced', () {
      final first = androidEvent(instance({'repeats': true}))!;
      final next = androidEvent(
        instance({
          'repeats': true,
          'begin': standup.add(const Duration(days: 1)).millisecondsSinceEpoch,
          'end': standup
              .add(const Duration(days: 1, minutes: 15))
              .millisecondsSinceEpoch,
        }),
      )!;
      expect(first.eventId, '41');
      expect(next.eventId, '41');
      expect(first.occurrence, standup);
      expect(next.occurrence, standup.add(const Duration(days: 1)));
      expect(first.key, isNot(next.key));

      final moved = androidEvent(
        instance({
          'id': '77',
          'originalId': '41',
          'originalBegin': standup
              .add(const Duration(days: 2))
              .millisecondsSinceEpoch,
          'begin': standup
              .add(const Duration(days: 2, hours: 1))
              .millisecondsSinceEpoch,
          'end': standup
              .add(const Duration(days: 2, hours: 1, minutes: 15))
              .millisecondsSinceEpoch,
        }),
      )!;
      expect(moved.eventId, '41');
      expect(moved.occurrence, standup.add(const Duration(days: 2)));
      expect(moved.start, standup.add(const Duration(days: 2, hours: 1)));
    });

    test('all day: midnight UTC of its dates, the end exclusive, with no '
        'time zone conversion', () {
      final christmas = DateTime.utc(2026, 12, 25);
      final event = androidEvent(
        instance({
          'allDay': true,
          'begin': christmas.millisecondsSinceEpoch,
          'end': DateTime.utc(2026, 12, 26).millisecondsSinceEpoch,
        }),
      )!;
      expect(event.allDay, isTrue);
      expect((event.start, event.end), (christmas, DateTime.utc(2026, 12, 26)));
      expect(event.start.isUtc, isTrue);
      expect(
        event.overlaps(DateTime(2026, 12, 25), DateTime(2026, 12, 26)),
        isTrue,
      );
      expect(
        event.overlaps(DateTime(2026, 12, 26), DateTime(2026, 12, 27)),
        isFalse,
      );

      final noEnd = androidEvent(
        instance({
          'allDay': 1,
          'begin': christmas.millisecondsSinceEpoch,
          'end': christmas.millisecondsSinceEpoch,
        }),
      )!;
      expect(noEnd.end, DateTime.utc(2026, 12, 26));
    });

    test('an instance missing its id, calendar or start is left out', () {
      expect(androidEvent(instance({'id': null})), isNull);
      expect(androidEvent(instance({'calendar': null})), isNull);
      expect(androidEvent(instance({'begin': null})), isNull);
      expect(androidEvent(instance({'begin': 'soon'})), isNull);
    });

    test('a title of nothing is blank, and an end before the start is the '
        'start', () {
      final event = androidEvent(
        instance({
          'title': '  ',
          'end': standup
              .subtract(const Duration(hours: 1))
              .millisecondsSinceEpoch,
        }),
      )!;
      expect(event.title, '');
      expect(event.end, event.start);
    });
  });

  group('the channel', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('kapynotes/calendar');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    tearDown(() => messenger.setMockMethodCallHandler(channel, null));

    test('asks with the window in milliseconds as well, and reads what '
        'comes back', () async {
      final calls = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'status' => 'denied',
          'request' => 'allowed',
          'calendars' => [
            {'id': '3', 'name': 'Work', 'account': 'a@b.c'},
            {'name': 'no id'},
          ],
          'events' => [instance(), <String, Object?>{}],
          _ => null,
        };
      });
      final calendar = AndroidCalendarChannel();
      expect(calendar.kind, CalendarKind.android);
      expect(await calendar.status(), PermissionState.denied);
      expect(await calendar.request(), PermissionState.allowed);
      expect((await calendar.calendars()).single.name, 'Work');
      final window = CalendarWindow(
        DateTime.utc(2026, 12, 3),
        DateTime.utc(2027, 1, 21),
      );
      final events = await calendar.events(['3'], window);
      expect(events.single.title, 'Standup');
      final asked = calls.last.arguments as Map;
      expect(asked['calendars'], ['3']);
      expect(asked['startMillis'], window.start.millisecondsSinceEpoch);
      expect(asked['endMillis'], window.end.millisecondsSinceEpoch);
      expect(await calendar.events(const [], window), isEmpty);
    });

    test('changing events is asked for apart from reading them', () async {
      final asked = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        asked.add(call.method);
        return switch (call.method) {
          'status' => 'allowed',
          'writeStatus' => 'notAsked',
          'requestWrite' => 'denied',
          _ => null,
        };
      });
      final calendar = AndroidCalendarChannel();
      expect(await calendar.writeStatus(), PermissionState.notAsked);
      expect(await calendar.requestWrite(), PermissionState.denied);
      expect(asked, ['writeStatus', 'requestWrite']);
    });

    test('a build without the channel reads restricted and nothing', () async {
      final calendar = AndroidCalendarChannel();
      expect(await calendar.status(), PermissionState.restricted);
      expect(await calendar.calendars(), isEmpty);
    });

    test(
      'a change Android reports reaches the watcher until unwatched',
      () async {
        messenger.setMockMethodCallHandler(channel, (call) async => null);
        final calendar = AndroidCalendarChannel();
        var changes = 0;
        await calendar.watch(() => changes++);
        Future<void> changed() => messenger.handlePlatformMessage(
          channel.name,
          channel.codec.encodeMethodCall(const MethodCall('changed')),
          (_) {},
        );
        await changed();
        expect(changes, 1);
        await calendar.unwatch();
        await changed();
        expect(changes, 1);
      },
    );
  });
}
