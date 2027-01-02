// Calls that carry on (KAP-1003): a talk in the whole app, against a local
// server with stand-in voices, over a network that can be switched off (the
// carry-on run's proxy, controlled at KAPYNOTES_TALK_CONTROL).
//
// On a computer, with KAPYNOTES_TALK_MIC playing the person's clips into a
// virtual microphone: a question; a minute of silence, which pauses the talk,
// then speech, which carries it on by itself; the network off for 5 s while
// Kapy speaks, and for 30 s while the person speaks, each rejoined; End, and
// one chat holds the talk.
//
// On an emulator, whose microphone hears nothing and whose server's
// stand-in listener speaks on a clock: a first answer; the screen off for
// five minutes ("carry-on lock" / "carry-on unlock", acted on by the run's
// host); Wi-Fi off, so the phone moves to mobile data ("carry-on wifi-off" /
// "carry-on wifi-on"), rejoined at once; End.
//
// Not named *_test.dart, so the Mac and phone runs leave it alone.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_ai_controller.dart';
import 'package:kapy_notes/ai/talk/kapy_talk.dart';
import 'package:kapy_notes/ai/talk/talk_audio.dart';
import 'package:kapy_notes/ai/talk/talk_socket.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:material_ui/material_ui.dart';

import '../test/ai/ai_fakes.dart';
import 'rates_support.dart';
import 'screenshot.dart';

const _server = String.fromEnvironment('KAPYNOTES_TALK_SERVER');
const _token = String.fromEnvironment('KAPYNOTES_TALK_TOKEN');
const _clips = String.fromEnvironment('KAPYNOTES_TALK_CLIPS');
const _mic = String.fromEnvironment('KAPYNOTES_TALK_MIC');
const _control = String.fromEnvironment('KAPYNOTES_TALK_CONTROL');
const _hostFile = String.fromEnvironment('KAPYNOTES_TALK_HOST_DONE');

void _mark(String step, [Object turn = '-']) =>
    debugPrint('timing $step $turn ${DateTime.now().millisecondsSinceEpoch}');

/// Every turn whose voice played, asides included.
final played = <int>{};

/// The controller, with each talk's sound and phase timed.
class _TimedKapyAi extends KapyAiController {
  _TimedKapyAi({
    required super.store,
    required super.notes,
    required super.device,
    super.billing,
    super.token,
    super.client,
    super.secrets,
    super.codex,
    super.claudeCode,
    super.apiBaseUrl,
    super.library,
    super.markdownNote,
    super.deviceId,
    super.talkLanguage,
  });

  @override
  KapyTalk startTalk(
    TalkAudio audio, {
    String? noteId,
    TalkConnector? connect,
    TalkOpening opening = TalkOpening.ask,
  }) {
    final talk = super.startTalk(
      _TimedAudio(audio),
      noteId: noteId,
      connect: connect,
      opening: opening,
    );
    var phase = talk.phase;
    var down = false;
    talk.addListener(() {
      if (talk.turnedDown != down) {
        down = talk.turnedDown;
        _mark(down ? 'app-duck' : 'app-unduck');
      }
      if (talk.phase == phase) return;
      phase = talk.phase;
      _mark('app-${phase.name}');
    });
    return talk;
  }
}

/// A talk's sound, timed: when the microphone first hears sound and when
/// it goes quiet, Kapy's first sound of each turn, and each stop.
class _TimedAudio implements TalkAudio {
  _TimedAudio(this._audio);

  final TalkAudio _audio;
  final _played = played;

  @override
  Future<bool> allowed() => _audio.allowed();

