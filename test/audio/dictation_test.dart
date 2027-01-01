import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/audio/adts.dart';
import 'package:kapy_notes/audio/dictation.dart';
import 'package:kapy_notes/audio/in_app_sound.dart';
import 'package:kapy_notes/audio/live_voice_recorder.dart';
import 'package:kapy_notes/audio/voice_recorder.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/speech/live_translation.dart';
import 'package:kapy_notes/speech/transcriber.dart';

/// The microphone, as a list of what it was asked.
class FakeMicrophone implements VoiceRecorderBackend {
  final calls = <String>[];
  bool microphone = true;
  bool permission = true;
  Object? startError;
  String? path;

  /// Where [stop] says it wrote, when not where it was asked to.
  String? writes;
  final levels = StreamController<double>.broadcast();

  /// Whether the app had said it records when the microphone was opened.
  bool? toldAtStart;

  @override
  Future<bool> hasMicrophone() async => microphone;

  @override
  Future<bool> hasPermission() async {
    calls.add('hasPermission');
    return permission;
  }

  @override
  Future<void> start(String path) async {
    calls.add('start');
    toldAtStart = inAppSound.recording.value;
    if (startError case final error?) throw error;
    this.path = path;
    // A phone writes the stream beside the file until it stops.
    await File(adtsBeside(path)).writeAsBytes(const [0xFF, 0xF1]);
  }

  @override
  Future<String?> stop() async {
    calls.add('stop');
    final path = this.path!;
    await File(adtsBeside(path)).delete();
    final written = writes ?? path;
    await File(written).writeAsBytes(const [1, 2, 3]);
    return written;
  }

  @override
  Future<void> cancel() async {
    calls.add('cancel');
    final adts = File(adtsBeside(path!));
    if (await adts.exists()) await adts.delete();
  }

  @override
  Future<void> pause() async {}

  @override
  Future<void> resume() async {}

  @override
  Stream<double> get amplitude => levels.stream;

  @override
  Stream<bool> get paused => const Stream.empty();

  @override
  Future<void> dispose() async => calls.add('dispose');
}

/// Speech to text, answering what a test says.
class FakeTranscriber implements Transcriber {
  FakeTranscriber(this.name, {this.state = TranscriberReadiness.ready});

  final String name;
  TranscriberReadiness state;
  String words = 'what is on my list today';
  Object? error;

  /// Holds the words back until it completes, to show them being written.
  Future<void>? hold;
  final asked = <({String path, String? language, bool existed})>[];

  @override
  Future<TranscriberReadiness> readiness() async => state;

  @override
  Future<TranscriptDraft> transcribe({
    required File audio,
    required String requestId,
    String? language,
  }) async {
    asked.add((
      path: audio.path,
      language: language,
      existed: await audio.exists(),
    ));
    if (hold case final hold?) await hold;
    if (error case final error?) throw error;
    return TranscriptDraft(
      engine: name,
      lang: 'en',
      segments: [
        if (words.isNotEmpty) TranscriptSegment(s: 0, e: 1000, t: words),
      ],
    );
  }
}

/// The device's live recogniser.
class FakeLive implements LiveTranslationEngine {
  final calls = <String>[];
  bool available = true;
  LivePairStatus status = LivePairStatus.installed;
  Object? startError;
  final phraseEvents = StreamController<LivePhrase>.broadcast();
  final stopEvents = StreamController<LiveTranslationStop>.broadcast();
  final levelEvents = StreamController<double>.broadcast();

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<({LivePairStatus status, int? bytes})> pairStatus(
    String from,
    String? to,
  ) async {
    calls.add('pairStatus $from $to');
    return (status: status, bytes: null);
  }

  @override
  Future<void> start({required String from, String? to, String? path}) async {
    calls.add('start $from $to${path == null ? '' : ' file'}');
    if (startError case final error?) throw error;
    if (path != null) await File(path).writeAsBytes(const [0xFF, 0xF1]);
  }

  String? written;

  @override
  Future<String?> stop() async {
    calls.add('stop');
    return written;
  }

  @override
  Stream<LivePhrase> get phrases => phraseEvents.stream;
  @override
  Stream<LiveTranslationStop> get stops => stopEvents.stream;
  @override
  Stream<double> get levels => levelEvents.stream;
  @override
  Stream<bool> get interruptions => const Stream.empty();

