import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/folders.dart' show NotebookLook;
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/ui/busy_pie.dart';
import 'package:kapy_notes/ui/notes_list.dart';
import 'package:kapy_notes/ui/settings_rows.dart' show SettingsPie;
import 'package:material_ui/material_ui.dart';

import '../kapy_icon_finder.dart';
import '../test_fonts.dart';

final _now = DateTime(2027, 1, 8, 10, 57);

Note _meetingNote(MeetingNoteStage stage) {
  const body = 'Weekly design sync\n${NoteAttachmentRef.placeholder}\nAgenda';
  return Note(
    id: 'sync',
    body: body,
    attachments: [
      NoteMeetingRef(
        offset: body.indexOf(NoteAttachmentRef.placeholder),
        hash: 'meeting-20270108T101500-a9ee088e',
        key: Uint8List(32),
        startedAt: DateTime(2027, 1, 8, 10, 15).millisecondsSinceEpoch,
        durationMs: 42 * 60000 + 10000,
        stage: stage,
        device: 'Sanjay’s MacBook Air',
      ),
    ],
    createdAt: _now,
    updatedAt: _now,
  );
}

void main() {
  setUpAll(loadTestFonts);

  final mark = find.byKey(const ValueKey('note-row-mark'));

  Future<void> pumpRow(
    WidgetTester tester,
    Note note, {
    required bool touch,
    NotebookLook? cover,
  }) async {
    tester.view.physicalSize = const Size(393, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.light(),
        home: Scaffold(
          body: ListView(
            children: [
              NoteListRowFace(
                note: note,
                glance: NoteGlance.of(note, null),
                date: '10:57',
                selected: false,
                hovering: false,
                touch: touch,
                cover: cover,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
  }

  test('a meeting note holds a recording: the Voice filter keeps it', () {
    final note = _meetingNote(MeetingNoteStage.done);
    expect(NoteMedia.inNote(note), {NoteMedia.voice});
    expect(NoteMedia.shows(note, {NoteMedia.voice}), isTrue);
    expect(NoteMedia.shows(note, {NoteMedia.image}), isFalse);
  });

  testWidgets("a meeting note's row has the recording mark once written", (
    tester,
  ) async {
    await pumpRow(tester, _meetingNote(MeetingNoteStage.done), touch: false);
    expect(
      find.descendant(
        of: mark,
        matching: findKapyIcon(KapyIcons.audioWaveOutlined),
      ),
      findsOneWidget,
    );
    expect(find.byType(BusyPie), findsNothing);
  });

  for (final (stage, says) in [
    (MeetingNoteStage.words, 'Writing down what was said'),
    (MeetingNoteStage.outline, 'Writing the notes'),
  ]) {
    testWidgets('while its notes are written (${stage.name}) the mark is the '
        'writing pie, never empty, and says "$says"', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpRow(tester, _meetingNote(stage), touch: false);
      final pie = find.descendant(of: mark, matching: find.byType(BusyPie));
      expect(pie, findsOneWidget);
      expect(tester.widget<BusyPie>(pie).least, greaterThanOrEqualTo(1 / 12));
      final face = find.descendant(of: pie, matching: find.byType(SettingsPie));
      expect(
        tester.widget<SettingsPie>(face).fraction,
        greaterThanOrEqualTo(1 / 12),
        reason: 'a wedge from its first frame, not an empty ring',
      );
      expect(findKapyIcon(KapyIcons.audioWaveOutlined), findsNothing);
      expect(find.bySemanticsLabel(RegExp(says)), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) => w is Tooltip && w.message == says),
        findsOneWidget,
      );
      semantics.dispose();
    });
  }

  testWidgets("in a notebook, the writing pie stands in for the notebook's "
      'cover until the notes are written, centred at its own size', (
    tester,
  ) async {
    const sage = NotebookLook('sage');
    final cover = find.byKey(const ValueKey('note-mark-cover'));
    await pumpRow(
      tester,
      _meetingNote(MeetingNoteStage.outline),
      touch: false,
      cover: sage,
    );
    final pie = find.descendant(of: mark, matching: find.byType(BusyPie));
    expect(pie, findsOneWidget);
    expect(cover, findsNothing);
    expect(tester.getSize(pie), const Size.square(14));
    expect(tester.getCenter(pie), tester.getCenter(mark));

    await pumpRow(
      tester,
      _meetingNote(MeetingNoteStage.done),
      touch: false,
      cover: sage,
    );
    expect(find.byType(BusyPie), findsNothing);
    expect(find.descendant(of: mark, matching: cover), findsOneWidget);
  });

  for (final stage in [
    MeetingNoteStage.needsSpeech,
    MeetingNoteStage.nothingSaid,
    MeetingNoteStage.unwritten,
  ]) {
    testWidgets('nothing being written (${stage.name}): the recording mark', (
      tester,
    ) async {
      await pumpRow(tester, _meetingNote(stage), touch: false);
      expect(find.byType(BusyPie), findsNothing);
      expect(
        find.descendant(
          of: mark,
          matching: findKapyIcon(KapyIcons.audioWaveOutlined),
        ),
        findsOneWidget,
      );
    });
  }

  testWidgets("a phone row counts the meeting's length with the recordings", (
    tester,
  ) async {
    await pumpRow(tester, _meetingNote(MeetingNoteStage.done), touch: true);
    final holds = find.byKey(const ValueKey('note-row-holds'));
    expect(
      find.descendant(of: holds, matching: findKapyIcon(KapyIcons.micRounded)),
      findsOneWidget,
    );
    expect(find.descendant(of: holds, matching: find.text('42:10')), findsOne);
  });
}
