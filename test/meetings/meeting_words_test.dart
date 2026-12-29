import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/meetings/meeting_folder.dart';
import 'package:kapy_notes/meetings/meeting_words.dart';

MeetingPiece _piece(int atMs, int lengthMs) => MeetingPiece(
  Duration(milliseconds: atMs),
  Duration(milliseconds: lengthMs),
);

TranscriptSegment _said(int s, int e, String t) =>
    TranscriptSegment(s: s, e: e, t: t);

MeetingTracks _tracks(List<MeetingPiece> call, List<MeetingPiece> room) =>
    MeetingTracks(
      folder: Directory('/nowhere'),
      startedAt: DateTime(2026, 12, 26, 10),
      call: null,
      room: null,
      callPieces: call,
      roomPieces: room,
    );

void main() {
  test('a time in a track lands after the gaps before it', () {
    final pieces = [_piece(0, 20000), _piece(29000, 30000)];
    expect(meetingTimeOf(0, pieces), 0);
    expect(meetingTimeOf(19999, pieces), 19999);
    expect(meetingTimeOf(20000, pieces), 29000);
    expect(meetingTimeOf(25000, pieces), 34000);
  });

  test('off the record is a gap; a change of sound device is not', () {
    final tracks = _tracks(
      [_piece(0, 20000), _piece(20300, 9000), _piece(38000, 10000)],
      [_piece(0, 20000), _piece(20300, 9000), _piece(38000, 10000)],
    );
    expect(meetingGapsOf(tracks), [(29300, 8700)]);
    expect(meetingLengthOf(tracks), 48000);
  });

  group('who said what', () {
    test(
      'the microphone is you, the computer’s sound the others, in order',
      () {
        final words = meetingWords(
          room: [_said(4000, 6000, 'Can we redo them in a week?')],
          roomPieces: [_piece(0, 60000)],
          call: [
            _said(1000, 3500, 'The store pictures still show the old sidebar.'),
            _said(7000, 9000, 'Thursday works for me.'),
          ],
          callPieces: [_piece(0, 60000)],
        );
        expect(
          [for (final w in words) (w.speaker, w.t)],
          [
            (meetingOthers, 'The store pictures still show the old sidebar.'),
            (meetingYou, 'Can we redo them in a week?'),
            (meetingOthers, 'Thursday works for me.'),
          ],
        );
      },
    );

    test('words after off the record keep their time in the meeting', () {
      final words = meetingWords(
        room: [_said(21000, 23000, 'Back on.')],
        roomPieces: [_piece(0, 20000), _piece(29000, 30000)],
        call: const [],
        callPieces: const [],
      );
      expect(words.single.s, 30000);
      expect(words.single.e, 32000);
    });

    test('the others heard again through the microphone go', () {
      final words = meetingWords(
        room: [
          _said(1200, 3600, 'the store pictures still show the old sidebar'),
          _said(5000, 6000, 'Agreed, Thursday.'),
        ],
        roomPieces: [_piece(0, 60000)],
        call: [
          _said(1000, 3500, 'The store pictures still show the old sidebar.'),
        ],
        callPieces: [_piece(0, 60000)],
      );
      expect(
        [for (final w in words) w.t],
        ['The store pictures still show the old sidebar.', 'Agreed, Thursday.'],
      );
    });

    test('talking over someone is still you', () {
      final words = meetingWords(
        room: [_said(1500, 3000, 'Sorry, which pictures?')],
        roomPieces: [_piece(0, 60000)],
        call: [
          _said(1000, 3500, 'The store pictures still show the old sidebar.'),
        ],
        callPieces: [_piece(0, 60000)],
      );
      expect(words.where((w) => w.speaker == meetingYou), hasLength(1));
    });

    test('nothing said is nothing written', () {
      expect(
        meetingWords(
          room: [_said(0, 100, '  ')],
          roomPieces: [_piece(0, 1000)],
          call: const [],
          callPieces: const [],
        ),
        isEmpty,
      );
    });
  });

  test('the script names who spoke and when, a run of one speaker joined', () {
    expect(
      meetingScript([
        const TranscriptSegment(s: 4500, e: 6000, t: 'Hello.', speaker: 1),
        const TranscriptSegment(
          s: 6100,
          e: 7000,
          t: 'Can you hear me?',
          speaker: 1,
        ),
        const TranscriptSegment(s: 3725000, e: 3726000, t: 'Yes.', speaker: 0),
      ]),
      '[0:04] The others: Hello. Can you hear me?\n'
      '[1:02:05] You: Yes.',
    );
  });
}