  @override
  Future<LiveLanguages> languages() async => const LiveLanguages();
  @override
  Future<LivePrepareResult> prepare(
    String from,
    String to, {
    bool wifiOnly = true,
  }) async => LivePrepareResult.unsupported;
  @override
  Future<void> openSettings() async {}
  @override
  Future<void> remove(String language) async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> resume() async {}
  @override
  Future<List<String>?> translate(
    String from,
    String to,
    List<String> texts,
  ) async => null;
}

void main() {
  late Directory temp;
  late FakeMicrophone microphone;
  late FakeTranscriber device;
  late FakeTranscriber cloud;
  var cloudOn = false;
  var recordingOn = false;
  const composer = 'composer';

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('dictation-test');
    microphone = FakeMicrophone();
    device = FakeTranscriber('device');
    cloud = FakeTranscriber('cloud');
    cloudOn = false;
    recordingOn = false;
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
  });

  tearDown(() async {
    AppPlatform.debugTargetPlatformOverride = null;
    await temp.delete(recursive: true);
  });

  DictationController make({
    LiveTranslationEngine? live,
    Duration maxDuration = const Duration(minutes: 5),
  }) {
    final dictation = DictationController(
      recorder: () => microphone,
      live: live,
      language: () => 'en',
      device: device,
      cloud: cloud,
      cloudAllowed: () async => cloudOn,
      cloudLanguage: () => 'hi',
      recordingOn: () => recordingOn,
      tempDirectory: temp,
      maxDuration: maxDuration,
    );
    addTearDown(dictation.dispose);
    return dictation;
  }

  Future<List<String>> leftBehind() async => [
    for (final entity in temp.listSync()) entity.uri.pathSegments.last,
  ];

  group('From the recording, once it stops', () {
    test('this device writes the words, and the audio is gone', () async {
      final dictation = make();
      final words = <(String, bool)>[];
      await dictation.start(composer, (w, {required done}) {
        words.add((w, done));
      });
      expect(dictation.phase, DictationPhase.listening);
      expect(dictation.route, DictationRoute.device);
      expect(dictation.isActive(composer), isTrue);
      expect(dictation.isLive, isFalse);
      expect(microphone.calls, ['hasPermission', 'start']);

      await dictation.stop();
      expect(words, [('what is on my list today', true)]);
      expect(device.asked.single.existed, isTrue);
      expect(device.asked.single.language, isNull);
      expect(dictation.phase, DictationPhase.idle);
      expect(dictation.owner, isNull);
      expect(await leftBehind(), isEmpty);
    });

    test('the device comes first even where the cloud is on', () async {
      cloudOn = true;
      final dictation = make();
      await dictation.start(composer, (_, {required done}) {});
      expect(dictation.route, DictationRoute.device);
      await dictation.stop();
      expect(cloud.asked, isEmpty);
    });

    test('the cloud only where cloud transcription is on', () async {
      device.state = TranscriberReadiness.needsDownload;
      cloudOn = true;
      final dictation = make();
      String? heard;
      await dictation.start(composer, (w, {required done}) => heard = w);
      expect(dictation.route, DictationRoute.cloud);
      await dictation.stop();
      expect(heard, 'what is on my list today');
      expect(cloud.asked.single.language, 'hi');
      expect(device.asked, isEmpty);
      expect(await leftBehind(), isEmpty);
    });

    test('with the cloud off, the download is what it offers', () async {
      device.state = TranscriberReadiness.needsDownload;
      final dictation = make();
      await dictation.start(composer, (_, {required done}) {});
      expect(dictation.phase, DictationPhase.idle);
      expect(dictation.problemFor(composer), DictationProblem.needsDownload);
      expect(dictation.problemFor('another composer'), isNull);
      expect(microphone.calls, ['hasPermission']);
      expect(cloud.asked, isEmpty);
      dictation.dismiss(composer);
      expect(dictation.problemFor(composer), isNull);
    });

    test('a cloud check that fails counts as off', () async {
      device.state = TranscriberReadiness.needsDownload;
      final dictation = DictationController(
        recorder: () => microphone,
        device: device,
        cloud: cloud,
        cloudAllowed: () async => throw const SocketException('offline'),
        tempDirectory: temp,
      );
      addTearDown(dictation.dispose);
      await dictation.start(composer, (_, {required done}) {});
      expect(dictation.problemFor(composer), DictationProblem.needsDownload);
    });

    test('nothing heard says so, and keeps nothing', () async {
      device.words = '';
      final dictation = make();
      var called = false;
      await dictation.start(composer, (_, {required done}) => called = true);
      await dictation.stop();
      expect(called, isFalse);
      expect(dictation.problemFor(composer), DictationProblem.nothingHeard);
      expect(await leftBehind(), isEmpty);
    });

    test('a transcriber that fails says so, and keeps nothing', () async {
      device.error = StateError('broken');
      final dictation = make();
      await dictation.start(composer, (_, {required done}) {});
      await dictation.stop();
      expect(dictation.problemFor(composer), DictationProblem.failed);
      expect(dictation.phase, DictationPhase.idle);
      expect(await leftBehind(), isEmpty);
    });

    test('it stops itself at the limit and writes what it heard', () async {
      final dictation = make(maxDuration: const Duration(milliseconds: 20));
      final done = Completer<String>();
      await dictation.start(composer, (w, {required done}) {});
      dictation.addListener(() {
        if (dictation.phase == DictationPhase.idle && !done.isCompleted) {
          done.complete('stopped');
        }
      });
      expect(await done.future.timeout(const Duration(seconds: 2)), 'stopped');
      expect(device.asked, hasLength(1));
    });

    test('a recorder that wrote elsewhere has that file cleared too', () async {
      final elsewhere = File(
        '${Directory.systemTemp.createTempSync('kapy-dictation').path}/own.m4a',
      );
      addTearDown(() => elsewhere.parent.delete(recursive: true));
      microphone.writes = elsewhere.path;
      final dictation = make();
      String? heard;
      await dictation.start(composer, (w, {required done}) => heard = w);
      await dictation.stop();
      expect(heard, 'what is on my list today');
      expect(await elsewhere.exists(), isFalse);
      expect(await leftBehind(), isEmpty);
    });
  });

  group('A call with Kapy gives way', () {
    test('while it listens, not while the words are written', () async {
      final written = Completer<void>();
      device.hold = written.future;
      final dictation = make();
      await dictation.start(composer, (_, {required done}) {});
      expect(microphone.toldAtStart, isTrue);
      expect(inAppSound.recording.value, isTrue);
      final stopping = dictation.stop();
      while (device.asked.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      expect(inAppSound.recording.value, isFalse);
      written.complete();
      await stopping;
      expect(inAppSound.recording.value, isFalse);
    });

    test('until it is cancelled', () async {
      final dictation = make();
      await dictation.start(composer, (_, {required done}) {});
      await dictation.cancel(composer);
      await pumpEventQueue();
      expect(inAppSound.recording.value, isFalse);
    });

    test('and hears again when a recorder won\'t start', () async {
      microphone.startError = StateError('busy');
      final dictation = make();
      await dictation.start(composer, (_, {required done}) {});
      await pumpEventQueue();
      expect(microphone.toldAtStart, isTrue);
      expect(inAppSound.recording.value, isFalse);
    });

    test('and not for one that never opens the microphone', () async {
      microphone.permission = false;
      final dictation = make();
      await dictation.start(composer, (_, {required done}) {});
      expect(inAppSound.recording.value, isFalse);
    });
  });

  group('Why it cannot listen', () {
    test('no microphone', () async {
      microphone.microphone = false;
      final dictation = make();
      await dictation.start(composer, (_, {required done}) {});
      expect(dictation.problemFor(composer), DictationProblem.noMicrophone);
      expect(dictation.phase, DictationPhase.idle);
    });

    test('the microphone refused', () async {
      microphone.permission = false;
      final dictation = make();
      await dictation.start(composer, (_, {required done}) {});
      expect(dictation.problemFor(composer), DictationProblem.microphoneDenied);
      expect(microphone.calls, ['hasPermission']);
    });

    test('a voice note is recording', () async {
      recordingOn = true;
      final dictation = make();
      await dictation.start(composer, (_, {required done}) {});
      expect(dictation.problemFor(composer), DictationProblem.recordingOn);
      expect(microphone.calls, isEmpty);
    });

    for (final (state, problem) in [
      (TranscriberReadiness.needsSystemFeature, DictationProblem.speechDenied),
      (TranscriberReadiness.preparing, DictationProblem.preparing),
      (TranscriberReadiness.unsupported, DictationProblem.unavailable),
    ]) {
      test('$state', () async {
        device.state = state;
        final dictation = make();
        await dictation.start(composer, (_, {required done}) {});
        expect(dictation.problemFor(composer), problem);
      });
    }

    test('a recorder that won\'t start', () async {
      microphone.startError = StateError('busy');
      final dictation = make();
      await dictation.start(composer, (_, {required done}) {});
      expect(dictation.problemFor(composer), DictationProblem.noMicrophone);
      expect(dictation.phase, DictationPhase.idle);
      expect(await leftBehind(), isEmpty);
    });
  });

  group('Live words', () {
    test('appear as they are heard, with nothing translated', () async {
      final live = FakeLive();
      final dictation = make(live: live);
      final words = <(String, bool)>[];
      await dictation.start(composer, (w, {required done}) {
        words.add((w, done));
      });
      expect(dictation.route, DictationRoute.live);
      expect(dictation.isLive, isTrue);
      expect(live.calls, ['pairStatus en null', 'start en null']);

      live.phraseEvents.add(const LivePhrase(id: 0, heard: 'Remind me'));
      live.phraseEvents.add(
        const LivePhrase(id: 0, heard: 'Remind me to call.', finished: true),
      );
      live.phraseEvents.add(const LivePhrase(id: 1, heard: 'Rahul'));
      await pumpEventQueue();
      expect(words, [
        ('Remind me', false),
        ('Remind me to call.', false),
        ('Remind me to call. Rahul', false),
      ]);

      await dictation.stop();
      expect(words.last, ('Remind me to call. Rahul', true));
      expect(device.asked, isEmpty);
      expect(live.calls.last, 'stop');
      expect(microphone.calls, ['hasPermission', 'start', 'stop']);
      expect(await leftBehind(), isEmpty);
    });

    test('cancelled while the call lets the sound go hears the next phrase '
        'once', () async {
      final live = FakeLive();
      final dictation = make(live: live);
      final gate = Completer<void>();
      inAppSound.holdsUntil(gate.future);
      addTearDown(() {
        if (!gate.isCompleted) gate.complete();
      });

      final starting = dictation.start(composer, (_, {required done}) {});
      await pumpEventQueue();
      await dictation.cancel(composer);
      gate.complete();
      await starting;

      final words = <(String, bool)>[];
      await dictation.start(composer, (w, {required done}) {
        words.add((w, done));
      });
      live.phraseEvents.add(const LivePhrase(id: 0, heard: 'once'));
      await pumpEventQueue();
      expect(words, [('once', false)]);
    });

    test('that stop part way give way to the whole recording', () async {
      final live = FakeLive();
      final dictation = make(live: live);
      final words = <(String, bool)>[];
      await dictation.start(composer, (w, {required done}) {
        words.add((w, done));
      });
      live.phraseEvents.add(const LivePhrase(id: 0, heard: 'what is'));
      live.stopEvents.add(LiveTranslationStop.failed);
      await pumpEventQueue();
      expect(dictation.isLive, isFalse);

      await dictation.stop();
      expect(words.last, ('what is on my list today', true));
      expect(device.asked, hasLength(1));
    });

    test(
      'that stop with nothing to read the recording keep what they heard',
      () async {
        final live = FakeLive();
        device.state = TranscriberReadiness.needsDownload;
        final dictation = make(live: live);
        String? heard;
        await dictation.start(composer, (w, {required done}) => heard = w);
        live.phraseEvents.add(const LivePhrase(id: 0, heard: 'what is'));
        live.stopEvents.add(LiveTranslationStop.failed);
        await pumpEventQueue();
        await dictation.stop();
        expect(heard, 'what is');
        expect(dictation.problemFor(composer), isNull);
      },
    );

    test(
      'not on the device for this language reads the recording instead',
      () async {
        final live = FakeLive()..status = LivePairStatus.downloadable;
        final dictation = make(live: live);
        await dictation.start(composer, (_, {required done}) {});
        expect(dictation.route, DictationRoute.device);
        expect(live.calls, ['pairStatus en null']);
      },
    );

    test('nothing heard live falls back to the recording', () async {
      final live = FakeLive();
      final dictation = make(live: live);
      String? heard;
      await dictation.start(composer, (w, {required done}) => heard = w);
      await dictation.stop();
      expect(heard, 'what is on my list today');
    });

    test('on Android the live session records the file itself', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      final live = FakeLive();
      final dictation = make(live: live);
      await dictation.start(composer, (_, {required done}) {});
      expect(live.calls, ['pairStatus en null', 'start en null file']);
      expect(microphone.calls, ['hasPermission']);
      live.written = null;
      await dictation.stop();
      expect(await leftBehind(), isEmpty);
      expect(LiveVoiceRecorder(live, from: 'en').to, isNull);
    });
  });

  group('One composer at a time', () {
    test('another composer\'s mic finishes the first', () async {
      final dictation = make();
      String? first;
      await dictation.start('first', (w, {required done}) => first = w);
      await dictation.start('second', (_, {required done}) {});
      expect(first, 'what is on my list today');
      expect(dictation.isActive('second'), isTrue);
      expect(dictation.isActive('first'), isFalse);
    });

    test('toggle stops the composer that is listening', () async {
      final dictation = make();
      String? heard;
      await dictation.toggle(composer, (w, {required done}) => heard = w);
      expect(dictation.phase, DictationPhase.listening);
      await dictation.toggle(composer, (_, {required done}) {});
      expect(heard, 'what is on my list today');
      expect(dictation.phase, DictationPhase.idle);
    });

    test('a composer that goes keeps nothing', () async {
      final dictation = make();
      var called = false;
      await dictation.start(composer, (_, {required done}) => called = true);
      await dictation.cancel(composer);
      expect(called, isFalse);
      expect(microphone.calls.last, 'cancel');
      expect(dictation.phase, DictationPhase.idle);
      expect(device.asked, isEmpty);
      expect(await leftBehind(), isEmpty);
    });

    test('one that goes while starting never listens', () async {
      final dictation = make();
      final starting = dictation.start(composer, (_, {required done}) {});
      await dictation.cancel(composer);
      await starting;
      expect(dictation.phase, DictationPhase.idle);
      expect(dictation.owner, isNull);
      expect(await leftBehind(), isEmpty);
    });

    test('the level follows the voice', () async {
      final dictation = make();
      await dictation.start(composer, (_, {required done}) {});
      microphone.levels.add(-20);
      await pumpEventQueue();
      expect(dictation.level, closeTo(0.8, 0.01));
      microphone.levels.add(-90);
      await pumpEventQueue();
      expect(dictation.level, 0);
    });
  });

  test('sweep deletes dictation audio and nothing else', () async {
    final old = DateTime.now().subtract(const Duration(hours: 2));
    for (final name in ['dictation-1.m4a', 'dictation-1.aac', 'voice-1.m4a']) {
      final file = File('${temp.path}/$name');
      await file.writeAsBytes(const [1]);
      await file.setLastModified(old);
    }
    await DictationController.sweep(directory: temp);
    expect(await leftBehind(), ['voice-1.m4a']);
  });

  test('sweep leaves the audio of a dictation still listening', () async {
    // The app's sweep runs each time it comes back to the front, which on a
    // computer is each time its window is clicked, and on a Mac the first
    // dictation's microphone question takes the front away too.
    await File('${temp.path}/dictation-2.m4a').writeAsBytes(const [1]);
    await File('${temp.path}/dictation-2.aac').writeAsBytes(const [1]);
    await DictationController.sweep(directory: temp);
    expect(
      await leftBehind(),
      unorderedEquals(['dictation-2.aac', 'dictation-2.m4a']),
    );
  });

  test('nothing here logs what was heard', () {
    // The source says what failed by its type alone.
    final source = File('lib/audio/dictation.dart').readAsStringSync();
    for (final line in source.split('\n')) {
      if (!line.contains('debugPrint')) continue;
      expect(line, isNot(contains('words')));
      expect(line, isNot(contains('heard')));
    }
    expect(kDebugMode, isTrue);
  });
}