  @override
  Future<Stream<Uint8List>> hear() async {
    var loud = false;
    var lastLoud = 0;
    return (await _audio.hear()).map((pcm) {
      // A frame from the platform may start at an odd byte.
      final bytes = ByteData.sublistView(pcm);
      final count = pcm.length ~/ 2;
      var sum = 0.0;
      for (var at = 0; at < count; at++) {
        final sample = bytes.getInt16(at * 2, Endian.little);
        sum += sample * sample;
      }
      final rms = math.sqrt(sum / math.max(1, count));
      final now = DateTime.now().millisecondsSinceEpoch;
      if (rms > 500) {
        if (!loud) _mark('app-mic-loud');
        loud = true;
        lastLoud = now;
      } else if (loud && now - lastLoud > 250) {
        loud = false;
        debugPrint('timing app-mic-quiet - $lastLoud');
      }
      return pcm;
    });
  }

  @override
  void play(int turn, Uint8List pcm) {
    if (_played.add(turn)) _mark('app-first-sound', turn);
    _audio.play(turn, pcm);
  }

  @override
  void ring(Uint8List? pcm) => _audio.ring(pcm);

  @override
  Future<Duration> stop(int turn) {
    _mark('app-stop', turn);
    return _audio.stop(turn);
  }

  @override
  bool get playing => _audio.playing;

  @override
  Future<void> close({Uint8List? tone}) => _audio.close(tone: tone);

  @override
  void showOutside(TalkOutside state, {required DateTime began}) =>
      _audio.showOutside(state, began: began);

  @override
  void hideOutside() => _audio.hideOutside();

  @override
  Future<bool> carryOn() => _audio.carryOn();

  @override
  Stream<TalkPress> get presses => _audio.presses;
}

