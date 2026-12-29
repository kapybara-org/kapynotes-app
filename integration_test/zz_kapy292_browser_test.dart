// One-off (KAPY-292, KAP-1009, part A2), never merged: real browser calls
// on GitHub's Mac, in a MiroTalk P2P room on localhost with no account,
// under the real call watcher and recorder set to ask, as by default, and
// no calendar connected. tool/ci/real_calls/browsers.sh starts the room,
// the far side (a Chrome for Testing whose fake microphone says six set
// sentences) and driver.py on 127.0.0.1:47393, which drives our side in
// Chrome, Edge, Firefox and Safari. Each step is logged with its time and
// each finding on a FINDING line; one browser failing doesn't stop the
// next. The far side's words are read from each call track with the
// recogniser a meeting's note uses on a Mac.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/meetings/call_sense.dart';
import 'package:kapy_notes/meetings/platform_meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';
import 'package:kapy_notes/meetings/meeting_recorder.dart';
import 'package:kapy_notes/speech/apple_transcriber.dart';
import 'package:kapy_notes/speech/transcriber.dart';
import 'package:kapy_notes/ui/meeting_control.dart' show askingTitle;

import 'offline_binding.dart';

/// The six set sentences, by a word each that only it has.
const _sentences = {
  'library': 'The library opens at nine on Saturday.',
  'folders': 'Maria will bring the blue folders to the office.',
  'garden': 'We moved the garden party to the fourteenth of June.',
  'lisbon': 'The train to Lisbon leaves from platform seven.',
  'invoice': 'Please send the invoice before the end of the month.',
  'kettle': 'The new kettle in the kitchen is broken again.',
};

/// Our side's browser, how its call ends, and where its sound plays: the
/// Mac's speaker, or BlackHole, the microphone's own device, as a headset.
const _passes = [
  ('chrome', 'leave', 'speaker'),
  ('chrome', 'close', 'blackhole'),
  ('safari', 'leave', 'speaker'),
  ('edge', 'leave', 'speaker'),
  ('firefox', 'leave', 'speaker'),
];

const _bundles = {
  'chrome': 'com.google.Chrome',
  'edge': 'com.microsoft.edgemac',
  'firefox': 'org.mozilla.firefox',
  'safari': 'com.apple.Safari',
};

