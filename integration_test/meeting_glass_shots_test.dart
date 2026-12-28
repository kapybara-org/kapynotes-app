// One-off (KAPY-292, KAP-1009): the live meeting control's flow from one
// face to the next on a real Mac, in black, for a person to look at and for
// the film to be measured, never compared. As the corner card and as the
// pill at the top, over a light and a dark desktop: the question, the
// recording's first seconds, small, open, its menu and back, three changes
// of face in quick succession, and Notes are ready. In the corner, once, a
// click on the see-through part of the window while it still holds the
// face going. tool/ci/meeting_glass/shots.sh's host films the screen, takes
// the pictures, moves and presses the pointer, and lays the desktop behind.
//
// Built as the app itself in profile, -t this file, and run with no
// flutter drive, only by .github/workflows/kapy292-glass.yml.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/meeting_control_panel.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_control.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';
import 'package:kapy_notes/meetings/meeting_recorder.dart';
import 'package:kapy_notes/ui/meeting_control.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../test/meetings/fake_meeting_audio.dart';
import 'offline_binding.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'meeting-flow-shots.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

const _call = CallApp(pid: 501, bundleId: 'us.zoom.xos', name: 'Zoom');

void main() {
  final binding = offlineBinding();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  Future<String> host(String path) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final request = await client.get('127.0.0.1', 47393, path);
      final response = await request.close().timeout(
        const Duration(seconds: 60),
      );
      final body = await response.transform(utf8.decoder).join();
      expect(response.statusCode, 200, reason: '$path: $body');
      return body.trim();
    } finally {
      client.close();
    }
  }

  Future<void> settle([int ms = 1500]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  testWidgets('the black control flowing from face to face', (tester) async {
    final desk = await host('/desk');
    debugPrint('desk: $desk');
    await windowManager.ensureInitialized();
    await windowManager.hide();
    final main = binding.platformDispatcher.implicitView!;

    // One control for the whole run, as the app has.
    final prefs = MeetingPrefs(_MemoryStore())..offerChatLine = true;
    final recorder = MeetingRecorder(
      audio: FakeMeetingAudio(),
      folders: () => throw StateError('never records here'),
    );
    final control = MeetingControl(
      recorder: recorder,
      prefs: prefs,
      copy: (_) async {},
    );
    final panel = MeetingControlPanel(control: control, prefs: prefs);

    final started = DateTime.now();
    String at() =>
        '${(DateTime.now().difference(started).inMilliseconds / 1000).toStringAsFixed(2)} s';
    final slow = <int>[];
    binding.addTimingsCallback((timings) {
      for (final timing in timings) {
        final ms = timing.totalSpan.inMilliseconds;
        if (ms > 34) slow.add(ms);
      }
    });

    await tester.pumpWidget(
      wrapWithView: false,
      ViewCollection(
        views: [
          View(view: main, child: const SizedBox()),
          MeetingControlView(
            panel: panel,
            control: control,
            level: ValueNotifier(0.4),
            writtenOnDevice: () => true,
            onEditLine: () {},
            onOpenNotes: (_) {},
            onOpenNote: (_) {},
            onMicrophoneSettings: () {},
            increaseContrast: () => false,
            contrastChanges: const _NoChanges(),
          ),
        ],
      ),
    );

    for (final place in [MeetingPlace.corner, MeetingPlace.topEdge]) {
      prefs.place = place;
      final where = place == MeetingPlace.corner ? 'card' : 'pill';
      debugPrint('${at()} $where');
      await host('/film/$where/34');

      Future<void> step(String what, [int ms = 1500]) async {
        slow.clear();
        debugPrint('${at()} $where $what');
        await settle(ms);
        debugPrint(
          '${at()} $where $what: ${control.face.runtimeType}; frames over '
          '34 ms: ${slow.length}${slow.isEmpty ? '' : ', longest ${slow.reduce((a, b) => a > b ? a : b)} ms'}',
        );
      }

      recorder.value = const Asked(_call);
      for (var i = 0; i < 100 && !panel.isShown; i++) {
        await settle(100);
      }
      expect(panel.isShown, isTrue, reason: '$where never showed');
      await step('question');
      await host('/shot/$where-1-question');

      recorder.value = Recording(
        call: _call,
        startedAt: DateTime.now().subtract(const Duration(minutes: 12)),
        hearing: MeetingHearing.callAndRoom,
      );
      await step('started');
      await host('/shot/$where-2-started');
      await step('to small', MeetingControl.startedFor.inMilliseconds);
      await host('/shot/$where-3-small');

      control.toggleOpen();
      await step('to open');
      control.toggleMenu();
      await step('to menu');
      if (place == MeetingPlace.corner && desk == 'light') {
        // A click on the part of the window the menu leaves, while the
        // window still holds it.
        final spot = await host('/probe');
        debugPrint('${at()} pointer parked at $spot');
        await settle(600);
        final flowFrom = DateTime.now().millisecondsSinceEpoch;
        control.toggleMenu();
        final pressed = await host('/press');
        debugPrint('${at()} the flow began at $flowFrom ms');
        debugPrint('${at()} pressed during the flow: $pressed');
        await step('to open (probed)');
        final after = await host('/press');
        debugPrint('${at()} pressed after the flow: $after');
        await host('/move/4/600');
        await settle(400);
      } else {
        control.toggleMenu();
        await step('to open');
      }
      control.toggleOpen();
      await step('to small');

      control.toggleOpen();
      await settle(100);
      control.toggleOpen();
      await settle(100);
      control.toggleOpen();
      await step('three changes, ending open');
      control.toggleOpen();
      await step('to small');

      recorder.value = const Ended(EndReason.stopped, null);
      await settle(300);
      control.ready(
        const NotesReady(
          noteId: 'w',
          title: 'Weekly design sync',
          length: Duration(minutes: 42),
          todos: 3,
          holds: NotesHold.notes,
        ),
      );
      control.hover(true);
      await step('ready');
      await host('/shot/$where-4-ready');
      control.hover(false);
      control.closeReady();
      for (var i = 0; i < 60 && panel.isShown; i++) {
        await settle(100);
      }
      debugPrint('${at()} $where done, shown ${panel.isShown}');
      await settle(1500);
    }
  });
}

class _NoChanges implements Listenable {
  const _NoChanges();

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}
}
