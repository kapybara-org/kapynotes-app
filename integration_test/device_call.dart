// A whole made-up call, on the three systems a store or desktop build ships
// to, against no server and no voice key. Not named *_test.dart, so the
// default Mac suite and Phones do not pick it up.
//
//   Linux:  PULSE_SERVER must name a private server. The harness changes
//           nothing of the host's sound.
//   Android: the harness watches stdout for DEVICE-CALL lines.
//   Mac:     flutter drive --target integration_test/device_call.dart -d macos
//
// The account has a user id and a null token, so the rating card opens and
// its report waits on the device. Nothing is posted.
import 'dart:async';
import 'dart:io';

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
/// so a Linux device change that will not reopen ends the talk.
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
      await tester.tap(find.byKey(const ValueKey('kapy-talk')));
      await wait(800);
      final talk = ai.talk!;
      expect(talk.stopped, isNull, reason: 'the call ended before it rang');
      expect(find.text('Ringing Kapy…'), findsOneWidget);
      callLine('ringing');

      connection.say({'t': 'ready', 'usage': _usage});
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
        final counting = ai.sound;
        final before = counting is _Counting ? counting.loud : 0;
        final other = await _signalSource();
        expect(other, isNotNull, reason: 'the private server has no tone');
        callLine('device-change $other');
        final switched = await Process.run('pactl', [
          'set-default-source',
          other!,
        ], environment: _pulseEnv());
        expect(switched.exitCode, 0, reason: '${switched.stderr}');
        await wait(4000);
        final followed = counting is _Counting && counting.loud > before;
        final said = talk.stopped == TalkStop.noMicrophone;
        callLine(
          followed
              ? 'device-followed'
              : said
              ? 'device-said'
              : 'device-silent',
        );
        expect(
          followed || said,
          isTrue,
          reason: 'a device change left the call silent',
        );
        if (said) {
          expect(
            find.textContaining('No microphone could be opened'),
            findsOneWidget,
          );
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

/// A source with a tone, so silence from the old device cannot look like a
/// follow. Loaded on the private server; the host's sound is not this one.
Future<String?> _signalSource() async {
  final env = _pulseEnv();
  final loaded = await Process.run('pactl', [
    'load-module',
    'module-sine-source',
    'source_name=kapy_proof',
    'frequency=440',
  ], environment: env);
  if (loaded.exitCode == 0 || '${loaded.stderr}'.contains('kapy_proof')) {
    return 'kapy_proof';
  }
  final sources = await Process.run('pactl', [
    'list',
    'short',
    'sources',
  ], environment: env);
  if (sources.exitCode != 0) return null;
  for (final line in '${sources.stdout}'.split('\n')) {
    final parts = line.split('\t');
    if (parts.length < 2) continue;
    final name = parts[1].trim();
    if (name == 'kapy_proof' || name == 'mic_b') return name;
  }
  return null;
}