final _usage = {
  'used': 3,
  'limit': 500,
  'remaining': 497,
  'resetsAt': DateTime.utc(2027).toIso8601String(),
};

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  Future<void> wait(int milliseconds) =>
      Future<void>.delayed(Duration(milliseconds: milliseconds));

  testWidgets('a call that carries on', (tester) async {
    expect(_server, isNotEmpty, reason: 'KAPYNOTES_TALK_SERVER');
    expect(_token, isNotEmpty, reason: 'KAPYNOTES_TALK_TOKEN');
    kapyAiAvailable = true;

    final store = MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final notes = NotesStore(store);
    final tags = TagStore(store);
    final prefs = LayoutPrefs(store)..load();
    prefs.appearance = AppearanceMode.light;
    await notes.load();
    await tags.load();
    notes
      ..create(
        body:
            'Lisbon trip\nFri 15 to Tue 19 Jan. Four nights in Alfama.\n'
            '- [ ] Book the Sintra train tickets\n'
            '- [ ] Ask Ana which Sintra palace to skip\n- [x] Flights',
      )
      ..create(
        body:
            'Call with Arjun\nPricing page by Friday, annual plan shown first.\n'
            'His first invoice can be split over two months.\n- [x] Send the deck',
      );
    // Tasks, as the app has them, so a task Kapy adds gets its day and time.
    final tasks = TaskLibrary(
      notes: notes,
      store: store,
      storage: MemoryDocStorage(),
    );
    await tasks.reconcileNow();
    addTearDown(tasks.dispose);
    final ai = _TimedKapyAi(
      store: store,
      notes: notes,
      device: FakeDeviceModel(),
      billing: await billingOn(pro: true),
      token: () => _token,
      client: MockClient(
        (request) async => http.Response(jsonEncode(_usage), 200),
      ),
      secrets: InMemorySecureStore(),
      codex: FakeLocalTool(KapyAccountKind.codex),
      claudeCode: FakeLocalTool(KapyAccountKind.claudeCode),
      apiBaseUrl: Uri.parse('$_server/'),
      library: McpLibrary(
        notes: notes,
        engine: CalcEngine.new,
        canCreate: () => true,
      ),
      markdownNote: () => true,
      deviceId: () => 'film-device',
      talkLanguage: () => 'en',
    );
    addTearDown(ai.dispose);

    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: ShortcutPrefs(store)..load(),
        tags: tags,
        tasks: tasks,
        kapyAi: ai,
      ),
    );
    await wait(2500);

    // A phone opens on a note: back to the list, where the bar is.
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
    await wait(900);
    await tester.tap(find.byKey(const ValueKey('kapy-talk')));
    await wait(2500);
    await screenshot('talk-first-time');
    await tester.tap(find.byKey(const ValueKey('kapy-talk-intro-start')));
    await wait(600);

    KapyTalk talk() => ai.talk!;
    Future<void> until(
      bool Function() met,
      String what, {
      int ms = 45000,
    }) async {
      for (var waited = 0; !met(); waited += 100) {
        if (waited >= ms) fail('waited ${ms ~/ 1000} s for $what');
        if (talk().stopped != null) fail('the talk stopped: ${talk().stopped}');
        await wait(100);
      }
    }

    int answered() =>
        talk().lines.where((line) => line.kapy && line.text.isNotEmpty).length;

    Future<Process?> say(String clip) async {
      if (_mic.isEmpty) return null;
      final file = Directory(_clips).listSync().whereType<File>().firstWhere(
        (f) => f.uri.pathSegments.last.startsWith(clip),
      );
      _mark('clip-start', clip);
      final process = await Process.start('ffmpeg', [
        '-nostdin',
        '-hide_banner',
        '-loglevel',
        'error',
        '-re',
        '-i',
        file.path,
        '-buffer_duration',
        '40',
        '-f',
        'pulse',
        '-device',
        _mic,
        'person',
      ]);
      unawaited(process.exitCode.then((_) => _mark('clip-end', clip)));
      return process;
    }

    Future<void> network(bool on) async {
      final client = HttpClient();
      try {
        final request = await client.getUrl(
          Uri.parse('$_control/${on ? 'pass' : 'block'}'),
        );
        await (await request.close()).drain<void>();
      } finally {
        client.close();
      }
      _mark(on ? 'network-on' : 'network-off');
    }

    /// Asks the run's host to act, and waits for it to say it has.
    Future<void> host(String what) async {
      debugPrint('carry-on $what');
      for (var waited = 0; waited < 60000; waited += 250) {
        await wait(250);
        if (await _hostSaid(what)) return;
      }
      fail('the host never did $what');
    }

    var reconnects = 0;
    var wasReconnecting = false;
    final watched = talk();
    watched.addListener(() {
      if (watched.reconnecting && !wasReconnecting) {
        reconnects++;
        _mark('app-reconnecting');
      } else if (!watched.reconnecting && wasReconnecting) {
        _mark('app-rejoined');
      }
      wasReconnecting = watched.reconnecting;
    });

    await until(() => talk().phase == TalkPhase.listening, 'listening');
    await wait(800);

    if (_mic.isNotEmpty) {
      // A question, answered.
      await (await say('1-'))?.exitCode;
      await until(() => answered() >= 1, 'Kapy to answer the first question');
      await until(() => talk().phase == TalkPhase.listening, 'Kapy to finish');
      await screenshot('carry-on-answered');

      // A minute of silence: the talk pauses for it, then speech carries it
      // on by itself, with no tap.
      final silent = DateTime.now();
      await until(
        () => talk().phase == TalkPhase.paused,
        'the talk to pause',
        ms: 45000,
      );
      _mark('app-paused-quiet');
      await screenshot('carry-on-paused');
      final left = 60000 - DateTime.now().difference(silent).inMilliseconds;
      if (left > 0) await wait(left);
      expect(talk().phase, TalkPhase.paused);
      final spoke = DateTime.now();
      final second = await say('2-');
      await until(
        () => talk().phase != TalkPhase.paused,
        'speech to carry the talk on',
        ms: 6000,
      );
      debugPrint(
        'carried on by voice after '
        '${DateTime.now().difference(spoke).inMilliseconds} ms',
      );
      await second?.exitCode;
      await until(() => answered() >= 2, 'Kapy to answer after the pause');
      await until(() => talk().phase == TalkPhase.listening, 'Kapy to finish');

      // The network off for 5 s while Kapy speaks.
      await (await say('3-'))?.exitCode;
      await until(() => talk().phase == TalkPhase.speaking, 'Kapy to speak');
      await wait(1500);
      await network(false);
      await wait(5000);
      await network(true);
      await until(() => !talk().reconnecting, 'the talk to rejoin');
      await until(() => answered() >= 3, 'Kapy to finish the answer');
      await until(() => talk().phase == TalkPhase.listening, 'Kapy to finish');
      await screenshot('carry-on-after-5-s');

      // The network off for 30 s while the person speaks: rejoined, and Kapy
      // asks for the words the gap took.
      final turnsBefore = {...played};
      final cut = await say('4-');
      await wait(1200);
      await network(false);
      await until(() => talk().reconnecting, 'the talk to notice', ms: 8000);
      await screenshot('carry-on-reconnecting');
      await wait(30000);
      await network(true);
      await until(() => !talk().reconnecting, 'the talk to rejoin');
      await cut?.exitCode;
      final lineTurns = {for (final line in talk().lines) line.turn};
      await until(
        () => played.difference(turnsBefore).any((t) => !lineTurns.contains(t)),
        'Kapy to ask for the words again',
        ms: 10000,
      );
      debugPrint('asked to say it again');
      await until(() => talk().phase == TalkPhase.listening, 'listening');
      await wait(1500);
      await (await say('4-'))?.exitCode;
      await until(() => answered() >= 4, 'Kapy to answer the words said again');
      await until(() => talk().phase == TalkPhase.listening, 'Kapy to finish');
      expect(reconnects, greaterThanOrEqualTo(2));
    } else {
      // An emulator: a first answer from the clock-driven listener.
      await until(() => answered() >= 1, 'Kapy to answer', ms: 60000);
      await until(() => talk().phase == TalkPhase.listening, 'Kapy to finish');

      // Five minutes with the screen off: the talk is still there after.
      await host('lock');
      await wait(5 * 60 * 1000);
      await host('unlock');
      await wait(3000);
      expect(
        talk().stopped,
        isNull,
        reason: 'the talk ended with the screen off',
      );
      debugPrint('after five minutes locked: ${talk().phase.name}');
      await screenshot('carry-on-after-lock');

      // Wi-Fi off: mobile data takes over, and the talk rejoins at once.
      final before = reconnects;
      await host('wifi-off');
      await until(() => reconnects > before, 'the network change', ms: 15000);
      await until(() => !talk().reconnecting, 'the talk to rejoin', ms: 30000);
      debugPrint('rejoined on mobile data');
      await host('wifi-on');
      await wait(5000);
      expect(talk().stopped, isNull);
    }

    for (final line in talk().lines) {
      debugPrint(
        'line ${line.turn} ${line.kapy ? 'kapy' : 'person'}'
        '${line.cut ? ' cut' : ''}: ${line.text}',
      );
    }
    await tester.tap(find.byKey(const ValueKey('kapy-talk-end')));
    _mark('end-tapped');
    await wait(2000);
    expect(ai.talk, isNull);
    final kept = ai.chats.where((chat) => chat.talk != null).toList();
    expect(kept, hasLength(1), reason: 'one chat holds the whole talk');
    for (final m in kept.single.messages) {
      debugPrint('kept ${m.role.name}: ${m.text}');
    }
    await screenshot('carry-on-ended');
    await wait(3000);
  });
}

/// Whether the run's host wrote that it did [what].
Future<bool> _hostSaid(String what) async {
  if (_hostFile.isNotEmpty) {
    final file = File(_hostFile);
    return file.existsSync() && file.readAsLinesSync().contains(what);
  }
  // An emulator reads the host's word from the control port.
  final client = HttpClient();
  try {
    final request = await client.getUrl(Uri.parse('$_control/said/$what'));
    final response = await request.close();
    final text = await response
        .transform(const SystemEncoding().decoder)
        .join();
    return text.trim() == 'yes';
  } on Object {
    return false;
  } finally {
    client.close();
  }
}
