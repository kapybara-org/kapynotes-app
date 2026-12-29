import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/meetings/call_sense.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';

const _spokenly = CallApp(
  pid: 1032,
  bundleId: 'app.spokenly',
  name: 'Spokenly',
);
const _siri = CallApp(pid: 872, bundleId: 'com.apple.CoreSpeech', name: '');
const _zoom = CallApp(pid: 501, bundleId: 'us.zoom.xos', name: 'zoom.us');
const _call = CallApp(pid: 640, bundleId: 'com.example.meet', name: 'Meet');
const _chromeMic = CallApp(
  pid: 710,
  bundleId: 'com.google.Chrome',
  name: 'Google Chrome',
);
const _chromeSound = CallApp(
  pid: 711,
  bundleId: 'com.google.Chrome',
  name: 'Google Chrome',
);

void main() {
  late CallSense sense;
  late List<String> said;

  void start({String own = '', Future<bool> Function()? callOnCalendar}) {
    sense = CallSense(ownBundleId: own, callOnCalendar: callOnCalendar);
    said = [];
    sense.calls.listen(
      (change) => said.add(switch (change) {
        CallStarted(:final app) => 'started ${app.pid}',
        CallEnded(:final app) => 'ended ${app.pid}',
        CallPlaying() => 'playing',
      }),
    );
  }

  void listen(CallApp app, {bool on = true}) =>
      sense.add(on ? CallStarted(app) : CallEnded(app));
  void play(CallApp app, {bool on = true, bool onItsMicrophoneOnly = false}) =>
      sense.add(
        CallPlaying(app, playing: on, onItsMicrophoneOnly: onItsMicrophoneOnly),
      );

  test('Spokenly dictating for half a minute is never a call', () {
    fakeAsync((time) {
      start();
      listen(_spokenly);
      time.elapse(const Duration(seconds: 30));
      listen(_spokenly, on: false);
      expect(said, isEmpty);
    });
  });

  test('Siri’s listener, on and off, is never a call, even while sound '
      'plays', () {
    fakeAsync((time) {
      start();
      for (var i = 0; i < 3; i++) {
        listen(_siri);
        play(_siri);
        time.elapse(const Duration(seconds: 40));
        play(_siri, on: false);
        listen(_siri, on: false);
        time.elapse(const Duration(seconds: 5));
      }
      expect(said, isEmpty);
    });
  });

  test('an app listening and playing for 3 s is a call, said once, until it '
      'lets go of the microphone', () {
    fakeAsync((time) {
      start();
      listen(_call);
      play(_call);
      time.elapse(const Duration(milliseconds: 2900));
      expect(said, isEmpty);
      time.elapse(const Duration(milliseconds: 100));
      expect(said, ['started 640']);
      play(_call, on: false);
      time.elapse(const Duration(minutes: 1));
      expect(said, ['started 640'], reason: 'nobody speaking for a minute');
      listen(_call, on: false);
      expect(said, ['started 640', 'ended 640']);
    });
  });

  test('half a second of microphone, then sound, is no call', () {
    fakeAsync((time) {
      start();
      listen(_call);
      time.elapse(const Duration(milliseconds: 500));
      listen(_call, on: false);
      play(_call);
      time.elapse(const Duration(seconds: 10));
      expect(said, isEmpty);
    });
  });

  test('a calling app counts on the microphone alone, with nobody speaking '
      'yet', () {
    fakeAsync((time) {
      start();
      listen(_zoom);
      time.elapse(const Duration(seconds: 3));
      expect(said, ['started 501']);
    });
  });

  test('so does one on Windows or Linux, named by its exe or binary', () {
    fakeAsync((time) {
      start();
      listen(const CallApp(pid: 900, bundleId: 'zoom.exe', name: 'Zoom'));
      listen(
        const CallApp(pid: 901, bundleId: 'teams-for-linux', name: 'Teams'),
      );
      listen(const CallApp(pid: 902, bundleId: 'notepad.exe', name: 'Notepad'));
      time.elapse(const Duration(seconds: 3));
      expect(said, ['started 900', 'started 901']);
    });
  });

  test('a call back on the microphone within 5 s is the same call, counted '
      'at once; later, it is judged again', () {
    fakeAsync((time) {
      start();
      listen(_call);
      play(_call);
      time.elapse(const Duration(seconds: 3));
      listen(_call, on: false);
      play(_call, on: false);
      time.elapse(const Duration(seconds: 4));
      listen(_call);
      expect(said, ['started 640', 'ended 640', 'started 640']);

      listen(_call, on: false);
      time.elapse(const Duration(seconds: 6));
      listen(_call);
      time.elapse(const Duration(seconds: 5));
      expect(said, hasLength(4), reason: 'listening alone, too late');
      play(_call);
      time.elapse(const Duration(seconds: 3));
      expect(said.last, 'started 640');
    });
  });

  test('a browser call: the helper that listens and the one that plays are '
      'one app', () {
    fakeAsync((time) {
      start();
      listen(_chromeMic);
      time.elapse(const Duration(seconds: 2));
      play(_chromeSound);
      time.elapse(const Duration(seconds: 2));
      expect(said, isEmpty);
      time.elapse(const Duration(seconds: 1));
      expect(said, ['started 710']);
      play(_chromeSound, on: false);
      listen(_chromeMic, on: false);
      expect(said, ['started 710', 'ended 710']);
    });
  });

  test('dictating into a headset, which shows the app playing on that '
      'headset only, is never a call', () {
    fakeAsync((time) {
      start();
      listen(_spokenly);
      play(_spokenly, onItsMicrophoneOnly: true);
      time.elapse(const Duration(seconds: 30));
      listen(_spokenly, on: false);
      play(_spokenly, on: false);
      expect(said, isEmpty);
    });
  });

  test('a call heard on speakers counts once its sound goes beyond the '
      'microphone, and stops counting as sound when it falls back to it', () {
    fakeAsync((time) {
      start();
      listen(_call);
      play(_call, onItsMicrophoneOnly: true);
      time.elapse(const Duration(seconds: 10));
      expect(said, isEmpty);
      play(_call);
      time.elapse(const Duration(milliseconds: 2900));
      expect(said, isEmpty, reason: '3 s of sound, from when it was heard');
      time.elapse(const Duration(milliseconds: 100));
      expect(said, ['started 640']);
      listen(_call, on: false);
      expect(said, ['started 640', 'ended 640']);

      time.elapse(const Duration(seconds: 10));
      listen(_call);
      play(_call);
      time.elapse(const Duration(seconds: 1));
      play(_call, onItsMicrophoneOnly: true);
      time.elapse(const Duration(seconds: 10));
      expect(
        said,
        hasLength(2),
        reason: 'its sound fell back to the microphone',
      );
    });
  });

  group('a browser on a headset, its sound on its microphone only', () {
    test('counts once it has held the microphone for 10 s', () {
      fakeAsync((time) {
        var asked = 0;
        start(
          callOnCalendar: () async {
            asked++;
            return false;
          },
        );
        listen(_chromeMic);
        play(_chromeMic, onItsMicrophoneOnly: true);
        time.elapse(const Duration(seconds: 5));
        expect(said, isEmpty, reason: 'a voice search is shorter');
        time.elapse(const Duration(milliseconds: 4900));
        expect(said, isEmpty);
        time.elapse(const Duration(milliseconds: 100));
        expect(said, ['started 710']);
        expect(asked, 1, reason: 'the calendar is read once');
        play(_chromeMic, on: false);
        listen(_chromeMic, on: false);
        expect(said, ['started 710', 'ended 710']);
      });
    });

    test('counts after 3 s while a meeting with a call link is on', () {
      fakeAsync((time) {
        start(callOnCalendar: () async => true);
        listen(_chromeMic);
        play(_chromeMic, onItsMicrophoneOnly: true);
        time.elapse(const Duration(milliseconds: 2900));
        expect(said, isEmpty);
        time.elapse(const Duration(milliseconds: 100));
        expect(said, ['started 710']);
      });
    });

    test('a calendar slower than 3 s still counts it at once when it says '
        'yes, and one that fails leaves the 10 s', () {
      fakeAsync((time) {
        start(
          callOnCalendar: () =>
              Future.delayed(const Duration(seconds: 4), () => true),
        );
        listen(_chromeMic);
        play(_chromeMic, onItsMicrophoneOnly: true);
        time.elapse(const Duration(milliseconds: 3900));
        expect(said, isEmpty);
        time.elapse(const Duration(milliseconds: 100));
        expect(said, ['started 710']);
        listen(_chromeMic, on: false);
        play(_chromeMic, on: false);

        start(callOnCalendar: () async => throw StateError('no calendar'));
        listen(_chromeMic);
        play(_chromeMic, onItsMicrophoneOnly: true);
        time.elapse(const Duration(milliseconds: 9900));
        expect(said, isEmpty);
        time.elapse(const Duration(milliseconds: 100));
        expect(said, ['started 710']);
      });
    });

    test('is no call while it only listens, however long', () {
      fakeAsync((time) {
        start(callOnCalendar: () async => true);
        listen(_chromeMic);
        time.elapse(const Duration(minutes: 1));
        expect(said, isEmpty);
      });
    });

    test('nor is any other app, with or without a meeting on', () {
      fakeAsync((time) {
        start(callOnCalendar: () async => true);
        listen(_call);
        play(_call, onItsMicrophoneOnly: true);
        time.elapse(const Duration(minutes: 1));
        expect(said, isEmpty);
      });
    });
  });

  test('Kapy Notes’ own listening is never a call', () {
    fakeAsync((time) {
      start(own: 'com.kapybara.kapynotes');
      const own = CallApp(
        pid: 9,
        bundleId: 'com.kapybara.kapynotes',
        name: 'Kapy Notes',
      );
      listen(own);
      play(own);
      time.elapse(const Duration(seconds: 30));
      expect(said, isEmpty);
    });
  });

  test('an app is named as a person knows it, never by an id', () {
    expect(callAppName(_zoom), 'zoom.us');
    expect(callAppName(_siri), isNull);
    expect(
      callAppName(
        const CallApp(
          pid: 1,
          bundleId: 'com.apple.CoreSpeech',
          name: 'com.apple.CoreSpeech',
        ),
      ),
      isNull,
    );
    expect(
      callAppName(const CallApp(pid: 1, bundleId: '', name: 'org.x.helper')),
      isNull,
    );
    expect(isSystemListener('com.apple.CoreSpeech'), isTrue);
    expect(isSystemListener('com.apple.FaceTime'), isFalse);
    expect(isSystemListener('com.apple.Safari'), isFalse);
  });
}
