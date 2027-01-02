// A made-up talk with Kapy on a phone and the Mac (KAP-1003): the whole app
// with a talk that answers from this test, never from a server, and the
// device's own talk sound under it, so the native code behind a talk runs:
// the microphone and Kapy's voice through it, and the talk shown outside
// the app (Android's notification, the iPhone's Live Activity).
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/phone_talk_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
//
// Where tool/ci/phone_screenshots.sh is the host, the phone is locked the
// moment Call is pressed, before the talk's sound has started, and stays
// locked for over two minutes; the app's own clock, said in the run's log
// every five seconds, shows it kept going, and the lock screen shows the
// talk. Then one question and its answer, the speed list and Mute, filmed
// as phone-talk.mp4 unless the run counts (PHONE_REPEAT). A card over the
// app says the talk is made up. Kapy's voice is silence.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/talk/channel_talk_audio.dart';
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
import 'package:material_ui/material_ui.dart';

import '../test/ai/talk/talk_fakes.dart';
import '../test/fake_kapy_ai.dart';
import '../test/support/store_updates.dart';
import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'phone-talk-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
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

/// The device's own talk sound, with what its microphone hears counted and
/// dropped: the talk hears silence, 20 ms of it at a time, so nothing the
/// room says turns Kapy down. Without [device] (the Mac, whose runner has no microphone set up
/// for this file) only the talk's words show.
class _MadeUpAudio implements TalkAudio {
  _MadeUpAudio(this.device);

  final TalkAudio? device;
  final _silence = StreamController<Uint8List>.broadcast();
  StreamSubscription<Uint8List>? _heard;
  Timer? _ticks;
  int frames = 0;

  @override
  Future<bool> allowed() async => true;

  @override
  Future<Stream<Uint8List>> hear() async {
    final device = this.device;
    if (device != null) {
      try {
        _heard = (await device.hear()).listen((_) => frames++);
        hostLog('talk-native: the microphone opened');
      } on Object catch (error) {
        hostLog('talk-native: the microphone did not open: $error');
      }
    }
    _ticks = Timer.periodic(
      const Duration(milliseconds: 20),
      (_) => _silence.add(Uint8List(640)),
    );
    return _silence.stream;
  }

  @override
  void play(int turn, Uint8List pcm) => device?.play(turn, pcm);

  @override
  void ring(Uint8List? pcm) => device?.ring(pcm);

  @override
  Future<Duration> stop(int turn) async =>
      await device?.stop(turn) ?? Duration.zero;

  @override
  bool get playing => device?.playing ?? false;

  @override
  Future<void> close({Uint8List? tone}) async {
    _ticks?.cancel();
    await _heard?.cancel();
    await _silence.close();
    await device?.close(tone: tone);
  }

  @override
  void showOutside(TalkOutside state, {required DateTime began}) =>
      device?.showOutside(state, began: began);

  @override
  void hideOutside() => device?.hideOutside();

  @override
  Future<bool> carryOn() async => await device?.carryOn() ?? true;

  @override
  Stream<TalkPress> get presses => device?.presses ?? const Stream.empty();
}

class _TalkingKapyAi extends FakeKapyAi {
  _TalkingKapyAi(this.connection, {required this.native}) : super(pro: true);

  final FakeConnection connection;
  final bool native;
  _MadeUpAudio? audio;

