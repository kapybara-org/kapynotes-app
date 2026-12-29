import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';
import 'package:kapy_notes/meetings/meeting_rules.dart';

import '../calendar/calendar_fakes.dart';

const _zoom = CallApp(pid: 501, bundleId: 'us.zoom.xos', name: 'zoom.us');
const _chrome = CallApp(
  pid: 777,
  bundleId: 'com.google.Chrome',
  name: 'Google Chrome',
);
const _unnamed = CallApp(pid: 900, bundleId: '', name: '');

final _now = DateTime.utc(2026, 12, 28, 10, 2);
final _work = calendar(googleAccount(), 'sam@rivera.studio', 'Work');

CalendarEvent _meeting(
  String id,
  DateTime start, {
  Duration length = const Duration(minutes: 30),
  bool allDay = false,
  CalendarResponse response = CalendarResponse.accepted,
  bool cancelled = false,
  Uri? link,
  DateTime? occurrence,
  List<CalendarEvent> copies = const [],
}) {
  final one = event(
    _work,
    id,
    start,
    length: length,
    allDay: allDay,
    response: response,
    cancelled: cancelled,
  );
  return CalendarEvent(
    kind: one.kind,
    accountId: one.accountId,
    calendarId: one.calendarId,
    eventId: one.eventId,
    occurrence: occurrence,
    title: one.title,
    start: one.start,
    end: one.end,
    allDay: allDay,
    response: response,
    cancelled: cancelled,
    videoLink: link,
    copies: copies,
  );
}

