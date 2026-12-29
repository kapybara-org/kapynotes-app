// Which apps on a real Mac count as calls (KAP-1009): the real call watcher
// (macos/Runner/CallWatcher.swift) under the real recorder and its rules,
// with stand-in apps in place of calls.
//
// Runs only on a macOS runner, named, after tool/ci/mac_microphone.sh and
// tool/ci/meeting_calls/setup.sh (mac.yml does both when it's named):
//
//   gh workflow run mac.yml --ref <branch> \
//     -f tests=integration_test/meeting_calls_test.dart
//
// A second test asks "Still in the meeting?" after a quiet stretch, judged
// by the system's sound classifier: the voice the runner's microphone plays
// counts, and a stand-in's tone, however loud, doesn't. It runs on short
// times, not 10 and 2 minutes.
//
// The stand-ins are a listener, which holds the microphone and plays
// nothing, and two calls, which hold it and play. The app is sandboxed and
// can't start them, so setup.sh's driver does, as asked over loopback.
//
// The microphone, BlackHole, is a speaker too, as a headset or AirPods are,
// and macOS shows an app that only listens on such a device as playing on
// it. The calls play on another device, as a Mac's speakers are: setup.sh
// makes that the output. A stand-in browser plays on the microphone's own
// device, as a browser's call on a headset does, from a helper inside it
// that the system lists as no app of its own, as Chrome's is; it is asked
// about, under the browser's name, only after 10 s.
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/meetings/platform_meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_recorder.dart';

import 'offline_binding.dart';

const _listener = 'Stand-in Listener';
const _callA = 'Stand-in Call A';
const _callB = 'Stand-in Call B';
const _browser = 'Stand-in Browser';

