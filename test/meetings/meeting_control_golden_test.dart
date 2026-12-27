import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/meeting_control_panel.dart';
import 'package:kapy_notes/meetings/meeting_control.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';
import 'package:kapy_notes/meetings/meeting_recorder.dart';
import 'package:kapy_notes/ui/meeting_control.dart';

import '../calendar/calendar_fakes.dart';
import '../test_fonts.dart';
import 'fake_meeting_audio.dart';

void main() {
  setUpAll(loadTestFonts);

  testWidgets('after the call: Writing, then what the note holds', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(560, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const notch = ControlScreen(notchWidth: 186, notchHeight: 37);
    final start = DateTime(2027, 1, 8, 10, 57);
    final made = <(MeetingRecorder, MeetingControl)>[];
    Widget face(
      void Function(MeetingControl control) show, {
      bool aroundNotch = false,
      bool open = false,
    }) {
      final recorder = MeetingRecorder(
        audio: FakeMeetingAudio(),
        folders: () => throw StateError('never records here'),
      );
      final control = MeetingControl(
        recorder: recorder,
        prefs: MeetingPrefs(MemoryLocalStore()),
        copy: (_) async {},
        meetingNow: () async => null,
      );
      made.add((recorder, control));
      recorder.value = const Ended(EndReason.callEnded, null);
      withClock(Clock.fixed(start), () => show(control));
      withClock(Clock.fixed(start.add(const Duration(seconds: 25))), () {
        control.toggleOpen();
        if (!open) control.toggleOpen();
      });
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: MeetingControlFace(
          face: control.face,
          control: control,
          level: recorder.level,
          screen: aroundNotch ? notch : const ControlScreen(),
          aroundNotch: aroundNotch,
          writtenOnDevice: true,
          onEditLine: () {},
          onOpenNotes: (_) {},
          onMicrophoneSettings: () {},
          onOpenNote: (_) {},
        ),
      );
    }

    void writing(MeetingControl control) =>
        control.writing('Weekly design sync', const Duration(seconds: 70));
    NotesReady ready(NotesHold holds, {int todos = 0}) => NotesReady(
      noteId: 'n',
      title: holds == NotesHold.notes ? 'Weekly design sync' : 'Call at 10:15',
      length: Duration(minutes: holds == NotesHold.notes ? 42 : 7),
      todos: todos,
      holds: holds,
    );

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: ColoredBox(
          color: const Color(0xFFDCE3EA),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                face(writing, aroundNotch: true),
                face(writing),
                face((c) => c.writing('Call at 10:15', null)),
                face(writing, open: true),
                face(
                  (c) => c.writing('Call at 10:15', null, notes: false),
                  open: true,
                ),
                face((c) => c.ready(ready(NotesHold.notes, todos: 3))),
                face((c) => c.ready(ready(NotesHold.words))),
                face((c) => c.ready(ready(NotesHold.recording))),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump(const Duration(milliseconds: 400));
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/meeting_control_after_call.png'),
    );
    for (final (recorder, control) in made) {
      control.dispose();
      recorder.dispose();
    }
  });
}