void main() {
  late MeetingPrefs prefs;

  setUp(() => prefs = MeetingPrefs(MemoryLocalStore()));

  group('meetingOn', () {
    test('a meeting is on from five minutes before its start to its end', () {
      final sync = _meeting('sync', DateTime.utc(2026, 12, 28, 10));
      expect(meetingOn([sync], DateTime.utc(2026, 12, 28, 9, 54)), isNull);
      expect(meetingOn([sync], DateTime.utc(2026, 12, 28, 9, 55)), sync);
      expect(meetingOn([sync], DateTime.utc(2026, 12, 28, 10, 29)), sync);
      expect(meetingOn([sync], DateTime.utc(2026, 12, 28, 10, 30)), isNull);
    });

    test('all-day, cancelled and declined meetings are never on', () {
      final start = DateTime.utc(2026, 12, 28);
      expect(
        meetingOn([
          _meeting(
            'holiday',
            start,
            length: const Duration(days: 1),
            allDay: true,
          ),
          _meeting('gone', _now, cancelled: true),
          _meeting('no', _now, response: CalendarResponse.declined),
        ], _now),
        isNull,
      );
    });

    test(
      'of two, the one with a call link, then the one that started last',
      () {
        final early = _meeting(
          'early',
          DateTime.utc(2026, 12, 28, 9, 30),
          length: const Duration(hours: 1),
        );
        final late = _meeting('late', DateTime.utc(2026, 12, 28, 10));
        final linked = _meeting(
          'linked',
          DateTime.utc(2026, 12, 28, 9),
          length: const Duration(hours: 2),
          link: Uri.parse('https://meet.example/abc'),
        );
        expect(meetingOn([early, late], _now), late);
        expect(meetingOn([late, linked, early], _now), linked);
      },
    );
  });

  group('meetingStartFor', () {
    final sync = _meeting('sync', DateTime.utc(2026, 12, 28, 10));

    test('a call app follows the person\'s choice, meeting or not', () {
      expect(meetingStartFor(_zoom, prefs), MeetingStart.ask);
      prefs.start = MeetingStart.record;
      expect(meetingStartFor(_zoom, prefs), MeetingStart.record);
      prefs.start = MeetingStart.never;
      expect(meetingStartFor(_zoom, prefs, meeting: sync), MeetingStart.never);
    });

    test('an app turned off never counts', () {
      prefs
        ..sawApp(_zoom.bundleId, _zoom.name, _now)
        ..setAppOn(_zoom.bundleId, false);
      expect(meetingStartFor(_zoom, prefs, meeting: sync), isNull);
    });

    test('a browser, or an app with no name, counts only during a meeting', () {
      expect(meetingStartFor(_chrome, prefs), isNull);
      expect(meetingStartFor(_unnamed, prefs), isNull);
      expect(meetingStartFor(_chrome, prefs, meeting: sync), MeetingStart.ask);
      expect(meetingStartFor(_unnamed, prefs, meeting: sync), MeetingStart.ask);
    });

    test('a browser on Windows, named by its exe, counts only during a '
        'meeting while a calendar is connected, and without one when none '
        'is; a call app there counts without one', () {
      const edge = CallApp(pid: 4120, bundleId: 'msedge.exe', name: 'Edge');
      const teams = CallApp(
        pid: 5230,
        bundleId: 'ms-teams.exe',
        name: 'Microsoft Teams',
      );
      expect(meetingStartFor(edge, prefs), isNull);
      expect(meetingStartFor(edge, prefs, meeting: sync), MeetingStart.ask);
      expect(
        meetingStartFor(edge, prefs, calendarConnected: false),
        MeetingStart.ask,
      );
      expect(meetingStartFor(teams, prefs), MeetingStart.ask);
    });

    test('a browser on Linux, named by its program, counts only during a '
        'meeting while a calendar is connected, and without one when none '
        'is; a call app there counts without one', () {
      const chrome = CallApp(pid: 4120, bundleId: 'chrome', name: 'Chrome');
      const firefox = CallApp(pid: 4121, bundleId: 'firefox', name: 'Firefox');
      const zoom = CallApp(
        pid: 5230,
        bundleId: 'zoom',
        name: 'ZOOM VoiceEngine',
      );
      for (final browser in [chrome, firefox]) {
        expect(meetingStartFor(browser, prefs), isNull);
        expect(
          meetingStartFor(browser, prefs, meeting: sync),
          MeetingStart.ask,
        );
        expect(
          meetingStartFor(browser, prefs, calendarConnected: false),
          MeetingStart.ask,
        );
      }
      expect(meetingStartFor(zoom, prefs), MeetingStart.ask);
    });

    test('with no calendar connected, a browser counts without a meeting; '
        'an app with no name still doesn\'t', () {
      expect(
        meetingStartFor(_chrome, prefs, calendarConnected: false),
        MeetingStart.ask,
      );
      expect(
        meetingStartFor(_unnamed, prefs, calendarConnected: false),
        isNull,
      );
      prefs.calendarOnly = true;
      expect(meetingStartFor(_chrome, prefs, calendarConnected: false), isNull);
    });

    test('a browser turned off never counts, calendar or not', () {
      prefs
        ..sawApp(_chrome.bundleId, _chrome.name, _now)
        ..setAppOn(_chrome.bundleId, false);
      expect(meetingStartFor(_chrome, prefs, calendarConnected: false), isNull);
      expect(meetingStartFor(_chrome, prefs, meeting: sync), isNull);
    });

    test('calendar meetings only: no meeting, no call', () {
      prefs.calendarOnly = true;
      expect(meetingStartFor(_zoom, prefs), isNull);
      expect(meetingStartFor(_zoom, prefs, meeting: sync), MeetingStart.ask);
    });

    test('a meeting\'s own choice wins, for every occurrence of a series', () {
      final monday = _meeting(
        'weekly',
        DateTime.utc(2026, 12, 21, 10),
        occurrence: DateTime.utc(2026, 12, 21, 10),
      );
      final today = _meeting(
        'weekly',
        DateTime.utc(2026, 12, 28, 10),
        occurrence: DateTime.utc(2026, 12, 28, 10),
      );
      prefs.setMeetingStart(meetingSeriesKeys(monday), MeetingStart.record);
      expect(
        meetingStartFor(_zoom, prefs, meeting: today),
        MeetingStart.record,
      );
      prefs.start = MeetingStart.record;
      prefs.setMeetingStart(meetingSeriesKeys(monday), MeetingStart.never);
      expect(
        meetingStartFor(_chrome, prefs, meeting: today),
        MeetingStart.never,
      );
    });

    test('a choice made on a copy in another calendar counts', () {
      final copy = _meeting('copy-id', DateTime.utc(2026, 12, 28, 10));
      final withCopy = _meeting(
        'sync',
        DateTime.utc(2026, 12, 28, 10),
        copies: [copy],
      );
      prefs.setMeetingStart(meetingSeriesKeys(copy), MeetingStart.record);
      expect(
        meetingStartFor(_zoom, prefs, meeting: withCopy),
        MeetingStart.record,
      );
    });
  });

  group('meetingRule', () {
    test('notes the app, reads the calendar around now, and decides', () async {
      final sync = _meeting('sync', DateTime.utc(2026, 12, 28, 10));
      final windows = <(DateTime, DateTime)>[];
      final rule = meetingRule(
        prefs,
        readMeetings: (from, to) async {
          windows.add((from, to));
          return [sync];
        },
      );
      final start = await withClock(Clock.fixed(_now), () => rule(_chrome));
      expect(start, MeetingStart.ask);
      expect(prefs.app(_chrome.bundleId)?.name, 'Google Chrome');
      expect(
        prefs.app(_chrome.bundleId)!.lastUsed.isAtSameMomentAs(_now),
        isTrue,
      );
      final (from, to) = windows.single;
      expect(from.isBefore(_now) && to.isAfter(_now), isTrue);
    });

    test('a calendar that can\'t be read is no meeting', () async {
      final rule = meetingRule(
        prefs,
        readMeetings: (_, _) async => throw StateError('offline'),
      );
      expect(await withClock(Clock.fixed(_now), () => rule(_chrome)), isNull);
      expect(
        await withClock(Clock.fixed(_now), () => rule(_zoom)),
        MeetingStart.ask,
      );
    });

    test('with no calendar connected, a browser counts; with one, only '
        'during a meeting', () async {
      var connected = false;
      final rule = meetingRule(
        prefs,
        readMeetings: (_, _) async => [],
        calendarConnected: () async => connected,
      );
      expect(
        await withClock(Clock.fixed(_now), () => rule(_chrome)),
        MeetingStart.ask,
      );
      connected = true;
      expect(await withClock(Clock.fixed(_now), () => rule(_chrome)), isNull);
    });

    test(
      'a calendar that can\'t be told connected counts as connected',
      () async {
        final rule = meetingRule(
          prefs,
          readMeetings: (_, _) async => [],
          calendarConnected: () async => throw StateError('keychain'),
        );
        expect(await withClock(Clock.fixed(_now), () => rule(_chrome)), isNull);
      },
    );

    test('a calendar that fails in any way is no meeting', () async {
      final rule = meetingRule(
        prefs,
        readMeetings: (_, _) async => throw const FormatException('garbled'),
      );
      expect(await withClock(Clock.fixed(_now), () => rule(_chrome)), isNull);
    });
  });
}
