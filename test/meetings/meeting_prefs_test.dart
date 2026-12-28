import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';

import '../calendar/calendar_fakes.dart';

void main() {
  late MemoryLocalStore store;
  late MeetingPrefs prefs;
  late int changes;

  setUp(() {
    store = MemoryLocalStore();
    prefs = MeetingPrefs(store);
    changes = 0;
    prefs.addListener(() => changes++);
  });

  test('the defaults are the ones the Settings board shows', () {
    expect(prefs.start, MeetingStart.ask);
    expect(prefs.place, MeetingPlace.topEdge);
    expect(prefs.calendarOnly, isFalse);
    expect(prefs.stopWhenCallEnds, isTrue);
    expect(prefs.offerChatLine, isFalse);
    expect(prefs.chatLine, meetingChatLineByDefault);
    expect(prefs.everyCallAsked, isFalse);
    expect(prefs.keepSound, const Duration(days: 30));
    expect(prefs.apps, isEmpty);
  });

  test('choices are kept, and a new MeetingPrefs reads them back', () {
    prefs
      ..start = MeetingStart.record
      ..place = MeetingPlace.corner
      ..calendarOnly = true
      ..stopWhenCallEnds = false
      ..offerChatLine = true
      ..everyCallAsked = true
      ..keepSound = null;
    final again = MeetingPrefs(store);
    expect(again.start, MeetingStart.record);
    expect(again.place, MeetingPlace.corner);
    expect(again.calendarOnly, isTrue);
    expect(again.stopWhenCallEnds, isFalse);
    expect(again.offerChatLine, isTrue);
    expect(again.everyCallAsked, isTrue);
    expect(again.keepSound, isNull);
    expect(changes, 7);
  });

  test('setting what is already chosen tells no one', () {
    prefs
      ..start = MeetingStart.ask
      ..place = MeetingPlace.topEdge
      ..stopWhenCallEnds = true
      ..keepSound = const Duration(days: 30)
      ..chatLine = meetingChatLineByDefault;
    expect(changes, 0);
  });

  test('a keep that isn\'t offered is refused', () {
    prefs.keepSound = const Duration(days: 12);
    expect(prefs.keepSound, const Duration(days: 30));
    expect(changes, 0);
  });

  test('what an older or broken store holds falls back to the defaults', () {
    store.data[MeetingPrefs.storeKey] = {
      'start': 'sometimes',
      'place': 3,
      'calendarOnly': 'yes',
      'keepDays': 12,
      'apps': {
        'us.zoom.xos': {'name': 'zoom.us'},
        'com.hnc.Discord': {'name': 'Discord', 'used': 5},
      },
      'meetings': 'none',
    };
    expect(prefs.start, MeetingStart.ask);
    expect(prefs.place, MeetingPlace.topEdge);
    expect(prefs.calendarOnly, isFalse);
    expect(prefs.keepSound, const Duration(days: 30));
    expect(prefs.apps.map((app) => app.id), ['com.hnc.Discord']);
    expect(prefs.meetingStart(['x']), isNull);
  });

  group('the chat line', () {
    test('is the person\'s own, on one line', () {
      prefs.chatLine = '  Recording\nfor   notes.  ';
      expect(prefs.chatLine, 'Recording for notes.');
    });

    test('blank or the default goes back to the default', () {
      prefs.chatLine = 'Mine';
      prefs.chatLine = '   ';
      expect(prefs.chatLine, meetingChatLineByDefault);
      prefs.chatLine = 'Mine';
      prefs.chatLine = meetingChatLineByDefault;
      expect(store.data[MeetingPrefs.storeKey], isNot(contains('chatLine')));
    });

    test('is cut at its longest', () {
      prefs.chatLine = 'a' * 400;
      expect(prefs.chatLine.length, meetingChatLineMax);
    });
  });

  group('apps', () {
    test('an app is on when first seen, the latest first', () {
      prefs
        ..sawApp('us.zoom.xos', 'zoom.us', DateTime(2026, 12, 20))
        ..sawApp(
          'com.microsoft.teams2',
          'Microsoft Teams',
          DateTime(2026, 12, 26),
        );
      expect(prefs.apps.map((app) => app.name), ['Microsoft Teams', 'zoom.us']);
      expect(prefs.apps.every((app) => app.on), isTrue);
    });

    test('seeing an app again moves it up and keeps its switch', () {
      prefs
        ..sawApp('com.tinyspeck.slackmacgap', 'Slack', DateTime(2026, 12, 1))
        ..setAppOn('com.tinyspeck.slackmacgap', false)
        ..sawApp('us.zoom.xos', 'zoom.us', DateTime(2026, 12, 2))
        ..sawApp('com.tinyspeck.slackmacgap', '', DateTime(2026, 12, 3));
      final slack = prefs.apps.first;
      expect(slack.id, 'com.tinyspeck.slackmacgap');
      expect(slack.name, 'Slack');
      expect(slack.on, isFalse);
      expect(slack.lastUsed, DateTime(2026, 12, 3));
    });

    test('an app with no id is not listed', () {
      prefs.sawApp('', 'Helper', DateTime(2026, 12, 3));
      expect(prefs.apps, isEmpty);
      expect(changes, 0);
    });

    test('the system’s listeners, and apps it gives no name, are never '
        'listed, even ones an earlier version kept', () {
      prefs
        ..sawApp('com.apple.CoreSpeech', '', DateTime(2026, 12, 27))
        ..sawApp('com.example.helper', 'com.example.helper', DateTime(2026))
        ..sawApp('com.apple.FaceTime', 'FaceTime', DateTime(2026, 12, 2));
      expect(prefs.apps.map((app) => app.name), ['FaceTime']);

      store.data[MeetingPrefs.storeKey] = {
        'apps': {
          'com.apple.CoreSpeech': {
            'name': 'com.apple.CoreSpeech',
            'used': DateTime(2026, 12, 27).millisecondsSinceEpoch,
          },
          'us.zoom.xos': {
            'name': 'zoom.us',
            'used': DateTime(2026, 12, 1).millisecondsSinceEpoch,
          },
        },
      };
      expect(MeetingPrefs(store).apps.map((app) => app.name), ['zoom.us']);
    });

    test('an app never seen can\'t be switched', () {
      prefs.setAppOn('us.zoom.xos', false);
      expect(prefs.app('us.zoom.xos'), isNull);
      expect(changes, 0);
    });

    test('past the most kept, the app used longest ago goes', () {
      for (var i = 0; i <= MeetingPrefs.appsMax; i++) {
        prefs.sawApp(
          'app.$i',
          'App $i',
          DateTime(2026, 1, 1).add(Duration(hours: i)),
        );
      }
      expect(prefs.apps, hasLength(MeetingPrefs.appsMax));
      expect(prefs.app('app.0'), isNull);
      expect(prefs.app('app.${MeetingPrefs.appsMax}'), isNotNull);
    });

    test('an app turned off is never the one let go', () {
      prefs
        ..sawApp('com.apple.Safari', 'Safari', DateTime(2025, 1, 1))
        ..setAppOn('com.apple.Safari', false);
      for (var i = 0; i <= MeetingPrefs.appsMax; i++) {
        prefs.sawApp(
          'app.$i',
          'App $i',
          DateTime(2026, 1, 1).add(Duration(hours: i)),
        );
      }
      expect(prefs.apps, hasLength(MeetingPrefs.appsMax));
      expect(prefs.app('com.apple.Safari')?.on, isFalse);
    });
  });

  group('a meeting\'s own choice', () {
    const series = 'google\u0000sam@rivera.studio\u0000weekly-sync';

    test('is found by any of its keys and cleared with null', () {
      prefs.setMeetingStart([series], MeetingStart.record);
      expect(prefs.meetingStart(['other', series]), MeetingStart.record);
      prefs.setMeetingStart([series], null);
      expect(prefs.meetingStart([series]), isNull);
    });

    test('names no calendar or email in the store', () {
      prefs.setMeetingStart([series], MeetingStart.never);
      final kept = '${store.data[MeetingPrefs.storeKey]}';
      expect(kept, isNot(contains('sam@rivera.studio')));
      expect(kept, isNot(contains('weekly-sync')));
    });

    test('past the most kept, the oldest choice goes', () {
      final start = DateTime(2026, 1, 1);
      for (var i = 0; i <= MeetingPrefs.meetingsMax; i++) {
        prefs.setMeetingStart(
          ['m$i'],
          MeetingStart.record,
          at: start.add(Duration(minutes: i)),
        );
      }
      expect(prefs.meetingStart(['m0']), isNull);
      expect(prefs.meetingStart(['m1']), MeetingStart.record);
      expect(
        prefs.meetingStart(['m${MeetingPrefs.meetingsMax}']),
        MeetingStart.record,
      );
    });
  });
}
