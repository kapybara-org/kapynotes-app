import '../data/note_attachment.dart';
import 'meeting_folder.dart';

/// Who said a meeting's words, as its transcript numbers them: the person
/// recording, from their microphone, and everyone else, from the
/// computer's sound.
const int meetingYou = 0;
const int meetingOthers = 1;

/// Where [trackMs] into a track made of [pieces] falls in the meeting: the
/// time after the recording started, the gaps between pieces included.
int meetingTimeOf(int trackMs, List<MeetingPiece> pieces) {
  var before = 0;
  for (final piece in pieces) {
    final length = piece.length.inMilliseconds;
    if (trackMs < before + length) {
      return piece.at.inMilliseconds + trackMs - before;
    }
    before += length;
  }
  if (pieces.isEmpty) return trackMs;
  final last = pieces.last;
  return last.at.inMilliseconds +
      last.length.inMilliseconds +
      (trackMs - before);
}

/// Where [meetingMs] is in a track made of [pieces]: for a moment nothing
/// was recorded, where the next piece starts, and past the end, the end.
int trackTimeOf(int meetingMs, List<MeetingPiece> pieces) {
  if (pieces.isEmpty) return meetingMs;
  var before = 0;
  for (final piece in pieces) {
    final at = piece.at.inMilliseconds;
    final length = piece.length.inMilliseconds;
    if (meetingMs < at) return before;
    if (meetingMs < at + length) return before + meetingMs - at;
    before += length;
  }
  return before;
}

/// How long a meeting lasted: to the end of its last piece on either track.
int meetingLengthOf(MeetingTracks tracks) {
  var end = 0;
  for (final piece in [...tracks.callPieces, ...tracks.roomPieces]) {
    final ends = (piece.at + piece.length).inMilliseconds;
    if (ends > end) end = ends;
  }
  return end;
}

/// The stretches nothing was recorded, `(at, length)`: between one piece
/// and the next on whichever track was recording, off the record or asleep.
/// Shorter than [least] isn't a gap, only a change of sound device.
List<(int, int)> meetingGapsOf(
  MeetingTracks tracks, {
  Duration least = const Duration(seconds: 2),
}) {
  final spans = [
    for (final piece in [...tracks.callPieces, ...tracks.roomPieces])
      (piece.at.inMilliseconds, (piece.at + piece.length).inMilliseconds),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  final gaps = <(int, int)>[];
  var end = spans.isEmpty ? 0 : spans.first.$1;
  for (final (start, stop) in spans) {
    if (start - end >= least.inMilliseconds) gaps.add((end, start - end));
    if (stop > end) end = stop;
  }
  return gaps;
}

final RegExp _wordPattern = RegExp(r"[\p{L}\p{N}']+", unicode: true);

Set<String> _words(String text) => {
  for (final match in _wordPattern.allMatches(text.toLowerCase()))
    match.group(0)!,
};

/// A meeting's words in its own time, each said by [meetingYou] or
/// [meetingOthers], in the order they were said.
///
/// [room] and [call] are each track's transcript, timed within the track;
/// the pieces say where each stretch of a track sits in the meeting. A
/// computer without headphones plays the others into its microphone, so a
/// line of the microphone's that mostly repeats what the computer's sound
/// said at the same moment is that echo, and goes.
List<TranscriptSegment> meetingWords({
  required List<TranscriptSegment> room,
  required List<MeetingPiece> roomPieces,
  required List<TranscriptSegment> call,
  required List<MeetingPiece> callPieces,
}) {
  TranscriptSegment moved(
    TranscriptSegment segment,
    List<MeetingPiece> pieces,
    int speaker,
  ) {
    final s = meetingTimeOf(segment.s, pieces);
    final e =
        meetingTimeOf(
          segment.e > segment.s ? segment.e - 1 : segment.s,
          pieces,
        ) +
        1;
    return TranscriptSegment(
      s: s,
      e: e < s ? s : e,
      t: segment.t.trim(),
      speaker: speaker,
    );
  }

  final others = [
    for (final segment in call)
      if (segment.t.trim().isNotEmpty)
        moved(segment, callPieces, meetingOthers),
  ];
  final yours = [
    for (final segment in room)
      if (segment.t.trim().isNotEmpty) moved(segment, roomPieces, meetingYou),
  ];
  const near = 1500;
  final kept = [
    for (final mine in yours)
      if (!_echoes(mine, [
        for (final theirs in others)
          if (theirs.s <= mine.e + near && theirs.e >= mine.s - near) theirs,
      ]))
        mine,
  ];
  return [...others, ...kept]..sort((a, b) {
    final byStart = a.s.compareTo(b.s);
    return byStart != 0 ? byStart : a.speaker!.compareTo(b.speaker!);
  });
}

bool _echoes(TranscriptSegment mine, List<TranscriptSegment> around) {
  if (around.isEmpty) return false;
  final said = _words(mine.t);
  if (said.isEmpty) return true;
  final heard = {for (final theirs in around) ..._words(theirs.t)};
  final shared = said.where(heard.contains).length;
  return shared >= (said.length * 0.6).ceil();
}

/// `m:ss`, or `h:mm:ss` from an hour, of [ms] into a meeting.
String meetingClock(int ms) {
  final total = ms ~/ 1000;
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final seconds = (total % 60).toString().padLeft(2, '0');
  return hours > 0
      ? '$hours:${minutes.toString().padLeft(2, '0')}:$seconds'
      : '$minutes:$seconds';
}

/// The meeting's words as lines of who said what and when, `[12:04] You:
/// …`, one speaker's run of segments joined into one line. Each time is
/// after the meeting's start, or what [time] makes of it.
String meetingScript(
  List<TranscriptSegment> segments, {
  String you = 'You',
  String others = 'The others',
  int Function(int ms)? time,
}) {
  final lines = <String>[];
  int? speaker;
  final run = StringBuffer();
  var at = 0;
  void flush() {
    if (speaker == null || run.isEmpty) return;
    final who = speaker == meetingYou ? you : others;
    lines.add(
      '[${meetingClock(time?.call(at) ?? at)}] $who: ${run.toString().trim()}',
    );
    run.clear();
  }

  for (final segment in segments) {
    if (segment.speaker != speaker || segment.s - at > 60000) {
      flush();
      speaker = segment.speaker;
      at = segment.s;
    }
    run
      ..write(segment.t)
      ..write(' ');
  }
  flush();
  return lines.join('\n');
}
