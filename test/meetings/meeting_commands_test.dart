import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_control.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';
import 'package:kapy_notes/meetings/meeting_recorder.dart';
import 'package:kapy_notes/ui/meeting_commands.dart';

import '../calendar/calendar_fakes.dart';
import 'fake_meeting_audio.dart';

/// What the ⌘K menu's and the tray's recording commands do (KAP-1092).
void main() {
  late Directory root;
  late FakeMeetingAudio audio;
  late MeetingRecorder recorder;
  late MeetingControl control;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('meeting-commands');
    audio = FakeMeetingAudio();
    recorder = MeetingRecorder(audio: audio, folders: () async => root);
    control = MeetingControl(
      recorder: recorder,
      prefs: MeetingPrefs(MemoryLocalStore()),
      copy: (_) async {},
      meetingNow: () async => null,
    );
  });

  tearDown(() async {
    if (recorder.value is InProgress) await recorder.stop();
    control.dispose();
    recorder.dispose();
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('Record meeting records with no call; Off the record goes off, and '
      'back on when it already is', () async {
    await recordMeetingByHand(control);
    expect(recorder.value, isA<Recording>());
    expect((recorder.value as InProgress).call, isNull);
    await offTheRecordByHand(control);
    expect(recorder.value, isA<OffTheRecord>());
    await offTheRecordByHand(control);
    expect(recorder.value, isA<Recording>());
  });

  test('a recording that can\'t start throws nothing at the menu: the '
      'control says why', () async {
    audio.startError = const MeetingAudioException(
      MeetingAudioError.microphoneRefused,
    );
    await recordMeetingByHand(control);
    expect(recorder.value, isNot(isA<InProgress>()));
    expect(control.face, isA<ControlFailed>());
  });
}
