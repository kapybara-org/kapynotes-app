// A whole talk with Kapy in the whole app, against a local server with
// talking on: the real socket and the device's own sound. Run by the talk
// film (KAP-1003), which starts the server with a made-up Pro account and
// plays a person's recorded questions into a virtual microphone:
//
//   flutter test integration_test/talk_film.dart -d linux \
//     --dart-define=KAPYNOTES_TALK_SERVER=http://127.0.0.1:58285 \
//     --dart-define=KAPYNOTES_TALK_TOKEN=<token> \
//     --dart-define=KAPYNOTES_TALK_CLIPS=<folder of 16 kHz mono 1-…wav to 4-…wav> \
//     --dart-define=KAPYNOTES_TALK_MIC=<PulseAudio sink the microphone hears>
//
// Without KAPYNOTES_TALK_MIC (an emulator, whose microphone hears nothing)
// it plays nothing, and the server's stand-in listener speaks on a clock.
//
// Not named *_test.dart, so the Mac and phone runs leave it alone: it needs
// the server. Four turns: a question about a note; a task added, and its
// card's Undo tapped; a long answer, and the person cutting in on it. Then
// End, and the talk is one chat with all four.
//
// Each step's time is printed as "timing <step> <turn> <ms since epoch>",
// for the film's table of where a turn's time goes: the clips played, the
// microphone hearing sound and going quiet, the phase, Kapy's first sound
// handed to the speaker, and each stop.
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
import 'package:kapy_notes/data/task_index.dart';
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

void _mark(String step, [Object turn = '-']) =>
    debugPrint('timing $step $turn ${DateTime.now().millisecondsSinceEpoch}');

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
  final _played = <int>{};

  @override
  Future<bool> allowed() => _audio.allowed();

  @override
  Future<Stream<Uint8List>> hear() async {
    var loud = false;
    var lastLoud = 0;
    return (await _audio.hear()).map((pcm) {
      final samples = pcm.buffer.asInt16List(
        pcm.offsetInBytes,
        pcm.length ~/ 2,
      );
      var sum = 0.0;
      for (final sample in samples) {
        sum += sample * sample;
      }
      final rms = math.sqrt(sum / math.max(1, samples.length));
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

  testWidgets('a whole talk: a question, a task with Undo, a cut-in, End', (
    tester,
  ) async {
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

    Future<void> turn(String clip, int before) async {
      await until(() => talk().phase == TalkPhase.listening, 'listening');
      await wait(800);
      final playing = await say(clip);
      await playing?.exitCode;
      await until(() => answered() > before, 'Kapy to answer $clip');
      await until(
        () => talk().phase == TalkPhase.listening,
        'Kapy to finish $clip',
      );
    }

    await turn('1-', 0);
    await screenshot('talk-answered');
    await wait(2500);

    await turn('2-', 1);
    await until(
      () => find.byKey(const ValueKey('kapy-ai-undo')).evaluate().isNotEmpty,
      'the task card',
      ms: 10000,
    );
    bool inNote() => notes.allNotes.any(
      (note) => note.body.contains('Send Arjun the pricing page'),
    );
    expect(inNote(), isTrue);
    // Tomorrow at nine, as Kapy said: the task's time, not only its words.
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    final timed = tasks.index.entries.where(
      (entry) => entry.words.v == wordsDigest('Send Arjun the pricing page'),
    );
    expect(timed.single.time.v?.day, tomorrow);
    expect(timed.single.time.v?.minute, 9 * 60);
    await screenshot('talk-task-added');
    await wait(3500);
    await tester.tap(find.byKey(const ValueKey('kapy-ai-undo')));
    await wait(3000);
    expect(inNote(), isFalse);
    await screenshot('talk-task-undone');

    await until(() => talk().phase == TalkPhase.listening, 'listening');
    await wait(800);
    final long = await say('3-');
    await long?.exitCode;
    await until(() => talk().phase == TalkPhase.speaking, 'Kapy to speak');
    await wait(3500);
    final cut = await say('4-');
    await until(
      () => talk().lines.any((line) => line.kapy && line.cut),
      'the cut-in',
    );
    await screenshot('talk-cut-in');
    await cut?.exitCode;
    await until(() => answered() >= 4, 'Kapy to answer the cut-in');
    await until(() => talk().phase == TalkPhase.listening, 'listening');
    await wait(3000);
    await screenshot('talk-before-end');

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
    final kept = ai.chats.firstWhere((chat) => chat.talk != null);
    for (final m in kept.messages) {
      debugPrint('kept ${m.role.name}: ${m.text}');
    }
    expect(kept.messages.where((m) => m.role == KapyRole.user), hasLength(4));
    await screenshot('talk-ended');
    await wait(4000);
  });
}
