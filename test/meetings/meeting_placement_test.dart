import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/meetings/meeting_placement.dart';
import 'package:kapy_notes/meetings/meeting_timeline.dart';

const _p = NoteAttachmentRef.placeholder;

NoteMeetingRef _meeting(String folder, {int offset = 0}) => NoteMeetingRef(
  offset: offset,
  hash: 'meeting-$folder',
  key: Uint8List(32),
  startedAt: DateTime(2027, 1, 8, 10, 15).millisecondsSinceEpoch,
  durationMs: 42 * 60000,
  stage: MeetingNoteStage.words,
);

void main() {
  group('placing a meeting in its note', () {
    test('under the title, above what the person wrote', () {
      final image = NoteImageRef(
        offset: 'Weekly design sync\nAgenda\n'.length,
        hash: 'a' * 64,
        key: Uint8List(32),
        mime: 'image/png',
        bytes: 1,
        width: 10,
        height: 10,
      );
      final placed = placeMeetingInBody(
        body: 'Weekly design sync\nAgenda\n$_p\n',
        existing: [image],
        ref: _meeting('one'),
      );
      expect(placed.body, 'Weekly design sync\n$_p\nAgenda\n$_p\n');
      final meeting = placed.attachments.whereType<NoteMeetingRef>().single;
      expect(placed.body[meeting.offset], _p);
      final moved = placed.attachments.whereType<NoteImageRef>().single;
      expect(placed.body[moved.offset], _p);
      expect(moved.offset, image.offset + 2);
    });

    test('a note of only a title gets a line for it', () {
      final placed = placeMeetingInBody(
        body: 'Call',
        existing: const [],
        ref: _meeting('one'),
      );
      expect(placed.body, 'Call\n$_p\n');
      expect(placed.attachments.single.offset, 5);
    });

    test('the next part goes under the one before', () {
      final first = placeMeetingInBody(
        body: 'Offsite\nNotes',
        existing: const [],
        ref: _meeting('one'),
      );
      final second = placeMeetingInBody(
        body: first.body,
        existing: first.attachments,
        ref: _meeting('two'),
      );
      expect(second.body, 'Offsite\n$_p\n$_p\nNotes');
      expect(
        [for (final ref in second.attachments) ref.hash],
        ['meeting-one', 'meeting-two'],
      );
    });

    test('the same meeting twice is placed once', () {
      final first = placeMeetingInBody(
        body: 'Call\n',
        existing: const [],
        ref: _meeting('one'),
      );
      final again = placeMeetingInBody(
        body: first.body,
        existing: first.attachments,
        ref: _meeting('one'),
      );
      expect(again.body, first.body);
    });
  });

  group('the timeline', () {
    NoteMeetingRef said(
      List<TranscriptSegment> segments, {
      List<(int, int)> gaps = const [],
      MeetingOutline? outline,
    }) => NoteMeetingRef(
      offset: 0,
      hash: 'meeting-x',
      key: Uint8List(32),
      startedAt: 0,
      durationMs: 3 * 3600000,
      stage: MeetingNoteStage.done,
      gaps: gaps,
      transcript: VoiceTranscript(
        lang: 'en',
        engine: 'e',
        at: 1,
        segments: segments,
      ),
      outline: outline,
    );

    test('without Kapy AI: each stretch, every ten minutes, and the gaps', () {
      final rows = meetingTimeline(
        said(
          [
            const TranscriptSegment(s: 4000, e: 5000, t: 'Morning.'),
            const TranscriptSegment(s: 9000, e: 9500, t: 'Hi.'),
            const TranscriptSegment(s: 601000, e: 602000, t: 'Next thing.'),
            const TranscriptSegment(s: 700000, e: 701000, t: 'Later.'),
            const TranscriptSegment(s: 900000, e: 901000, t: 'Back again.'),
          ],
          gaps: const [(800000, 60000)],
        ),
      );
      expect(rows, const [
        MeetingRow(4000, 'Morning.'),
        MeetingRow(601000, 'Next thing.'),
        MeetingRow(800000, 'Not recorded', notRecorded: 60000),
        MeetingRow(900000, 'Back again.'),
      ]);
    });

    test('with Kapy AI: its moments, and the gaps still', () {
      final rows = meetingTimeline(
        said(
          const [TranscriptSegment(s: 4000, e: 5000, t: 'Morning.')],
          gaps: const [(20343, 8483)],
          outline: MeetingOutline(
            engine: 'cloud',
            at: 1,
            summary: 'S',
            timeline: const [
              MeetingMoment(0, 'Where the launch stands'),
              MeetingMoment(30000, 'The new date'),
            ],
          ),
        ),
      );
      expect(rows, const [
        MeetingRow(0, 'Where the launch stands'),
        MeetingRow(20343, 'Not recorded', notRecorded: 8483),
        MeetingRow(30000, 'The new date'),
      ]);
    });

    test('a long line is cut at a word', () {
      final rows = meetingTimeline(
        said([TranscriptSegment(s: 0, e: 1, t: 'word ' * 40)]),
      );
      expect(rows.single.t.length, lessThanOrEqualTo(meetingQuoteMax + 1));
      expect(rows.single.t, endsWith('word…'));
    });

    test('spans read as a person says them', () {
      expect(meetingSpan(8483), '8 sec');
      expect(meetingSpan(180000), '3 min');
      expect(meetingSpan(72 * 60000), '1 hr 12 min');
      expect(meetingSpan(120 * 60000), '2 hr');
    });
  });
  group('where its to-dos go as lines of the note', () {
    test('on the line under the meeting, after the to-do lines already '
        'there, above what the person wrote', () {
      expect(meetingTodoAt('Sync\n$_p\nAgenda', 5), 7);
      expect(meetingTodoAt('Sync\n$_p\n☐ One\n☑ Two\nAgenda', 5), 19);
      expect(meetingTodoAt('Sync\n$_p\n☐ One', 5), 12);
      expect(meetingTodoAt('Sync\n$_p', 5), 6, reason: 'the end, no line');
      expect(
        meetingTodoAt('Sync\n$_p\n\n☐ One\n\nAgenda', 5, ours: {'One'}),
        14,
        reason: 'past an empty line an open editor left above its own',
      );
      expect(
        meetingTodoAt('Sync\n$_p\n\n☐ Milk\n☐ Call mom', 5, ours: {'One'}),
        7,
        reason: 'a list the person wrote below stays theirs',
      );
      expect(meetingTodoAt('Sync\n$_p\n\nAgenda', 5), 7);
      expect(
        meetingTodoAt('Sync\n$_p\nAgenda\n☐ Mine', 5),
        7,
        reason: 'a to-do further down is the person’s own',
      );
    });

    test('a to-do on one line, whatever the meeting wrote, with the name '
        'of whoever else does it', () {
      expect(
        meetingTodoWords(const MeetingTodo('  Send the\n deck  ')),
        'Send the deck',
      );
      expect(
        meetingTodoWords(const MeetingTodo('Send the contract', who: 'Arjun')),
        'Arjun: Send the contract',
      );
      expect(
        meetingTodoWords(const MeetingTodo('Send the deck', who: 'You')),
        'Send the deck',
      );
    });

    test('which to-dos are lines of their own: added, and found by their '
        'words or their task', () {
      final ref = _meeting('one').copyWith(
        outline: MeetingOutline(
          engine: 'cloud',
          at: 1,
          summary: '',
          todos: const [
            MeetingTodo('Send the deck', task: 'a'),
            MeetingTodo('Book the call', task: 'b'),
            MeetingTodo('Write it up', task: 'c'),
            MeetingTodo('Not added'),
          ],
        ),
      );
      const body = 'Sync\n$_p\n☑ Send the deck\n☐ Book the room\n☐ Not added';
      expect(meetingTodosApart(ref, body), {0});
      expect(meetingTodosApart(ref, body, holds: (task) => task == 'b'), {
        0,
        1,
      });
      expect(meetingTodosApart(_meeting('two'), body), isEmpty);
    });
  });
}
