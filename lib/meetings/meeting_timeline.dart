import '../data/note_attachment.dart';
import 'meeting_words.dart';

/// One row of a meeting's timeline: what happened [ms] after the start, or
/// a stretch of [notRecorded] milliseconds nothing was recorded.
class MeetingRow {
  const MeetingRow(this.ms, this.t, {this.notRecorded});

  final int ms;
  final String t;
  final int? notRecorded;

  @override
  bool operator ==(Object other) =>
      other is MeetingRow &&
      other.ms == ms &&
      other.t == t &&
      other.notRecorded == notRecorded;

  @override
  int get hashCode => Object.hash(ms, t, notRecorded);

  @override
  String toString() => 'MeetingRow($ms, $t, $notRecorded)';
}

/// How often a timeline made without Kapy AI marks a long stretch.
const int meetingTimelineEvery = 10 * 60000;

/// The most words a row made without Kapy AI quotes.
const int meetingQuoteMax = 80;

/// [ref]'s timeline: Kapy AI's moments, or without them the first words of
/// each recorded stretch and of every [meetingTimelineEvery] in it, with
/// each stretch that wasn't recorded between them.
List<MeetingRow> meetingTimeline(NoteMeetingRef ref) {
  final rows = <MeetingRow>[
    for (final (at, length) in ref.gaps)
      MeetingRow(at, 'Not recorded', notRecorded: length),
  ];
  final moments = ref.outline?.timeline ?? const [];
  if (moments.isNotEmpty) {
    rows.addAll([
      for (final moment in moments) MeetingRow(moment.ms, moment.t),
    ]);
  } else {
    final segments = ref.transcript?.segments ?? const [];
    final starts = [0, for (final (at, length) in ref.gaps) at + length];
    var next = 0;
    var stretch = 0;
    for (final segment in segments) {
      while (stretch + 1 < starts.length && segment.s >= starts[stretch + 1]) {
        stretch++;
        next = starts[stretch];
      }
      if (segment.s < next) continue;
      rows.add(MeetingRow(segment.s, _quote(segment.t)));
      next =
          segment.s -
          (segment.s - starts[stretch]) % meetingTimelineEvery +
          meetingTimelineEvery;
    }
  }
  rows.sort((a, b) => a.ms.compareTo(b.ms));
  return rows;
}

String _quote(String text) {
  final line = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (line.length <= meetingQuoteMax) return line;
  final cut = line.substring(0, meetingQuoteMax);
  final space = cut.lastIndexOf(' ');
  return '${(space > meetingQuoteMax ~/ 2 ? cut.substring(0, space) : cut).trimRight()}…';
}

/// "8 sec", "3 min", "1 hr 12 min".
String meetingSpan(int ms) {
  final seconds = (ms / 1000).round();
  if (seconds < 60) return '$seconds sec';
  final minutes = (ms / 60000).round();
  if (minutes < 60) return '$minutes min';
  final rest = minutes % 60;
  return rest == 0 ? '${minutes ~/ 60} hr' : '${minutes ~/ 60} hr $rest min';
}

/// Who said [segment]: "You", or "The others".
String meetingSpeaker(int? speaker) =>
    speaker == meetingYou ? 'You' : 'The others';