void main() {
  offlineBinding();

  Future<String> rig(String path) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.get('127.0.0.1', 47393, path);
      final response = await request.close().timeout(
        const Duration(seconds: 150),
      );
      final body = await response
          .transform(const SystemEncoding().decoder)
          .join();
      debugPrint(
        'rig $path -> ${response.statusCode} ${body.split('\n').first}',
      );
      return body;
    } finally {
      client.close();
    }
  }

  testWidgets('browser calls in a MiroTalk room are asked about with the '
      'browser\'s name, end with the call, and hold the far side\'s words', (
    tester,
  ) async {
    final started = DateTime.now();
    String at() =>
        '${(DateTime.now().difference(started).inMilliseconds / 1000).toStringAsFixed(1)} s';
    // The sandbox's own temp folder, which the job copies out.
    final out = await Directory(
      '${Directory.systemTemp.path}/kapy292-a2',
    ).create(recursive: true);
    final temp = await Directory.systemTemp.createTemp('kapy-real-browsers');
    final audio = PlatformMeetingAudio();
    final heard = <(DateTime, String, String)>[];
    final reports = audio.calls.listen((change) {
      final (line, id) = switch (change) {
        CallStarted(:final app) => (
          'listens ${app.name} (${app.bundleId}, pid ${app.pid})',
          app.bundleId,
        ),
        CallEnded(:final app) => ('lets go ${app.name}', app.bundleId),
        CallPlaying(:final app, :final playing, :final onItsMicrophoneOnly) => (
          '${playing ? 'plays' : 'stops playing'} ${app.name}'
              '${onItsMicrophoneOnly ? ' (on its microphone only)' : ''}',
          app.bundleId,
        ),
      };
      heard.add((DateTime.now(), line, id));
      debugPrint('${at()} the Mac says: $line');
    });
    final recorder = MeetingRecorder(
      audio: audio,
      folders: () async => temp,
      rule: (_) => MeetingStart.ask,
    );
    final states = <(DateTime, MeetingRecorderState)>[];
    recorder.addListener(() {
      final state = recorder.value;
      states.add((DateTime.now(), state));
      debugPrint(
        '${at()} recorder: ${switch (state) {
          Asked(:final call) => 'asks about ${call.name} (${call.bundleId})',
          Recording(:final call) => 'records ${call?.name}',
          Ended(:final reason, :final tracks) => 'ended, ${reason.name}, ${tracks == null ? 'nothing kept' : 'call ${tracks.call?.lengthSync() ?? 0} B, room ${tracks.room?.lengthSync() ?? 0} B'}',
          _ => state.runtimeType.toString(),
        }}',
      );
    });
    addTearDown(() async {
      await rig('/browser/quit');
      await reports.cancel();
      if (recorder.value is InProgress) await recorder.stop();
      recorder.dispose();
      debugPrint(await rig('/log'));
    });
    await recorder.init();
    await rig('/browser/far');

    final calls = <String, File>{};
    var findings = 0;

    Future<bool> until(bool Function() done, Duration wait) async {
      final by = DateTime.now().add(wait);
      while (!done() && DateTime.now().isBefore(by)) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      return done();
    }

    Future<void> pass(String kind, String end, String output) async {
      final name = '$kind-$end';
      final bundle = _bundles[kind]!;
      await rig('/output/$output');
      final joined = DateTime.now();
      await rig('/browser/join/$kind');
      if (!await until(
        () => recorder.value is Asked,
        const Duration(seconds: 45),
      )) {
        await rig('/shot/$name-not-asked');
        await rig('/browser/heard');
        debugPrint(
          '${at()} FINDING $name: not asked within 45 s of joining; the Mac '
          'said ${heard.where((h) => h.$1.isAfter(joined)).map((h) => h.$2).toSet()}',
        );
        await rig('/browser/quit');
        return;
      }
      final call = (recorder.value as Asked).call;
      final askedAt = states.lastWhere((s) => s.$2 is Asked).$1;
      final listened = heard
          .where(
            (h) =>
                h.$1.isAfter(joined) &&
                h.$3 == bundle &&
                h.$2.startsWith('listens'),
          )
          .firstOrNull
          ?.$1;
      final played = heard
          .where(
            (h) =>
                h.$1.isAfter(joined) &&
                h.$3 == bundle &&
                h.$2.startsWith('plays'),
          )
          .firstOrNull;
      await rig('/shot/$name-asked');
      debugPrint(
        '${at()} FINDING $name: asked "${askingTitle(callAppName(call) ?? '', null)}" '
        '(${call.bundleId}, ${call.bundleId == bundle ? 'the right browser' : 'NOT $bundle'}), '
        '${listened == null ? 'with no listening reported for $bundle' : '${askedAt.difference(listened).inMilliseconds} ms after it took the microphone'}'
        '; it ${played == null ? 'never played' : 'played ${played.$1.difference(listened ?? joined).inMilliseconds} ms after${played.$2.contains('only') ? ', on its microphone only' : ''}'}'
        ', sound on $output',
      );
      findings++;
      await recorder.record(call: call);
      await Future<void>.delayed(const Duration(seconds: 40));
      await rig('/browser/heard');
      await rig('/shot/$name-in');

      await rig('/browser/$end');
      final left = DateTime.now();
      final endedByItself = await until(
        () => recorder.value is Ended,
        const Duration(seconds: 20),
      );
      final ended = recorder.value;
      debugPrint(
        '${at()} FINDING $name: ${end == 'leave' ? 'leaving the room' : 'closing the tab'} '
        '${endedByItself ? 'ended the recording (${(ended as Ended).reason.name}) ${states.last.$1.difference(left).inMilliseconds} ms later' : 'left it ${ended.runtimeType} after 20 s'}'
        '; $kind ${heard.any((h) => h.$1.isAfter(left) && h.$3 == bundle && h.$2.startsWith('lets go')) ? 'let go of' : 'kept'} the microphone',
      );
      if (recorder.value is InProgress) await recorder.stop();
      final tracks = (recorder.value as Ended).tracks;
      if (tracks?.call case final track? when track.existsSync()) {
        final copy = await track.copy('${out.path}/$name-call.m4a');
        calls[name] = copy;
      }
      if (tracks?.room case final track? when track.existsSync()) {
        await track.copy('${out.path}/$name-room.m4a');
      }
      await rig('/browser/quit');
      // Past the recorder's grace, so the next browser's call is a new one.
      await Future<void>.delayed(const Duration(seconds: 8));
    }

    for (final (kind, end, output) in _passes) {
      try {
        await pass(kind, end, output);
      } catch (error) {
        debugPrint('${at()} FINDING $kind-$end failed: $error');
        await rig('/shot/$kind-$end-failed');
        try {
          await rig('/browser/quit');
          if (recorder.value is InProgress) await recorder.stop();
          if (recorder.value is Asked) recorder.decline();
        } catch (_) {}
      }
    }
    await rig('/output/speaker');

    // The far side's words, from each call track, by the recogniser a
    // meeting's note uses on this Mac.
    final words = AppleTranscriber(language: () => 'en');
    var readiness = await words.readiness();
    final readyBy = DateTime.now().add(const Duration(minutes: 2));
    while (readiness == TranscriberReadiness.preparing &&
        DateTime.now().isBefore(readyBy)) {
      await Future<void>.delayed(const Duration(seconds: 5));
      readiness = await words.readiness();
    }
    debugPrint('${at()} the Mac\'s recogniser: ${readiness.name}');
    for (final MapEntry(key: name, value: track) in calls.entries) {
      if (readiness != TranscriberReadiness.ready) {
        debugPrint(
          '${at()} FINDING $name: words not read, the recogniser is ${readiness.name}',
        );
        continue;
      }
      try {
        final draft = await words.transcribe(audio: track, requestId: name);
        final text = draft.segments.map((s) => s.t).join(' ');
        final found = [
          for (final key in _sentences.keys)
            if (text.toLowerCase().contains(key)) key,
        ];
        debugPrint('${at()} $name words (${draft.engine}): $text');
        debugPrint(
          '${at()} FINDING $name: ${found.length} of 6 set sentences in the '
          'call track (${found.join(', ')})',
        );
      } catch (error) {
        debugPrint('${at()} FINDING $name: words not read: $error');
      }
    }
    expect(
      findings,
      greaterThan(0),
      reason: 'at least one browser was asked about',
    );
    debugPrint('${at()} PASS ran ${_passes.length} passes, $findings asked');
  }, timeout: const Timeout(Duration(minutes: 22)));
}