  @override
  KapyTalk? startTalk(
    TalkAudio audio, {
    String? noteId,
    TalkConnector? connect,
    TalkOpening opening = TalkOpening.ask,
  }) {
    final sound = this.audio = _MadeUpAudio(
      native && audio is ChannelTalkAudio ? audio : null,
    );
    final talk = talkShown = KapyTalk(
      connect: () async => connection,
      audio: sound,
      host: _Host(),
      opening: opening,
    );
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

/// Says that the talk on screen is made up, over the whole app.
class _MadeUpCard extends StatelessWidget {
  const _MadeUpCard();

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Align(
      alignment: const Alignment(0, 0.3),
      child: Padding(
        padding: EdgeInsets.zero,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xE6171717),
            borderRadius: BorderRadius.circular(14),
          ),
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: Text(
              'A made-up talk for this film: no real voice',
              style: TextStyle(
                color: Color(0xFFFFFFFF),
                fontSize: 13,
                decoration: TextDecoration.none,
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// How long the phone stays locked: longer than a phone gives an app with
/// no sound going before it puts it to sleep.
const _lockedFor = Duration(seconds: 130);

/// [action] by the run's host, with how long it took in the log, so a slow
/// host is told from a sleeping app.
Future<String?> act(String action) async {
  final started = DateTime.now();
  hostLog('host: $action…');
  final error = await deviceAction(action, timeout: const Duration(minutes: 6));
  hostLog(
    'host: $action ${error ?? 'done'} in '
    '${DateTime.now().difference(started).inMilliseconds} ms',
  );
  return error;
}

void main() {
  offlineBinding().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  Future<void> wait(int milliseconds) =>
      Future<void>.delayed(Duration(milliseconds: milliseconds));

  testWidgets('a made-up talk: a question, its answer, speed, Mute, locked', (
    tester,
  ) async {
    kapyAiAvailable = true;
    final phone = Platform.isIOS || Platform.isAndroid;
    // The phone's own sound only where the host grants the microphone first:
    // an iPhone's before the app starts, an emulator's now.
    final native = phone && hostReadsScreens;
    if (native && Platform.isAndroid) {
      expect(await deviceAction('grant'), isNull, reason: 'the microphone');
    }

    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final edited = DateTime.now().millisecondsSinceEpoch;
    store.data['notes.v1'] = [
      {
        'id': 'arjun',
        'body':
            'Call with Arjun\nPricing page by Friday, annual plan shown first.\n'
            'His first invoice can be split over two months.\n- [x] Send the deck',
        'createdAt': edited,
        'updatedAt': edited,
      },
    ];
    final prefs = LayoutPrefs(store)..load();
    prefs.appearance = AppearanceMode.light;
    prefs.markTalkIntroShown();
    final notes = NotesStore(store);
    await notes.load();
    final connection = FakeConnection();
    final ai = _TalkingKapyAi(connection, native: native);

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          children: [
            KapyNotesApp(
              store: store,
              storeUpdates: quietStoreUpdates(store),
              notes: notes,
              rates: offlineRates(store),
              prefs: prefs,
              shortcuts: ShortcutPrefs(store)..load(),
              kapyAi: ai,
            ),
            const _MadeUpCard(),
          ],
        ),
      ),
    );
    await wait(2500);
    hostLog('PHONE-TALK the app is open');

    var filmed = false;
    var deviceShots = true;
    FocusManager.instance.primaryFocus?.unfocus();
    final back = find.byKey(const ValueKey('note-back'));
    if (back.evaluate().isNotEmpty) {
      await tester.tap(back);
      await wait(1200);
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
    expect(talk.stopped, isNull);
    final photo = find.byKey(const ValueKey('kapy-talk-photo'));
    expect(photo, findsOneWidget);
    await screenshot('phone-talk-ringing');
    if (native) {
      // Pocketed the moment Call is pressed, before the first word: the
      // phone locks while the talk's sound is still starting, as a cold
      // phone's first call may.
      final lock = await act('lock');
      bool inFront() =>
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
      for (var i = 0; lock == null && inFront() && i < 10; i++) {
        await wait(1000);
      }
      // The server answers while the phone is locked.
      connection.say({'t': 'ready', 'usage': _usage});
      connection.say({'t': 'state', 'state': 'listening'});
      if (lock == null && !inFront()) {
        // Locked for over two minutes, as in a pocket. The app's own clock
        // goes on only while the phone keeps it awake: a talk put to sleep
        // shows as a gap here, and as nothing in the run's log.
        final locked = DateTime.now();
        var last = locked;
        var longestGap = Duration.zero;
        while (DateTime.now().difference(locked) < _lockedFor) {
          await wait(5000);
          final now = DateTime.now();
          final gap = now.difference(last);
          if (gap > longestGap) longestGap = gap;
          last = now;
          hostLog(
            'talk-native: locked ${now.difference(locked).inSeconds} s, '
            '${ai.audio?.frames} microphone frames, talk ${talk.phase.name}',
          );
        }
        expect(
          longestGap,
          lessThan(const Duration(seconds: 20)),
          reason: 'the app was put to sleep while locked',
        );
        await act('wake');
        await wait(3000);
        if (Platform.isIOS) {
          await act('allow');
          await wait(3000);
          await act('wake');
        }
        await wait(6000);
        try {
          await deviceShot('phone-talk-lock-screen');
        } on StateError catch (error) {
          hostLog('No lock screen shot: $error');
        }
        await act('unlock');
      } else {
        // A run that never locked the phone says nothing about a locked
        // talk, so it fails here, naming why, rather than further on.
        fail(
          'the host did not lock the phone: ${lock ?? 'the app stayed in front'}',
        );
      }
      await act('back');
      for (var i = 0; i < 30 && !inFront(); i++) {
        await wait(1000);
      }
      await wait(1500);
      expect(talk.stopped, isNull, reason: 'the talk ended while away');
      hostLog('talk-native: ${ai.audio?.frames} microphone frames heard');
    } else {
      connection.say({'t': 'ready', 'usage': _usage});
      connection.say({'t': 'state', 'state': 'listening'});
    }
    // Filmed from here, the talk on screen: a simulator filming is slow,
    // so the lock above isn't in it.
    filmed = phone && await act('record:phone-talk') == null;
    // On an iPhone simulator the host reads its screen slowly while a talk's
    // sound runs, so the talk's own pictures stand for it there; the lock
    // screen above is the one the host reads.
    deviceShots = !Platform.isIOS;
    await wait(1800);
    hostLog('PHONE-TALK listening');
    expect(
      tester.getRect(photo).right,
      lessThan(
        tester.getTopLeft(find.byKey(const ValueKey('kapy-talk-reads'))).dx,
      ),
    );
    await screenshot('phone-talk-listening', device: deviceShots);

    for (final words in [
      'What did I',
      'What did I promise',
      'What did I promise Arjun',
    ]) {
      connection.say({'t': 'partial', 'text': words});
      await wait(450);
    }
    connection.say({
      't': 'final',
      'turn': 1,
      'text': 'What did I promise Arjun?',
    });
    connection.say({'t': 'state', 'state': 'thinking'});
    await wait(900);
    const reply =
        'The pricing page by Friday, with the annual plan shown first. '
        'And his first invoice can be split over two months.';
    connection.say({
      't': 'say',
      'turn': 1,
      'text': 'The pricing page by Friday, with the annual plan shown first.',
    });
    // Five seconds of Kapy's voice, as silence: 24 kHz, 16-bit.
    connection.voiceIn.add((turn: 1, pcm: Uint8List(24000 * 2 * 5)));
    connection.say({'t': 'state', 'state': 'speaking'});
    await wait(2200);
    connection.say({
      't': 'say',
      'turn': 1,
      'text': 'And his first invoice can be split over two months.',
    });
    await wait(1500);
    hostLog('PHONE-TALK speaking');
    await screenshot('phone-talk-speaking', device: deviceShots);
    await wait(1300);
    connection.say({
      't': 'done',
      'turn': 1,
      'reply': reply,
      'changes': [],
      'newNote': null,
      'actions': [],
      'cut': false,
    });
    connection.say({'t': 'state', 'state': 'listening'});
    await wait(1500);

    await tester.tap(find.byKey(const ValueKey('kapy-talk-speed')));
    await wait(1200);
    hostLog('PHONE-TALK speeds');
    await screenshot('phone-talk-speeds', device: deviceShots);
    await tester.tap(find.byKey(const ValueKey('kapy-talk-speed-1.25')));
    await wait(1200);
    expect(talk.speed, 1.25);
    await tester.tap(find.byKey(const ValueKey('kapy-talk-mute')));
    await wait(1500);
    expect(talk.muted, isTrue);
    hostLog('PHONE-TALK muted');
    await screenshot('phone-talk-muted', device: deviceShots);
    await tester.tap(find.byKey(const ValueKey('kapy-talk-mute')));
    await wait(1000);

    await tester.tap(find.byKey(const ValueKey('kapy-talk-end')));
    await wait(2000);
    if (filmed) {
      debugPrint('film: ${await deviceAction("record-stop") ?? "saved"}');
    }
    hostLog('PHONE-TALK ended');
    await screenshot('phone-talk-ended');
  });
}
