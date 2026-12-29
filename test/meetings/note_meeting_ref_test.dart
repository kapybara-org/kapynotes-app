import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';

final _key = Uint8List.fromList(List.filled(32, 7));

NoteMeetingRef _ref({MeetingOutline? outline, VoiceTranscript? transcript}) =>
    NoteMeetingRef(
      offset: 12,
      hash: 'meeting-20270108T101500-a9ee088e',
      key: _key,
      startedAt: 1799000000000,
      durationMs: 42 * 60000,
      stage: MeetingNoteStage.done,
      gaps: const [(960000, 180000)],
      device: 'Sanjay’s MacBook Air',
      transcript: transcript,
      outline: outline,
    );

void main() {
  test('it reads back as it was written', () {
    final ref = _ref(
      transcript: VoiceTranscript(
        lang: 'en',
        engine: 'apple/speech-analyzer',
        at: 1799000100000,
        segments: const [
          TranscriptSegment(s: 4000, e: 6000, t: 'Hello.', speaker: 1),
          TranscriptSegment(s: 7000, e: 8000, t: 'Hi.', speaker: 0),
        ],
      ),
      outline: MeetingOutline(
        engine: 'cloud',
        at: 1799000200000,
        summary: 'Launch moves a week.',
        decisions: const [MeetingMoment(960000, 'Launch on Fri 22 Jan')],
        todos: const [
          MeetingTodo('Confirm the date', who: 'Priya', due: '2027-01-11'),
        ],
        timeline: const [MeetingMoment(0, 'Where the launch stands')],
      ),
    );
    final back =
        NoteAttachmentRef.fromJson(jsonDecode(jsonEncode(ref.toJson())))
            as NoteMeetingRef;
    expect(back, ref);
    expect(back.toJson(), ref.toJson());
    expect(back.folder, '20270108T101500-a9ee088e');
    expect(back.transcript!.segments, hasLength(2));
    expect(back.outline!.todos.single.due, '2027-01-11');
    expect(back.gaps, [(960000, 180000)]);
  });

  test('a summary that couldn\'t be written says so, and reads back so', () {
    final plain = _ref();
    expect(plain.toJson().containsKey('outlineMissed'), isFalse);
    final missed = plain.copyWith(outlineMissed: true);
    final back =
        NoteAttachmentRef.fromJson(jsonDecode(jsonEncode(missed.toJson())))
            as NoteMeetingRef;
    expect(back.outlineMissed, isTrue);
    expect(back, missed);
    expect(missed, isNot(plain));
    expect(back.copyWith(stage: MeetingNoteStage.done).outlineMissed, isTrue);
    expect(back.copyWith(outlineMissed: false), plain);
  });

  test('one that stopped by itself says so, and reads back so', () {
    final plain = _ref();
    expect(plain.toJson().containsKey('stoppedQuiet'), isFalse);
    final quiet = NoteMeetingRef(
      offset: plain.offset,
      hash: plain.hash,
      key: plain.key,
      startedAt: plain.startedAt,
      durationMs: plain.durationMs,
      stage: plain.stage,
      stoppedQuiet: true,
    );
    final back =
        NoteAttachmentRef.fromJson(jsonDecode(jsonEncode(quiet.toJson())))
            as NoteMeetingRef;
    expect(back.stoppedQuiet, isTrue);
    expect(back, quiet);
    expect(back.copyWith(stage: MeetingNoteStage.outline).stoppedQuiet, isTrue);
    final same = NoteMeetingRef(
      offset: plain.offset,
      hash: plain.hash,
      key: plain.key,
      startedAt: plain.startedAt,
      durationMs: plain.durationMs,
      stage: plain.stage,
    );
    expect(quiet, isNot(same));
  });

  test('two outlines are the same only when everything in them is', () {
    MeetingOutline outline({
      String summary = 'Launch moves a week.',
      String decision = 'Launch on Fri 22 Jan',
      String moment = 'Where the launch stands',
    }) => MeetingOutline(
      engine: 'cloud',
      at: 1799000200000,
      summary: summary,
      decisions: [MeetingMoment(960000, decision)],
      todos: const [MeetingTodo('Confirm the date')],
      timeline: [MeetingMoment(0, moment)],
    );
    expect(outline(), outline());
    expect(outline().hashCode, outline().hashCode);
    expect(outline(summary: 'Launch stays.'), isNot(outline()));
    expect(outline(decision: 'Launch stays'), isNot(outline()));
    expect(outline(moment: 'Budget'), isNot(outline()));
    expect(
      _ref(outline: outline(summary: 'x')),
      isNot(_ref(outline: outline())),
    );
  });

  test('it never waits on an upload, under an id the contract takes', () {
    final ref = _ref();
    expect(ref.isUploaded, isTrue);
    expect(ref.bytes, 0);
    expect(
      RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      ).hasMatch(ref.attachmentId),
      isTrue,
    );
    expect(ref.toJson()['attachmentId'], ref.attachmentId);
    final copied = NoteAttachmentRef.fromJson(
      {...ref.toJson()}..remove('attachmentId'),
    )!;
    expect(copied.attachmentId, ref.attachmentId);
  });

  test(
    'a build that doesn’t know it keeps it whole and counts it uploaded',
    () {
      final raw =
          jsonDecode(jsonEncode(_ref().toJson())) as Map<String, Object?>;
      final unknown = NoteAttachmentRef.fromJson({...raw, 'kind': 'meeting2'});
      expect(unknown, isA<NoteUnknownRef>());
      expect(unknown!.isUploaded, isTrue);
      expect(unknown.toJson(), {...raw, 'kind': 'meeting2'});
    },
  );

  test('one that can’t be read is kept whole rather than lost', () {
    final raw = jsonDecode(jsonEncode(_ref().toJson())) as Map<String, Object?>;
    final broken = NoteAttachmentRef.fromJson({...raw, 'stage': 'later'});
    expect(broken, isA<NoteUnknownRef>());
    expect(broken!.toJson()['stage'], 'later');
  });

  test('it rides in the note with the rest of the note', () {
    final note = Note(
      id: 'n',
      body: 'Weekly design sync\n${NoteAttachmentRef.placeholder}\n',
      createdAt: DateTime(2027),
      updatedAt: DateTime(2027),
      attachments: [_ref().copyWith(offset: 19)],
    );
    final back = Note.fromJson(jsonDecode(jsonEncode(note.toJson())))!;
    expect(back.attachments.single, isA<NoteMeetingRef>());
  });

  test('a long outline is cut to what a note carries', () {
    final outline = MeetingOutline.fromJson({
      'engine': 'cloud',
      'at': 1,
      'summary': 'x' * 5000,
      'todos': [
        for (var i = 0; i < 40; i++) {'t': 'To-do $i'},
      ],
    })!;
    expect(outline.summary.length, MeetingOutline.summaryMax);
    expect(outline.todos, hasLength(MeetingOutline.todosMax));
  });
}
