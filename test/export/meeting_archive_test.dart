import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/export/archive.dart';

const anchor = NoteAttachmentRef.placeholder;

final meeting = NoteMeetingRef(
  offset: 19,
  hash: '${NoteMeetingRef.hashPrefix}2027-01-08-1015',
  key: Uint8List(32),
  startedAt: DateTime.utc(2027, 1, 8, 10, 15).millisecondsSinceEpoch,
  durationMs: 58586,
  stage: MeetingNoteStage.done,
  transcript: VoiceTranscript(
    lang: 'en',
    engine: 'on-device',
    at: 1799400000000,
    segments: const [
      TranscriptSegment(
        s: 0,
        e: 2000,
        t: 'Launch moves to the 22nd',
        speaker: 1,
      ),
      TranscriptSegment(
        s: 2000,
        e: 4000,
        t: 'I will tell the team',
        speaker: 0,
      ),
    ],
  ),
  outline: MeetingOutline(
    engine: 'cloud',
    at: 1799400001000,
    summary: 'The launch moves to the 22nd.',
  ),
);

Note noteWith(NoteMeetingRef ref) => Note(
  id: 'note-1',
  body: 'Weekly design sync\n$anchor\n',
  attachments: [ref],
  createdAt: DateTime.utc(2027, 1, 8),
  updatedAt: DateTime.utc(2027, 1, 8),
);

void main() {
  test("an export keeps what the meeting said and came to, though its sound "
      'never leaves the computer that recorded it', () {
    final contents = readExportArchive(
      buildExportArchive(
        notes: [noteWith(meeting)],
        appVersion: '1.37.0',
        exportedAt: DateTime.utc(2027, 1, 8),
        imageBytes: const {},
      ),
    );
    final markdown = contents.markdown.values.single;
    expect(markdown, contains('Launch moves to the 22nd'));
    expect(markdown, contains('I will tell the team'));
    expect(markdown, contains('The launch moves to the 22nd.'));
    expect(markdown.contains(anchor), isFalse);
  });

  test('a to-do already in Tasks is exported as one still to do, as every '
      'markdown app would otherwise show it done', () {
    final ref = meeting.copyWith(
      outline: MeetingOutline(
        engine: 'cloud',
        at: 1799400001000,
        summary: 'The launch moves to the 22nd.',
        todos: const [
          MeetingTodo('Tell the team', who: 'You', task: 't1'),
          MeetingTodo('Confirm the date', who: 'Priya', due: '2027-01-11'),
        ],
      ),
    );
    final markdown = readExportArchive(
      buildExportArchive(
        notes: [noteWith(ref)],
        appVersion: '1.37.0',
        exportedAt: DateTime.utc(2027, 1, 8),
      ),
    ).markdown.values.single;
    expect(markdown, contains('- [ ] Tell the team (You)'));
    expect(markdown, contains('- [ ] Confirm the date (Priya, 2027-01-11)'));
    expect(markdown, isNot(contains('[x]')));
  });
}
