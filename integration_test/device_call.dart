// A whole made-up call, on the three systems a store or desktop build ships
// to, against no server and no voice key. Not named *_test.dart, so the
// default Mac suite and Phones do not pick it up.
//
//   Linux:  PULSE_SERVER must name a private server. The harness hears the
//           connecting ring on the first output for two rounds before Kapy
//           answers, then changes that server's defaults while Kapy speaks,
//           then takes its microphone away. It changes nothing of the host's
//           sound.
//   Android: the harness watches stdout for DEVICE-CALL lines. With
//           KAPYNOTES_DEVICE_SHOTS set, it also reads media.audio_flinger
//           just before the call, at about 1, 3 and 5 seconds of ringing,
//           and a second after the ring stops. The call rings about 7
//           seconds before Kapy answers, so two rounds go by.
//   Mac:     flutter drive --target integration_test/device_call.dart -d macos
//
// The account has a user id and a null token, so the rating card opens and
// its report waits on the device. Nothing is posted.
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/talk/kapy_talk.dart';
import 'package:kapy_notes/ai/talk/talk_audio.dart';
import 'package:kapy_notes/ai/talk/talk_protocol.dart';
import 'package:kapy_notes/ai/talk/talk_socket.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/auth_api.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:material_ui/material_ui.dart';

