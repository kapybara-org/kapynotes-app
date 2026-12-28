// One-off (KAPY-292, KAP-1009): the live meeting control on a real Mac with
// macOS 26 or later, for a person to look at, never compared. The corner
// card and the pill away from the notch, black as they were and on the
// system's glass, asking, recording and with notes ready; with Increase
// Contrast's outline; and the writing pie in the notes list. Each picture is
// the whole screen, read by tool/ci/meeting_glass/shots.sh's host, which
// also lays the desktop behind it and says which, light or dark.
//
// Built as the app itself in profile, -t this file, and run with no
// flutter drive, only by .github/workflows/kapy292-glass.yml.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/meeting_control_panel.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/folders.dart' show NotebookLook;
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_control.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';
import 'package:kapy_notes/meetings/meeting_recorder.dart';
import 'package:kapy_notes/ui/meeting_control.dart';
import 'package:kapy_notes/ui/notes_list.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../test/meetings/fake_meeting_audio.dart';
import 'offline_binding.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'meeting-glass-shots.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

const _call = CallApp(pid: 501, bundleId: 'us.zoom.xos', name: 'Zoom');

enum _Look { black, glass, contrast }

final _now = DateTime.now();

Note _note(String id, String title, {MeetingNoteStage? stage}) {
  final body = stage == null
      ? '$title\nPiranesi, The Overstory'
      : '$title\n${NoteAttachmentRef.placeholder}\nAgenda';
  return Note(
    id: id,
    body: body,
    attachments: [
      if (stage != null)
        NoteMeetingRef(
          offset: body.indexOf(NoteAttachmentRef.placeholder),
          hash: 'meeting-$id',
          key: Uint8List(32),
          startedAt: _now
              .subtract(const Duration(minutes: 50))
              .millisecondsSinceEpoch,
          durationMs: 42 * 60000 + 10000,
          stage: stage,
          device: 'MacBook Air',
        ),
    ],
    createdAt: _now,
    updatedAt: _now,
  );
}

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

  testWidgets('the control, black and on glass, and the writing pie', (
    tester,
  ) async {
    final desk = await host('/desk');
    debugPrint('desk: $desk');
    await windowManager.ensureInitialized();
    await windowManager.hide();
    final main = binding.platformDispatcher.implicitView!;
    final dark = desk == 'dark';

    final list = Container(
      color: dark ? const Color(0xFF1C1C1E) : const Color(0xFFFFFFFF),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: dark ? KapyTheme.dark() : KapyTheme.light(),
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.symmetric(vertical: 8),
            children: [
              for (final (note, cover) in [
                (
                  _note(
                    'w',
                    'Weekly design sync',
                    stage: MeetingNoteStage.words,
                  ),
                  null,
                ),
                (
                  _note(
                    'o',
                    'Hiring loop debrief',
                    stage: MeetingNoteStage.outline,
                  ),
                  const NotebookLook('sage'),
                ),
                (
                  _note('d', 'Roadmap review', stage: MeetingNoteStage.done),
                  null,
                ),
                (_note('b', 'Book ideas'), null),
              ])
                NoteListRowFace(
                  note: note,
                  glance: NoteGlance.of(note, null),
                  date: '10:57',
                  selected: false,
                  hovering: false,
                  cover: cover,
                ),
            ],
          ),
        ),
      ),
    );

    // One control for the whole run, as the app has: it hides and shows
    // again for each look and place, and its view stays put.
    var look = _Look.black;
    final lookChanges = ValueNotifier(0);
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
    final panel = MeetingControlPanel(
      control: control,
      prefs: prefs,
      glassAllowed: () => look == _Look.glass,
      glassChanges: lookChanges,
    );

    final started = DateTime.now();
    String at() =>
        '${(DateTime.now().difference(started).inMilliseconds / 1000).toStringAsFixed(1)} s';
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
          View(view: main, child: list),
          MeetingControlView(
            panel: panel,
            control: control,
            level: ValueNotifier(0.4),
            writtenOnDevice: () => true,
            onEditLine: () {},
            onOpenNotes: (_) {},
            onOpenNote: (_) {},
            onMicrophoneSettings: () {},
            increaseContrast: () => look == _Look.contrast,
            contrastChanges: lookChanges,
          ),
        ],
      ),
    );

    // The writing pie in the notes list, the window in front.
    await windowManager.setSize(const Size(380, 340));
    await windowManager.center();
    await windowManager.show();
    await windowManager.focus();
    await settle(2500);
    await host('/window/list');
    await windowManager.hide();
    await settle();

    var film = false;
    for (final next in _Look.values) {
      for (final place in [MeetingPlace.corner, MeetingPlace.topEdge]) {
        look = next;
        lookChanges.value++;
        prefs.place = place;
        final where = place == MeetingPlace.corner ? 'card' : 'pill';
        final name = '$where-${look.name}';
        debugPrint('${at()} $name');
        if (look == _Look.glass && !film) {
          film = true;
          await host('/film/flow/50');
        }

        Future<void> shoot(String face) async {
          slow.clear();
          await settle();
          final frame = await host('/shot/$name-$face');
          debugPrint(
            '${at()} $name-$face: ${control.face.runtimeType}, glass '
            '${panel.glass}, at $frame; frames over 34 ms in the last '
            '1.5 s: ${slow.length}${slow.isEmpty ? '' : ', longest ${slow.reduce((a, b) => a > b ? a : b)} ms'}',
          );
        }

        recorder.value = const Asked(_call);
        for (var i = 0; i < 100 && !panel.isShown; i++) {
          await settle(100);
        }
        expect(panel.isShown, isTrue, reason: '$name never showed');
        if (look == _Look.glass && !panel.glass) {
          debugPrint('NO GLASS: the Mac put no glass behind $name');
        }
        await shoot('1-question');

        recorder.value = Recording(
          call: _call,
          startedAt: DateTime.now().subtract(const Duration(minutes: 12)),
          hearing: MeetingHearing.callAndRoom,
        );
        if (place == MeetingPlace.corner) {
          await shoot('2-started');
          await settle(MeetingControl.startedFor.inMilliseconds - 1000);
        } else {
          await settle(MeetingControl.startedFor.inMilliseconds + 500);
        }
        await shoot('2-recording');
        if (place == MeetingPlace.corner) {
          control.toggleOpen();
          await shoot('2-open');
          control.toggleMenu();
          await shoot('2-menu');
          control.toggleMenu();
          control.toggleOpen();
        }

        recorder.value = const Ended(EndReason.stopped, null);
        await settle(300);
        control.ready(
          NotesReady(
            noteId: 'w',
            title: 'Weekly design sync',
            length: const Duration(minutes: 42),
            todos: 3,
            holds: NotesHold.notes,
          ),
        );
        control.hover(true);
        await shoot('3-ready');

        control.hover(false);
        control.closeReady();
        for (var i = 0; i < 60 && panel.isShown; i++) {
          await settle(100);
        }
        debugPrint('${at()} $name done, shown ${panel.isShown}');
        await settle(500);
      }
    }
  });
}
