import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:integration_test/integration_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_ai_controller.dart';
import 'package:kapy_notes/ai/talk/kapy_talk.dart';
import 'package:kapy_notes/ai/talk/platform_talk_audio.dart';
import 'package:kapy_notes/ai/talk/talk_protocol.dart';
import 'package:kapy_notes/ai/talk/talk_wake.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../test/ai/ai_fakes.dart';
import '../test/ai/talk/talk_fakes.dart';
import '../test/support/onboarding_account.dart';
import '../test/support/store_updates.dart';
import 'rates_support.dart';

const _usage = {'usedSeconds': 0, 'quotaSeconds': 0, 'creditSeconds': 1740};

class _Peer {
  _Peer(this.socket) {
    socket.listen((data) {
      if (data is String) {
        messages.add(jsonDecode(data) as Map<String, dynamic>);
      } else if (data is List<int>) {
        expect(data.length, greaterThan(0));
        expect(data.length % 640, 0);
        frames += data.length ~/ 640;
      }
    });
    final ticks = Timer.periodic(talkAlive, (_) => send({'t': 'tick'}));
    unawaited(socket.done.whenComplete(ticks.cancel));
  }

  final WebSocket socket;
  final messages = <Map<String, dynamic>>[];
  int frames = 0;

  bool got(String type) => messages.any((m) => m['t'] == type);
  void send(Map<String, Object?> message) => socket.add(jsonEncode(message));

  void hello() {
    send({'t': 'ready', 'talk': 'local', 'usage': _usage});
    send({'t': 'state', 'state': 'speaking'});
    send({'t': 'say', 'turn': 1, 'text': 'Hello, how can I help?'});
    final pcm = sound(3000, -20);
    final data = Uint8List(4 + pcm.length)..setRange(4, pcm.length + 4, pcm);
    ByteData.sublistView(data).setUint32(0, 1, Endian.little);
    socket.add(data);
  }
}

Future<void> _wait(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

Future<void> _until(bool Function() check, String what) async {
  final watch = Stopwatch()..start();
  while (!check()) {
    if (watch.elapsed.inSeconds >= 15) fail('Timed out: $what');
    await _wait(50);
  }
}

final bool _skipWindowsCall = !Platform.isWindows || !platformTalks;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('Windows microphone, reopening and closing tone', (tester) async {
    final audio = platformTalkAudio()!;
    expect(await audio.allowed(), isTrue);
    var frames = 0;
    final sub = (await audio.hear()).listen((frame) {
      expect(frame.length, 640);
      frames++;
    });
    try {
      await _until(() => frames >= 25, 'native 20 ms frames');
      expect(await audio.carryOn(), isTrue);
      final reopened = frames;
      await _until(() => frames >= reopened + 25, 'frames after reopen');
    } finally {
      await sub.cancel();
      final tone = hangUpTone();
      final closing = Stopwatch()..start();
      await audio.close(tone: tone);
      expect(
        closing.elapsedMilliseconds,
        greaterThanOrEqualTo(tone.length ~/ 48 - 40),
      );
    }
  }, skip: _skipWindowsCall);

  testWidgets('call on Windows against a local voice server', (tester) async {
    await windowManager.ensureInitialized();
    await windowManager.setBounds(const Rect.fromLTWH(40, 40, 1100, 640));
    kapyAiAvailable = true;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final peers = <_Peer>[];
    server.listen((request) async {
      expect(request.uri.path, '/$talkPath');
      peers.add(_Peer(await WebSocketTransformer.upgrade(request)));
    });
    addTearDown(() async {
      for (final peer in peers) {
        await peer.socket.close();
      }
      await server.close(force: true);
    });
    final store = MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final notes = NotesStore(store);
    await notes.load();
    final account = signedOutAccount(store, notes);
    await account.restore();
    await account.signIn(email: 'caller@example.com', password: 'x');
    notes.create(body: 'Test plan');
    final prefs = LayoutPrefs(store)
      ..load()
      ..markTalkIntroShown();
    final ai = KapyAiController(
      store: store,
      notes: notes,
      device: FakeDeviceModel(),
      billing: await billingOn(pro: true),
      token: () => 'local-only',
      client: MockClient((_) async => http.Response(jsonEncode(_usage), 200)),
      secrets: InMemorySecureStore(),
      codex: FakeLocalTool(KapyAccountKind.codex),
      claudeCode: FakeLocalTool(KapyAccountKind.claudeCode),
      apiBaseUrl: Uri.parse('http://127.0.0.1:${server.port}/'),
      library: McpLibrary(notes: notes, engine: CalcEngine.new),
      markdownNote: () => true,
      deviceId: () => 'windows-test',
      talkLanguage: () => 'en',
    );
    addTearDown(ai.dispose);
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
    Future<void> tap(String name) async {
      final button = find.byKey(ValueKey(name)).hitTestable();
      await _until(() => button.evaluate().isNotEmpty, name);
      await tester.tap(button.first);
      await _wait(400);
    }

    await _until(() => ai.talkOffered, 'voice availability');
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyJ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await _until(
      () => find.byKey(const ValueKey('kapy-ai-panel')).evaluate().isNotEmpty,
      'Kapy AI panel',
    );
    await tap('kapy-talk');
    await _until(() => peers.isNotEmpty && peers.first.got('start'), 'start');
    final first = peers.first;
    final talk = ai.talk!;
    await _wait(600);
    first.hello();
    await _until(() => talk.lines.isNotEmpty, 'greeting');
    await _wait(450);
    first.send({'t': 'partial', 'text': 'Wait'});
    first.send({'t': 'stop', 'turn': 1});
    await _until(() => first.got('played'), 'interruption');
    final played = first.messages.singleWhere((m) => m['t'] == 'played');
    expect(played['turn'], 1);
    expect(played['ms'], inExclusiveRange(0, 2000));
    expect(talk.lines.single.cut, isTrue);
    first.send({'t': 'state', 'state': 'listening'});
    await _until(() => first.frames >= 20, 'microphone to server');
    await tap('kapy-talk-mute');
    await _until(() => first.got('mute'), 'mute');
    expect(talk.muted, isTrue);
    final muted = first.frames;
    await _wait(300);
    expect(first.frames, muted);
    await first.socket.close();
    await _until(() => peers.length == 2 && peers.last.got('mute'), 'rejoin');
    final next = peers.last;
    expect(next.messages.first['t'], 'rejoin');
    expect(next.messages.first['talk'], 'local');
    expect(next.messages.firstWhere((m) => m['t'] == 'mute')['muted'], isTrue);
    next.send({'t': 'state', 'state': 'listening'});
    await tap('kapy-talk-mute');
    await _until(() => next.frames >= 10, 'unmuted');
    await tap('kapy-talk-end');
    await _until(() => next.got('end'), 'End');
    expect(talk.stopped, TalkStop.ended);
    await tap('call-dismiss');

    final second = ai.startTalk(platformTalkAudio()!);
    await _until(() => peers.length == 3 && peers.last.got('start'), 'redial');
    final last = peers.last;
    last.hello();
    await _until(() => second.lines.isNotEmpty, 'second greeting');
    last.send({'t': 'final', 'turn': 2, 'text': 'Goodbye'});
    await _until(() => second.lines.last.text == 'Goodbye', 'goodbye');
    last.send({'t': 'end', 'reason': 'ended'});
    await _until(() => second.stopped == TalkStop.ended, 'server hang-up');
    await tap('call-dismiss');
  }, skip: _skipWindowsCall);
}