void main() {
  offlineBinding();

  Future<void> stand(String verb, String who) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.get('127.0.0.1', 47392, '/$verb/$who');
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      await response.drain<void>();
      expect(response.statusCode, 200, reason: '$verb $who');
    } finally {
      client.close();
    }
  }

  /// What the driver saw, printed when a step doesn't happen.
  Future<void> dump() async {
    final client = HttpClient();
    try {
      final request = await client.get('127.0.0.1', 47392, '/log');
      final response = await request.close().timeout(
        const Duration(seconds: 90),
      );
      final text = await response
          .transform(const SystemEncoding().decoder)
          .join();
      for (final line in text.split('\n')) {
        debugPrint('driver: $line');
      }
      // Each stand-in's own count of the microphone buffers it got tells a
      // stand-in that never had the microphone from a watcher that missed it.
      for (final section in text.split('== ').skip(1)) {
        final name = section.split('\n').first;
        if (!name.endsWith('.out')) continue;
        final counts = RegExp(
          r'microphone buffers so far: (\d+)',
        ).allMatches(section).map((m) => int.parse(m.group(1)!));
        final most = counts.isEmpty ? 0 : counts.reduce(math.max);
        debugPrint(
          most > 0
              ? 'VERDICT $name: the stand-in had the microphone ($most buffers)'
              : 'VERDICT $name: the stand-in never got the microphone',
        );
      }
    } catch (error) {
      debugPrint('driver: no log ($error)');
    } finally {
      client.close();
    }
  }

  testWidgets(
    'a listener is never asked about, a call is, a second call is not lost, '
    'and the recording ends with its call while the listener stays on',
    (tester) async {
      final started = DateTime.now();
      String at() =>
          '${(DateTime.now().difference(started).inMilliseconds / 1000).toStringAsFixed(1)} s';
      final temp = await Directory.systemTemp.createTemp('kapy-meeting-calls');
      final audio = PlatformMeetingAudio();
      final heard = <String>[];
      final reports = audio.calls.listen((change) {
        final line = switch (change) {
          CallStarted(:final app) => 'listens ${app.name} (${app.bundleId})',
          CallEnded(:final app) => 'lets go ${app.name}',
          CallPlaying(:final app, :final playing, :final onItsMicrophoneOnly) =>
            '${playing ? 'plays' : 'stops playing'} ${app.name}'
                '${playing && onItsMicrophoneOnly ? ' on its microphone only' : ''}',
        };
        heard.add(line);
        debugPrint('${at()} the Mac says: $line');
      });
      final recorder = MeetingRecorder(audio: audio, folders: () async => temp);
      final states = <MeetingRecorderState>[];
      recorder.addListener(() {
        final state = recorder.value;
        states.add(state);
        debugPrint(
          '${at()} recorder: ${switch (state) {
            Asked(:final call) => 'asks about ${call.name}',
            Recording(:final call) => 'records ${call?.name}',
            Ended(:final reason) => 'ended, ${reason.name}',
            _ => state.runtimeType.toString(),
          }}',
        );
      });
      addTearDown(() async {
        for (final who in ['listener', 'a', 'b']) {
          await stand('stop', who);
        }
        await reports.cancel();
        if (recorder.value is InProgress) await recorder.stop();
        recorder.dispose();
        await temp.delete(recursive: true);
      });

      Future<void> until(
        bool Function() done,
        String what, {
        Duration within = const Duration(seconds: 20),
      }) async {
        final end = DateTime.now().add(within);
        while (!done()) {
          if (DateTime.now().isAfter(end)) {
            await dump();
            fail('no $what within ${within.inSeconds} s; heard: $heard');
          }
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }

      bool asked(String name) => switch (recorder.value) {
        Asked(:final call) => call.name == name,
        _ => false,
      };
      bool everAsked(String name) =>
          states.any((s) => s is Asked && s.call.name == name);

      await recorder.init();

      // 1. An app that only listens is never asked about.
      await stand('open', 'listener');
      await until(
        () =>
            heard.contains('listens $_listener (com.example.kapy292.listener)'),
        'listener on the microphone',
      );
      await Future<void>.delayed(const Duration(seconds: 8));
      expect(heard, isNot(contains('plays $_listener')));
      expect(recorder.value, isA<NotRecording>());
      debugPrint(
        '${at()} PASS the listener alone was never asked about'
        '${heard.contains('plays $_listener on its microphone only') ? ', though the Mac showed it playing on its microphone' : ''}',
      );

      // 2. One that listens and plays is.
      await stand('open', 'a');
      await until(() => asked(_callA), 'ask about $_callA');
      expect(heard, contains('plays $_callA'));
      debugPrint('${at()} PASS $_callA was asked about, by name');

      // 3. A second call during that ask isn't lost.
      await stand('open', 'b');
      await until(() => heard.contains('plays $_callB'), '$_callB playing');
      await Future<void>.delayed(const Duration(seconds: 5));
      expect(asked(_callA), isTrue, reason: 'the first ask stays');
      recorder.decline();
      expect(asked(_callB), isTrue, reason: 'the second call is asked next');
      debugPrint(
        '${at()} PASS $_callB was asked about once $_callA was declined',
      );

      // 4. The recording ends with its call while the listener stays on.
      await recorder.record().timeout(
        const Duration(seconds: 20),
        onTimeout: () async {
          await dump();
          fail('the recording didn\'t start within 20 s');
        },
      );
      expect(recorder.value, isA<Recording>());
      expect((recorder.value as Recording).call?.name, _callB);
      await Future<void>.delayed(const Duration(seconds: 3));
      await stand('stop', 'b');
      final stopped = DateTime.now();
      await until(
        () => recorder.value is Ended,
        'end of the recording',
        within: const Duration(seconds: 15),
      );
      final took = DateTime.now().difference(stopped);
      expect((recorder.value as Ended).reason, EndReason.callEnded);
      expect(heard, isNot(contains('lets go $_listener')));
      debugPrint(
        '${at()} PASS the recording ended ${took.inMilliseconds} ms after $_callB quit, the listener still on',
      );
      expect(took, lessThan(const Duration(seconds: 8)));

      expect(everAsked(_listener), isFalse);
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );

  testWidgets('a browser playing on its microphone\'s own device, as on a '
      'headset, is not asked about at 5 s but is after 10 s', (tester) async {
    final started = DateTime.now();
    String at() =>
        '${(DateTime.now().difference(started).inMilliseconds / 1000).toStringAsFixed(1)} s';
    final temp = await Directory.systemTemp.createTemp('kapy-meeting-browser');
    final audio = PlatformMeetingAudio();
    final heard = <String>[];
    final reports = audio.calls.listen((change) {
      final line = switch (change) {
        CallStarted(:final app) => 'listens ${app.name} (${app.bundleId})',
        CallEnded(:final app) => 'lets go ${app.name}',
        CallPlaying(:final app, :final playing, :final onItsMicrophoneOnly) =>
          '${playing ? 'plays' : 'stops playing'} ${app.name}'
              '${playing && onItsMicrophoneOnly ? ' on its microphone only' : ''}',
      };
      heard.add(line);
      debugPrint('${at()} the Mac says: $line');
    });
    final recorder = MeetingRecorder(audio: audio, folders: () async => temp);
    addTearDown(() async {
      await stand('stop', 'browser');
      await reports.cancel();
      if (recorder.value is InProgress) await recorder.stop();
      recorder.dispose();
      await temp.delete(recursive: true);
    });
    await recorder.init();

    await stand('open', 'browser');
    final end = DateTime.now().add(const Duration(seconds: 20));
    while (!heard.contains('listens $_browser (com.vivaldi.Vivaldi)')) {
      if (DateTime.now().isAfter(end)) {
        await dump();
        fail('no $_browser on the microphone within 20 s; heard: $heard');
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final listening = DateTime.now();
    await Future<void>.delayed(const Duration(seconds: 5));
    expect(heard, contains('plays $_browser on its microphone only'));
    expect(recorder.value, isA<NotRecording>(), reason: 'asked within 5 s');
    debugPrint(
      '${at()} PASS not asked 5 s after $_browser took the microphone',
    );
    while (recorder.value is! Asked) {
      if (DateTime.now().difference(listening) > const Duration(seconds: 15)) {
        await dump();
        fail('$_browser not asked about within 15 s; heard: $heard');
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final after = DateTime.now().difference(listening);
    expect((recorder.value as Asked).call.name, _browser);
    expect(after, greaterThanOrEqualTo(const Duration(seconds: 9)));
    debugPrint(
      '${at()} PASS $_browser asked about ${after.inMilliseconds} ms after it took the microphone',
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('voices are told apart from a tone; with nobody heard it asks Still in '
      'the meeting?, then stops by itself and keeps it', (tester) async {
    const quietFor = Duration(seconds: 15);
    const stillThereFor = Duration(seconds: 8);
    final started = DateTime.now();
    String at() =>
        '${(DateTime.now().difference(started).inMilliseconds / 1000).toStringAsFixed(1)} s';
    final temp = await Directory.systemTemp.createTemp('kapy-meeting-quiet');
    final audio = PlatformMeetingAudio();
    final voices = <String>[];
    DateTime? lastVoice;
    final events = audio.events.listen((event) {
      if (event is VoiceHeard) lastVoice = DateTime.now();
      final line = switch (event) {
        VoicesWatched() => 'watching voices',
        VoiceHeard(:final track) => 'voice on ${track.name}',
        _ => null,
      };
      if (line == null) return;
      voices.add(line);
      debugPrint('${at()} the recorder says: $line');
    });
    final recorder = MeetingRecorder(
      audio: audio,
      folders: () async => temp,
      quietFor: quietFor,
      stillThereFor: stillThereFor,
    );
    var loudest = 0.0;
    var quiet = false;
    recorder.level.addListener(() {
      if (quiet && recorder.level.value > loudest) {
        loudest = recorder.level.value;
      }
    });
    recorder.addListener(() {
      final state = recorder.value;
      debugPrint(
        '${at()} recorder: ${switch (state) {
          Recording(:final stillThere) => stillThere ? 'asks if anyone is still there' : 'records',
          Ended(:final reason) => 'ended, ${reason.name}',
          _ => state.runtimeType.toString(),
        }}',
      );
    });
    addTearDown(() async {
      await stand('open', 'voice');
      await stand('stop', 'a');
      await events.cancel();
      if (recorder.value is InProgress) await recorder.stop();
      recorder.dispose();
      await temp.delete(recursive: true);
    });

    Future<void> until(
      bool Function() done,
      String what, {
      Duration within = const Duration(seconds: 30),
    }) async {
      final end = DateTime.now().add(within);
      while (!done()) {
        if (DateTime.now().isAfter(end)) {
          await dump();
          fail('no $what within ${within.inSeconds} s; heard: $voices');
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }

    bool asking() => switch (recorder.value) {
      Recording(:final stillThere) => stillThere,
      _ => false,
    };

    await recorder.init();
    await stand('open', 'a');
    await recorder.record().timeout(
      const Duration(seconds: 20),
      onTimeout: () async {
        await dump();
        fail('the recording didn\'t start within 20 s');
      },
    );
    await until(() => voices.isNotEmpty, 'word that voices are watched');
    expect(voices.first, 'watching voices');
    await until(() => voices.contains('voice on room'), 'voice on the room');
    debugPrint('${at()} PASS the voice on the microphone was heard as one');

    await stand('stop', 'voice');
    quiet = true;
    final hushed = DateTime.now();
    await until(asking, 'Still in the meeting?');
    // The quiet is timed from the last voice the recorder heard, which,
    // at one a track every 5 s, can come up to 5 s before the speech stops.
    final askedAfter = DateTime.now().difference(lastVoice!);
    expect(askedAfter, greaterThanOrEqualTo(quietFor));
    expect(
      lastVoice!.isAfter(hushed.subtract(const Duration(seconds: 7))),
      isTrue,
    );
    expect(loudest, greaterThan(0.3), reason: 'the tone kept it loud');
    debugPrint(
      '${at()} PASS asked ${askedAfter.inMilliseconds} ms after the voice stopped, with the tone at ${loudest.toStringAsFixed(2)}',
    );

    await until(
      () => recorder.value is Ended,
      'the recording stopping by itself',
      within: stillThereFor + const Duration(seconds: 5),
    );
    final end = recorder.value as Ended;
    expect(end.reason, EndReason.quiet);
    expect(end.tracks?.stoppedQuiet, isTrue);
    debugPrint('${at()} PASS it stopped by itself and kept the recording');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
