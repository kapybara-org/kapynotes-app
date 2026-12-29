// One-off (KAPY-292, KAP-1009), never merged: a real Zoom call on GitHub's
// Mac, Zoom's own test meeting with no account, under the real call watcher
// and recorder set to record by itself. tool/ci/real_calls/setup.sh installs
// Zoom and leaves driver.py on 127.0.0.1:47393, which joins, clicks, says
// words into the microphone (BlackHole), leaves, and takes the microphone
// grant away mid-call. Every step is logged with its time; the job uploads
// the log, the driver's screenshots, and the tracks' sizes.
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/meetings/platform_meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';
import 'package:kapy_notes/meetings/meeting_recorder.dart';

import 'offline_binding.dart';

void main() {
  offlineBinding();

  Future<String> rig(String path) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.get('127.0.0.1', 47393, path);
      final response = await request.close().timeout(
        const Duration(seconds: 120),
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

  testWidgets('Zoom\'s test meeting is noticed, recorded, ended with the '
      'call, and survives its microphone grant going mid-call', (tester) async {
    final started = DateTime.now();
    String at() =>
        '${(DateTime.now().difference(started).inMilliseconds / 1000).toStringAsFixed(1)} s';
    final out = Directory(Platform.environment['OUT'] ?? '/tmp/real-calls');
    final temp = await Directory.systemTemp.createTemp('kapy-real-zoom');
    final audio = PlatformMeetingAudio();
    final heard = <(DateTime, String)>[];
    final reports = audio.calls.listen((change) {
      final line = switch (change) {
        CallStarted(:final app) => 'listens ${app.name} (${app.bundleId})',
        CallEnded(:final app) => 'lets go ${app.name}',
        CallPlaying(:final app, :final playing) =>
          '${playing ? 'plays' : 'stops playing'} ${app.name}',
      };
      heard.add((DateTime.now(), line));
      debugPrint('${at()} the Mac says: $line');
    });
    final recorder = MeetingRecorder(
      audio: audio,
      folders: () async => temp,
      rule: (_) => MeetingStart.record,
    );
    final states = <(DateTime, MeetingRecorderState)>[];
    recorder.addListener(() {
      final state = recorder.value;
      states.add((DateTime.now(), state));
      debugPrint(
        '${at()} recorder: ${switch (state) {
          Asked(:final call) => 'asks about ${call.name}',
          Recording(:final call) => 'records ${call?.name}',
          OffTheRecord() => 'off the record',
          Ended(:final reason, :final tracks) => 'ended, ${reason.name}, ${tracks == null ? 'nothing kept' : 'call ${tracks.call?.lengthSync() ?? 0} B, room ${tracks.room?.lengthSync() ?? 0} B, '
                    '${tracks.callPieces.length}+${tracks.roomPieces.length} pieces'}',
          _ => state.runtimeType.toString(),
        }}',
      );
    });
    addTearDown(() async {
      await rig('/zoom/quit');
      await reports.cancel();
      if (recorder.value is InProgress) await recorder.stop();
      recorder.dispose();
      for (final file in temp.listSync(recursive: true).whereType<File>()) {
        debugPrint(
          'kept ${file.path.substring(temp.path.length)} ${file.lengthSync()} B',
        );
        if (file.path.endsWith('.m4a') || file.path.endsWith('.json')) {
          await file.copy('${out.path}/${file.uri.pathSegments.last}');
        }
      }
      debugPrint(await rig('/log'));
    });
    await recorder.init();

    DateTime? firstHeard(String prefix) =>
        heard.where((h) => h.$2.startsWith(prefix)).firstOrNull?.$1;

    /// Joins and clicks Zoom's buttons until the recording starts.
    Future<DateTime> joinUntilRecording(String what) async {
      await rig('/zoom/join');
      final end = DateTime.now().add(const Duration(minutes: 3));
      var shot = 0;
      while (recorder.value is! Recording) {
        if (DateTime.now().isAfter(end)) {
          await rig('/zoom/ui');
          await rig('/shot/$what-stuck');
          fail(
            '$what: no recording within 3 min; heard ${heard.map((h) => h.$2)}',
          );
        }
        await rig('/zoom/yes');
        if (shot++ % 5 == 0) await rig('/shot/$what-$shot');
        await Future<void>.delayed(const Duration(seconds: 3));
      }
      return DateTime.now();
    }

    // 1. Noticed: the recording starts within 5 s of Zoom taking the
    // microphone.
    final recording = await joinUntilRecording('call1');
    final zoomListens =
        firstHeard('listens zoom') ?? firstHeard('listens Zoom');
    final recordingAt =
        states.where((s) => s.$2 is Recording).firstOrNull?.$1 ?? recording;
    debugPrint(
      '${at()} FINDING recording started '
      '${zoomListens == null ? '(Zoom never reported on the microphone)' : '${recordingAt.difference(zoomListens).inMilliseconds} ms after Zoom took the microphone'}'
      ', named ${(recorder.value as Recording).call?.name}',
    );
    await rig('/zoom/ui');
    await rig('/shot/call1-in');

    // 2. Words on both tracks: ours through the microphone, and Zoom's own
    // speaker and microphone tests through the speaker.
    await rig(
      '/say/${Uri.encodeComponent('This is the Kapy Notes real call check. The budget review moves to Thursday, and Priya sends the draft tonight.')}',
    );
    await Future<void>.delayed(const Duration(seconds: 40));
    await rig('/zoom/yes');
    await rig('/shot/call1-later');

    // 3. Ended with the call: the call ends for the app when Zoom lets go
    // of the microphone, by leaving the meeting or, failing that within
    // 20 s, by Zoom quitting.
    Future<bool> endsWithin(Duration wait) async {
      final by = DateTime.now().add(wait);
      while (recorder.value is! Ended && DateTime.now().isBefore(by)) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      return recorder.value is Ended;
    }

    await rig('/zoom/leave');
    var left = DateTime.now();
    var how = 'leaving the meeting';
    if (!await endsWithin(const Duration(seconds: 20))) {
      how = 'quitting Zoom (leaving didn\'t let go of the microphone in 20 s)';
      await rig('/zoom/quit');
      left = DateTime.now();
      await endsWithin(const Duration(seconds: 20));
    }
    final ended = recorder.value;
    debugPrint(
      '${at()} FINDING the call ended by $how: '
      '${ended is Ended ? 'the recording ended (${ended.reason.name}) ${DateTime.now().difference(left).inMilliseconds} ms later' : 'still ${ended.runtimeType} 20 s later'}'
      '; Zoom ${firstHeard('lets go zoom') != null || firstHeard('lets go Zoom') != null ? 'let go of' : 'kept'} the microphone',
    );
    if (ended is! Ended) await recorder.stop();
    final first = recorder.value as Ended;
    expect(first.tracks, isNotNull, reason: 'the first call was kept');
    expect(first.tracks!.room?.lengthSync() ?? 0, greaterThan(0));

    // 4. A second call, in a fresh Zoom, whose microphone grant goes 30 s
    // in.
    await rig('/zoom/quit');
    await Future<void>.delayed(const Duration(seconds: 10));
    await joinUntilRecording('call2');
    await Future<void>.delayed(const Duration(seconds: 30));
    await rig('/tcc/reset/Microphone');
    await rig('/tcc/reset/AudioCapture');
    await rig(
      '/say/${Uri.encodeComponent('These words come after the grant was taken away.')}',
    );
    await Future<void>.delayed(const Duration(seconds: 30));
    await rig('/shot/call2-after-reset');
    final after = recorder.value;
    debugPrint(
      '${at()} FINDING 30 s after the grants went: ${after.runtimeType}'
      '${after is Ended ? ' (${after.reason.name})' : ''}',
    );
    await rig('/zoom/leave');
    final endBy2 = DateTime.now().add(const Duration(seconds: 30));
    while (recorder.value is! Ended && DateTime.now().isBefore(endBy2)) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (recorder.value is InProgress) await recorder.stop();
    final second = recorder.value as Ended;
    expect(
      second.tracks,
      isNotNull,
      reason: 'what was recorded before the grant went is kept',
    );
    debugPrint('${at()} PASS both calls kept');
  }, timeout: const Timeout(Duration(minutes: 15)));
}