import '../test/ai/talk/talk_fakes.dart';
import '../test/fake_kapy_ai.dart';
import '../test/support/store_updates.dart';
import '../test/sync/fake_server.dart' show FakeAuth;
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _Store extends LocalStore {
  _Store() : super(fileName: 'device-call.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;

  @override
  void putNow(String key, Object? value) => data[key] = value;
}

/// Signed in enough for the rating card, with no token, so a queued report
/// is never posted. [restore] and [signIn] are never called.
class _OwnerAccount extends Account {
  _OwnerAccount({
    required super.auth,
    required super.syncApi,
    required super.keys,
    required super.notes,
    required super.state,
    required super.store,
    required super.tasks,
    required super.tags,
  });

  static const owner = AccountUser(
    id: 'user-1',
    email: 'sam@example.com',
    emailVerified: true,
    name: 'Sam',
  );

  @override
  AccountUser? get user => owner;

  @override
  String? get token => null;
}

class _Host implements TalkHost {
  @override
  String? get lang => 'en';

  @override
  Map<String, Object?> context(String heard) => const {'notes': []};

  @override
  Future<String?> answered(String question, TalkDone done) async => null;

  @override
  Future<void> heardOnly(String answerId, String heard) async {}
}

/// Counts frames from the device's own sound, and forwards the stream's end,
/// so a microphone that is gone ends the talk.
class _Counting implements TalkAudio {
  _Counting(this.inner);

  final TalkAudio inner;
  int frames = 0;

  /// Frames with a sample that is not silence. A null source stays at zero,
  /// so this is what shows the capture followed a source that has a tone.
  int loud = 0;

  @override
  Future<bool> allowed() => inner.allowed();

  @override
  Future<Stream<Uint8List>> hear() async {
    final sound = await inner.hear();
    return sound.map((frame) {
      frames++;
      if (frame.any((byte) => byte != 0)) loud++;
      return frame;
    });
  }

  @override
  void play(int turn, Uint8List pcm) => inner.play(turn, pcm);

  @override
  void ring(Uint8List? pcm) => inner.ring(pcm);

  @override
  Future<Duration> stop(int turn) => inner.stop(turn);

  @override
  bool get playing => inner.playing;

  @override
  Future<void> close({Uint8List? tone}) => inner.close(tone: tone);

  @override
  void showOutside(TalkOutside state, {required DateTime began}) =>
      inner.showOutside(state, began: began);

  @override
  void hideOutside() => inner.hideOutside();

  @override
  Future<bool> carryOn() => inner.carryOn();

  @override
  Stream<TalkPress> get presses => inner.presses;
}

/// Silence, 20 ms at a time. A Mac runner has no microphone set up for this
/// file, and the call must finish inside the ten-minute drive limit.
class _Silence implements TalkAudio {
  final _sound = StreamController<Uint8List>();
  Timer? _ticks;

  @override
  Future<bool> allowed() async => true;

  @override
  Future<Stream<Uint8List>> hear() async {
    _ticks = Timer.periodic(const Duration(milliseconds: 20), (_) {
      if (!_sound.isClosed) _sound.add(Uint8List(640));
    });
    return _sound.stream;
  }

  @override
  void play(int turn, Uint8List pcm) {}

  @override
  void ring(Uint8List? pcm) {}

  @override
  Future<Duration> stop(int turn) async => Duration.zero;

  @override
  bool get playing => false;

  @override
  Future<void> close({Uint8List? tone}) async {
    _ticks?.cancel();
    if (!_sound.isClosed) await _sound.close();
  }

  @override
  void showOutside(TalkOutside state, {required DateTime began}) {}

  @override
  void hideOutside() {}

  @override
  Future<bool> carryOn() async => true;

  @override
  Stream<TalkPress> get presses => const Stream.empty();
}

class _Calling extends FakeKapyAi {
  _Calling(this.connection) : super(pro: true);

  final FakeConnection connection;
  TalkAudio? sound;

  @override
  KapyTalk? startTalk(
    TalkAudio audio, {
    String? noteId,
    TalkConnector? connect,
    TalkOpening opening = TalkOpening.ask,
  }) {
    final sound = this.sound = Platform.isMacOS ? _Silence() : _Counting(audio);
    final talk = talkShown = KapyTalk(
      connect: () async => connection,
      audio: sound,
      host: _Host(),
      opening: opening,
    )..addListener(notifyListeners);
    talkAbout = noteId;
    unawaited(talk.start());
    notifyListeners();
    return talk;
  }
}

const _usage = {
  'usedSeconds': 240,
  'quotaSeconds': 1800,
  'creditSeconds': 0,
  'resetsAt': '2027-01-01T00:00:00.000Z',
  'period': 'month',
};

const _screenOffFor = Duration(seconds: 120);

void callLine(String line) {
  // Linux prints this on the host. Under flutter drive on a phone, stdout is
  // already bound to the tool's stream and a write throws; the log line is
  // what the harness watches there.
  try {
    stdout.writeln('DEVICE-CALL $line');
    stdout.flush();
  } catch (e) {
    debugPrint('DEVICE-CALL stdout: $e');
  }
  debugPrint('DEVICE-CALL $line');
}

/// The ring is proved from the output, not the log. Silent before the call,
/// sound in both rounds with the trill's gaps at about 1, 3 and 5 seconds,
/// and silent again within a second of the ring stopping.
void _expectAndroidRing(String before, List<String> during, String after) {
  final quiet = _Out(before);
  expect(quiet.voice, isNull, reason: 'a voice track was already playing');
  expect(
    quiet.standby || quiet.wroteMs > 1000 || !quiet.loud,
    isTrue,
    reason: 'the output was not silent before the call: $before',
  );
  var gaps = 0;
  int? firstFrames;
  int? lastFrames;
  for (final reading in during) {
    final out = _Out(reading);
    final voice = out.voice;
    expect(
      voice,
      isNotNull,
      reason: 'the ring track was not playing: $reading',
    );
    expect(out.loud, isTrue, reason: 'the ring was silent: $reading');
    expect(voice!.underruns, 0, reason: 'the ring underran: $reading');
    expect(
      voice.frames,
      greaterThan(0),
      reason: 'the ring played no frames: $reading',
    );
    firstFrames ??= voice.frames;
    lastFrames = voice.frames;
    if (out.hasGap) gaps++;
  }
  expect(
    gaps,
    greaterThanOrEqualTo(2),
    reason: 'the trill gaps were not in the output: $during',
  );
  expect(
    lastFrames!,
    greaterThan(firstFrames!),
    reason: 'the ring track did not keep playing',
  );
  final stopped = _Out(after);
  expect(
    stopped.voice,
    isNull,
    reason: 'the ring was still playing after it stopped: $after',
  );
  expect(
    stopped.settled,
    isTrue,
    reason: 'sound was still coming out after the ring: $after',
  );
}

class _Out {
  _Out(this.raw);

  final String raw;

  late final bool standby = raw.contains('standby=yes');
  late final int wroteMs =
      int.tryParse(RegExp(r'wroteMs=(\d+)').firstMatch(raw)?.group(1) ?? '') ??
      0;
  late final int powerAgeMs =
      int.tryParse(
        RegExp(r'powerAgeMs=(\d+)').firstMatch(raw)?.group(1) ?? '',
      ) ??
      -1;
  late final List<double> power = _powers(raw);
  late final List<_Voice> tracks = _voices(raw);

  double get peak {
    var best = -999.0;
    for (final sample in power) {
      if (sample > best) best = sample;
    }
    return best;
  }

  bool get live => powerAgeMs >= 0 && powerAgeMs < 3000;

  bool get loud => live && peak > -75;

  /// No power line has begun in the last second. This image keeps the last
  /// bursts, so a loud tail is the ring that already ended, not sound still
  /// coming out.
  bool get settled => powerAgeMs < 0 || powerAgeMs >= 1000;

  /// One 50 ms bin at least 12 dB under the peak, after a louder bin. This
  /// image prints the trill's 0.20 s gap as a single bin.
  bool get hasGap {
    if (!loud) return false;
    final quiet = peak - 12;
    var seenLoud = false;
    for (final sample in power) {
      if (sample > quiet) {
        seenLoud = true;
      } else if (seenLoud) {
        return true;
      }
    }
    return false;
  }

  _Voice? get voice {
    for (final track in tracks) {
      if (track.usage == 2 && track.active) return track;
    }
    return null;
  }

  static List<double> _powers(String raw) {
    final found = RegExp(r'power=([^ ]*)').firstMatch(raw)?.group(1) ?? '';
    if (found.isEmpty) return const [];
    return [
      for (final part in found.split(','))
        part == '-inf' ? -999.0 : (double.tryParse(part) ?? -999.0),
    ];
  }

  static List<_Voice> _voices(String raw) {
    final found = RegExp(r'tracks=(\S*)').firstMatch(raw)?.group(1) ?? '';
    if (found.isEmpty) return const [];
    final tracks = <_Voice>[];
    for (final part in found.split(',')) {
      final bits = part.split(':');
      if (bits.length != 4) continue;
      tracks.add(
        _Voice(
          int.parse(bits[0]),
          bits[1] == 'yes',
          int.parse(bits[2]),
          int.parse(bits[3]),
        ),
      );
    }
    return tracks;
  }
}

class _Voice {
  _Voice(this.usage, this.active, this.frames, this.underruns);

  final int usage;
  final bool active;
  final int frames;
  final int underruns;
}

void main() {
  offlineBinding().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  Future<void> wait(int milliseconds) =>
      Future<void>.delayed(Duration(milliseconds: milliseconds));

  testWidgets(
    'a whole made-up call: ring, hello, both ways, aside, end, three stars',
    (tester) async {
      kapyAiAvailable = true;
      if (!Platform.isAndroid && !Platform.isIOS) {
        final ratio = tester.view.devicePixelRatio;
        tester.view.physicalSize = const Size(1280, 800) * ratio;
        addTearDown(tester.view.resetPhysicalSize);
      }

      final store = _Store();
      store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
      final edited = DateTime.now().millisecondsSinceEpoch;
      store.data['notes.v1'] = [
        {
          'id': 'arjun',
          'body': 'Call with Arjun\nPricing page by Friday.',
          'createdAt': edited,
          'updatedAt': edited,
        },
      ];
      final prefs = LayoutPrefs(store)..load();
      prefs.appearance = AppearanceMode.light;
      prefs.markTalkIntroShown();
      final notes = NotesStore(store);
      await notes.load();
      final state = SyncState(store);
      final account = _OwnerAccount(
        auth: FakeAuth(id: 'user-1', email: 'sam@example.com', name: 'Sam'),
        syncApi: (_) => throw StateError('this call does not sign in'),
        keys: KeyStore(InMemorySecureStore()),
        notes: notes,
        state: state,
        store: store,
        tags: TagStore(store),
        tasks: TaskLibrary(
          notes: notes,
          store: store,
          state: state,
          storage: MemoryDocStorage(),
        ),
      );
      addTearDown(account.dispose);
      final connection = FakeConnection();
      final ai = _Calling(connection);

      await tester.pumpWidget(
        KapyNotesApp(
          store: store,
          storeUpdates: quietStoreUpdates(store),
          notes: notes,
          rates: offlineRates(store),
          prefs: prefs,
          shortcuts: ShortcutPrefs(store)..load(),
          kapyAi: ai,
          account: account,
        ),
      );
      await wait(2500);
      callLine('open');

      if (Platform.isAndroid) {
        callLine('grant');
        await wait(3000);
      }

      FocusManager.instance.primaryFocus?.unfocus();
      final back = find.byKey(const ValueKey('note-back'));
      if (back.evaluate().isNotEmpty) {
        await tester.tap(back);
        await wait(800);
      }
      final bar = find.byKey(const ValueKey('kapy-ask-bar'));
      if (bar.evaluate().isNotEmpty) {
        await tester.tap(bar);
      } else {
        await tester.tap(find.byKey(const ValueKey('page-kapy-ai')));
      }
      await wait(1200);
      if (Platform.isLinux && Platform.environment['PULSE_SERVER'] != null) {
        await _preparePrivateSound();
      }
      String? beforeRing;
      if (Platform.isAndroid) {
        expect(
          hostReadsScreens,
          isTrue,
          reason: 'the ring is proved from the sound that comes out',
        );
        beforeRing = await deviceReading('flinger');
        callLine('ring-before $beforeRing');
      }
      await tester.tap(find.byKey(const ValueKey('kapy-talk')));
      await wait(800);
      final talk = ai.talk!;
      expect(talk.stopped, isNull, reason: 'the call ended before it rang');
      expect(find.text('Ringing Kapy…'), findsOneWidget);
      final photo = find.byKey(const ValueKey('kapy-talk-photo'));
      expect(photo, findsOneWidget);
      if (Platform.isMacOS && kDebugMode) await screenshot('call-ringing');
      callLine('ringing');

      if (Platform.isLinux && Platform.environment['PULSE_SERVER'] != null) {
        final ring = await _RingEar.start();
        try {
          final until = DateTime.now().add(const Duration(seconds: 8));
          while ((ring.notes < 4 || ring.spanMs < 2000) &&
              DateTime.now().isBefore(until)) {
            await wait(100);
          }
          callLine(
            'ring-heard notes ${ring.notes} span ${ring.spanMs}ms '
            'peak ${ring.peak}',
          );
          expect(
            ring.peak,
            greaterThan(200),
            reason: 'the ring was not heard on the first output',
          );
          expect(
            ring.notes,
            greaterThanOrEqualTo(4),
            reason: 'the ring was not heard for two rounds',
          );
          expect(
            ring.spanMs,
            greaterThanOrEqualTo(2000),
            reason: 'the ring did not last two rounds',
          );
        } finally {
          await ring.stop();
        }
      }

      final duringRing = <String>[];
      if (Platform.isAndroid) {
        final ringing = DateTime.now();
        for (final at in [1000, 3000, 5000]) {
          final left = at - DateTime.now().difference(ringing).inMilliseconds;
          if (left > 0) await wait(left);
          final reading = await deviceReading('flinger');
          duringRing.add(reading);
          callLine('ring-at ${at}ms $reading');
        }
        final left = 7000 - DateTime.now().difference(ringing).inMilliseconds;
        if (left > 0) await wait(left);
      }

      connection.say({'t': 'ready', 'usage': _usage});
      if (Platform.isAndroid) {
        await wait(1000);
        final after = await deviceReading('flinger');
        callLine('ring-after $after');
        _expectAndroidRing(beforeRing!, duringRing, after);
      }
      connection.say({'t': 'state', 'state': 'speaking'});
      connection.say({
        't': 'say',
        'turn': 1,
        'text': 'Hello. What should we go over?',
      });
      connection.voiceIn.add((turn: 1, pcm: Uint8List(24000 * 2)));
      await wait(600);
      expect(find.textContaining('Hello.'), findsOneWidget);
      callLine('hello');
      expect(
        tester.getRect(photo).right,
        lessThan(
          tester.getTopLeft(find.byKey(const ValueKey('kapy-talk-reads'))).dx,
        ),
      );
      if (Platform.isMacOS && kDebugMode) await screenshot('call-picked-up');
      connection.say({
        't': 'done',
        'turn': 1,
        'reply': 'Hello. What should we go over?',
        'changes': [],
        'newNote': null,
        'actions': [],
        'cut': false,
      });
      connection.say({'t': 'state', 'state': 'listening'});
      await wait(400);

      connection.say({'t': 'partial', 'text': 'What did I promise Arjun'});
      await wait(300);
      connection.say({
        't': 'final',
        'turn': 2,
        'text': 'What did I promise Arjun?',
      });
      connection.say({'t': 'state', 'state': 'thinking'});
      await wait(400);
      connection.say({
        't': 'say',
        'turn': 2,
        'text': 'The pricing page by Friday.',
      });
      connection.voiceIn.add((turn: 2, pcm: Uint8List(24000 * 2)));
      connection.say({'t': 'state', 'state': 'speaking'});
      await wait(500);
      expect(find.textContaining('pricing page'), findsOneWidget);
      callLine('both-ways');
      connection.say({
        't': 'done',
        'turn': 2,
        'reply': 'The pricing page by Friday.',
        'changes': [],
        'newNote': null,
        'actions': [],
        'cut': false,
      });
      connection.say({'t': 'state', 'state': 'listening'});
      await wait(300);
      expect(talk.stopped, isNull, reason: 'the call ended during the talk');

      final close = find.byKey(const ValueKey('kapy-ai-close'));
      if (close.evaluate().isNotEmpty) {
        await tester.tap(close);
      } else {
        await tester.tap(find.byKey(const ValueKey('kapy-talk-type')));
      }
      await wait(800);
      expect(talk.stopped, isNull, reason: 'leaving the talk ended the call');
      if (!Platform.isAndroid && !Platform.isIOS) {
        expect(find.byKey(const ValueKey('kapy-call-strip')), findsOneWidget);
      }
      callLine('aside');

      if (Platform.isAndroid) {
        callLine('screen-off');
        final locked = DateTime.now();
        var last = locked;
        var longestGap = Duration.zero;
        while (DateTime.now().difference(locked) < _screenOffFor) {
          await wait(5000);
          final now = DateTime.now();
          final gap = now.difference(last);
          if (gap > longestGap) longestGap = gap;
          last = now;
          callLine(
            'screen-off ${now.difference(locked).inSeconds}s '
            '${talk.phase.name}',
          );
        }
        expect(
          longestGap,
          lessThan(const Duration(seconds: 20)),
          reason: 'the app was put to sleep with the screen off',
        );
        expect(
          talk.stopped,
          isNull,
          reason: 'the call ended with the screen off',
        );
        callLine('screen-on');
        await wait(2000);

        callLine('gsm-in');
        final until = DateTime.now().add(const Duration(seconds: 15));
        var paused = false;
        while (DateTime.now().isBefore(until)) {
          await wait(500);
          if (talk.pausedForCall ||
              find.text('Paused for your call').evaluate().isNotEmpty) {
            paused = true;
            break;
          }
        }
        callLine(paused ? 'gsm-paused' : 'gsm-not-paused');
        callLine('gsm-end');
        await wait(2000);
        expect(talk.stopped, isNull, reason: 'the phone call ended the talk');
      }

      if (Platform.isLinux && Platform.environment['PULSE_SERVER'] != null) {
        final show = find.byKey(const ValueKey('kapy-call-show'));
        if (show.evaluate().isNotEmpty) {
          await tester.tap(show);
          await wait(800);
        }
        final counting = ai.sound;
        // Listening before the player starts. A null sink's monitor gives
        // nothing until something plays, so the two recordings do not share
        // a clock: what matters is how much of the sentence each one holds.
        final heard = await _Monitors.start();
        try {
          final before = counting is _Counting ? counting.loud : 0;
          heard.from = DateTime.now();
          connection.say({'t': 'state', 'state': 'speaking'});
          connection.say({'t': 'say', 'turn': 3, 'text': 'Still here.'});
          connection.voiceIn.add((turn: 3, pcm: _spokenTone()));
          await wait(2000);
          callLine('device-change');
          final sink = await _pactl(['set-default-sink', 'out_b']);
          expect(sink.exitCode, 0, reason: '${sink.stderr}');
          // The new microphone is the output's own monitor.
          final source = await _pactl(['set-default-source', 'out_b.monitor']);
          expect(source.exitCode, 0, reason: '${source.stderr}');
          String? moved;
          final look = DateTime.now().add(const Duration(seconds: 1));
          while (DateTime.now().isBefore(look)) {
            moved = await _kapySinkName();
            if (moved == 'out_b') break;
            await wait(100);
          }
          callLine('device-sink $moved');
          // The last of the six seconds is heard before we stop listening.
          await wait(4000);
          await heard.stop();
          final first = heard.aLoudMs;
          final rest = heard.bLoudMs;
          callLine(
            'device-split first ${heard.firstLoudMs}ms '
            'a $first ms peak ${heard.aPeak} '
            'b $rest ms peak ${heard.bPeak}',
          );
          expect(
            heard.aPeak,
            greaterThan(200),
            reason: 'Kapy was not heard on the first output',
          );
          expect(
            heard.bPeak,
            greaterThan(200),
            reason: 'the new output stayed silent',
          );
          expect(
            first + rest,
            greaterThan(5000),
            reason: 'the sentence was cut short (${first + rest} ms)',
          );
          expect(
            moved,
            'out_b',
            reason: 'the sentence did not follow the new output',
          );
          final followed = counting is _Counting && counting.loud > before;
          callLine(followed ? 'device-followed' : 'device-silent');
          expect(followed, isTrue, reason: 'the new microphone was not heard');
          expect(
            talk.stopped,
            isNull,
            reason: 'changing the default ended the call',
          );
          await _takeSoundAway();
          callLine('device-gone');
          final until = DateTime.now().add(const Duration(seconds: 8));
          while (talk.stopped == null && DateTime.now().isBefore(until)) {
            await wait(250);
          }
          expect(talk.stopped, TalkStop.noMicrophone);
          expect(
            find.textContaining('No microphone could be opened'),
            findsOneWidget,
          );
          callLine('device-said');
        } finally {
          await heard.stop();
        }
      }

      if (talk.stopped == null) {
        final end = find.byKey(const ValueKey('kapy-call-end'));
        if (end.evaluate().isEmpty) {
          final show = find.byKey(const ValueKey('kapy-call-show'));
          if (show.evaluate().isNotEmpty) {
            await tester.tap(show);
          } else if (bar.evaluate().isNotEmpty) {
            await tester.tap(bar);
          } else {
            await tester.tap(find.byKey(const ValueKey('page-kapy-ai')));
          }
          await wait(800);
        }
        final ending = find.byKey(const ValueKey('kapy-call-end'));
        await tester.tap(
          ending.evaluate().isNotEmpty
              ? ending
              : find.byKey(const ValueKey('kapy-talk-end')),
        );
        await wait(1500);
      }
      expect(talk.stopped, isNotNull);
      callLine('ended');

      for (
        var i = 0;
        i < 20 && find.byKey(const ValueKey('call-star-3')).evaluate().isEmpty;
        i++
      ) {
        await wait(250);
      }
      expect(find.text('How was your call?'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('call-star-3')));
      await wait(400);
      final problem = find.byKey(const ValueKey('call-problem-slow'));
      if (problem.evaluate().isNotEmpty) {
        await tester.tap(problem);
        await wait(200);
      }
      await tester.tap(find.byKey(const ValueKey('call-send')));
      await wait(800);
      final queued = store.read<List<Object?>>('callFeedback.v1.user-1');
      expect(queued, isNotEmpty);
      expect((queued!.first as Map)['stars'], 3);
      callLine('rated');
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );
}

/// The same server ffmpeg sees, with pactl's words in C.
Map<String, String> _pulseEnv() => {
  ...Platform.environment,
  'LC_ALL': 'C',
  'LANG': 'C',
};

Future<ProcessResult> _pactl(List<String> args) =>
    Process.run('pactl', args, environment: _pulseEnv());

/// Quiet microphone and two outputs. The host's sound is not this server.
Future<void> _preparePrivateSound() async {
  await _loadIfMissing('sinks', 'out_a', [
    'module-null-sink',
    'sink_name=out_a',
  ]);
  await _loadIfMissing('sinks', 'out_b', [
    'module-null-sink',
    'sink_name=out_b',
  ]);
  await _loadIfMissing('sources', 'mic_a', [
    'module-null-source',
    'source_name=mic_a',
  ]);
  final sink = await _pactl(['set-default-sink', 'out_a']);
  expect(sink.exitCode, 0, reason: '${sink.stderr}');
  final source = await _pactl(['set-default-source', 'mic_a']);
  expect(source.exitCode, 0, reason: '${source.stderr}');
}

Future<void> _loadIfMissing(String kind, String name, List<String> args) async {
  final listed = await _pactl(['list', 'short', kind]);
  expect(listed.exitCode, 0, reason: '${listed.stderr}');
  final present = '${listed.stdout}'.split('\n').any((line) {
    final parts = line.split('\t');
    return parts.length >= 2 && parts[1] == name;
  });
  if (present) return;
  final loaded = await _pactl(['load-module', ...args]);
  expect(loaded.exitCode, 0, reason: '${args.join(' ')}: ${loaded.stderr}');
}

/// Six seconds of a 300 Hz tone, at the rate Kapy's voice is played.
/// Given to the player all at once; its stdin stays open.
Uint8List _spokenTone() {
  const seconds = 6;
  final samples = talkOutputRate * seconds;
  final bytes = Uint8List(samples * 2);
  final data = ByteData.sublistView(bytes);
  for (var i = 0; i < samples; i++) {
    final sample = (math.sin(2 * math.pi * 300 * i / talkOutputRate) * 12000)
        .round();
    data.setInt16(i * 2, sample, Endian.little);
  }
  return bytes;
}

/// The sink Kapy's player is on, or null when it has no stream.
Future<String?> _kapySinkName() async {
  final inputs = await _pactl(['list', 'sink-inputs']);
  if (inputs.exitCode != 0) return null;
  final sinks = await _pactl(['list', 'short', 'sinks']);
  if (sinks.exitCode != 0) return null;
  final names = <String, String>{};
  for (final line in '${sinks.stdout}'.split('\n')) {
    final parts = line.split('\t');
    if (parts.length >= 2) names[parts[0]] = parts[1];
  }
  String? sink;
  for (final line in '${inputs.stdout}'.split('\n')) {
    final trimmed = line.trim();
    if (trimmed.startsWith('Sink Input #')) {
      sink = null;
    } else if (trimmed.startsWith('Sink:')) {
      sink = names[trimmed.substring('Sink:'.length).trim()];
    } else if (trimmed.contains('Kapy Notes') && sink != null) {
      return sink;
    }
  }
  return null;
}

/// The connecting ring on the first output. One round is two notes, so
/// four notes across two seconds is two rounds. The notes chop 22 times a
/// second; a gap under 80 ms is that chop, not a new note.
class _RingEar {
  _RingEar(this._process);

  final Process _process;
  var peak = 0;
  var notes = 0;
  var _loud = false;
  var _quiet = 0;
  var _seen = 0;
  int? _fourth;
  static const _gap = talkOutputRate * 80 ~/ 1000;

  int get spanMs => (_fourth ?? 0) * 1000 ~/ talkOutputRate;

  static Future<_RingEar> start() async {
    final ear = _RingEar(
      await Process.start('/usr/bin/parec', [
        '--raw',
        '--format=s16le',
        '--rate=$talkOutputRate',
        '--channels=1',
        '-d',
        'out_a.monitor',
      ], environment: _pulseEnv()),
    );
    ear._listen();
    return ear;
  }

  void _listen() {
    unawaited(_process.stderr.drain<void>());
    _process.stdout.listen((chunk) {
      final bytes = Uint8List.fromList(chunk);
      final view = ByteData.sublistView(bytes);
      for (var i = 0; i + 1 < bytes.length; i += 2) {
        _seen++;
        final sample = view.getInt16(i, Endian.little).abs();
        if (sample > peak) peak = sample;
        if (sample > 200) {
          if (!_loud) {
            notes++;
            if (notes == 4 && _fourth == null) _fourth = _seen;
          }
          _loud = true;
          _quiet = 0;
        } else {
          _quiet++;
          if (_quiet >= _gap) _loud = false;
        }
      }
    });
  }

  Future<void> stop() async {
    _process.kill(ProcessSignal.sigterm);
    await _process.exitCode.timeout(
      const Duration(seconds: 2),
      onTimeout: () {
        _process.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// Both monitors, recording from before the player starts.
class _Monitors {
  _Monitors(this._a, this._b);

  final Process _a;
  final Process _b;
  var _stopped = false;

  /// When the tone was handed to Kapy. The first loud sample is measured
  /// from here, because the two monitors do not share a clock.
  DateTime? from;
  int aPeak = 0;
  int bPeak = 0;
  int _aLoud = 0;
  int _bLoud = 0;
  int? firstLoudMs;

  int get aLoudMs => _aLoud * 1000 ~/ talkOutputRate;
  int get bLoudMs => _bLoud * 1000 ~/ talkOutputRate;

  static Future<_Monitors> start() async {
    final monitors = _Monitors(
      await Process.start('/usr/bin/parec', [
        '--raw',
        '--format=s16le',
        '--rate=$talkOutputRate',
        '--channels=1',
        '-d',
        'out_a.monitor',
      ], environment: _pulseEnv()),
      await Process.start('/usr/bin/parec', [
        '--raw',
        '--format=s16le',
        '--rate=$talkOutputRate',
        '--channels=1',
        '-d',
        'out_b.monitor',
      ], environment: _pulseEnv()),
    );
    monitors._listen(monitors._a, onA: true);
    monitors._listen(monitors._b, onA: false);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    return monitors;
  }

  void _listen(Process process, {required bool onA}) {
    unawaited(process.stderr.drain<void>());
    process.stdout.listen((chunk) {
      final bytes = Uint8List.fromList(chunk);
      final view = ByteData.sublistView(bytes);
      var peak = onA ? aPeak : bPeak;
      var loud = onA ? _aLoud : _bLoud;
      for (var i = 0; i + 1 < bytes.length; i += 2) {
        final sample = view.getInt16(i, Endian.little).abs();
        if (sample > peak) peak = sample;
        if (sample > 200) loud++;
      }
      if (onA) {
        aPeak = peak;
        _aLoud = loud;
      } else {
        bPeak = peak;
        _bLoud = loud;
      }
      final began = from;
      if (firstLoudMs == null && peak > 200 && began != null) {
        firstLoudMs = DateTime.now().difference(began).inMilliseconds;
      }
    });
  }

  Future<void> stop() async {
    if (_stopped) return;
    _stopped = true;
    _a.kill(ProcessSignal.sigterm);
    _b.kill(ProcessSignal.sigterm);
    await Future.wait([
      _a.exitCode.timeout(
        const Duration(seconds: 2),
        onTimeout: () {
          _a.kill(ProcessSignal.sigkill);
          return -1;
        },
      ),
      _b.exitCode.timeout(
        const Duration(seconds: 2),
        onTimeout: () {
          _b.kill(ProcessSignal.sigkill);
          return -1;
        },
      ),
    ]);
    // What parec already wrote is still on its way to the listener.
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// Unloads every source and sink on the private server, so the capture
/// ends and a new open of the default fails.
Future<void> _takeSoundAway() async {
  final listed = await _pactl(['list', 'short', 'modules']);
  expect(listed.exitCode, 0, reason: '${listed.stderr}');
  for (final line in '${listed.stdout}'.split('\n')) {
    final parts = line.split('\t');
    if (parts.length < 2) continue;
    if (parts[1] != 'module-null-sink' && parts[1] != 'module-null-source') {
      continue;
    }
    final unloaded = await _pactl(['unload-module', parts[0]]);
    expect(unloaded.exitCode, 0, reason: '${unloaded.stderr}');
  }
}
