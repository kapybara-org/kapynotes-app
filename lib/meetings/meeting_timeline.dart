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

/// How long [ref]'s sound is: the meeting's length without the stretches
/// nothing was recorded, off the record or asleep.
int meetingSoundMs(NoteMeetingRef ref) {
  var off = 0;
  for (final (_, length) in ref.gaps) {
    off += length;
  }
  return (ref.durationMs - off).clamp(0, ref.durationMs);
}

/// Where [ms] after [ref]'s start is in its sound: what was recorded before
/// it, with a moment nothing was recorded at where the sound goes on.
int meetingSoundAt(NoteMeetingRef ref, int ms) {
  var off = 0;
  for (final (at, length) in ref.gaps) {
    if (ms <= at) break;
    off += ms - at < length ? ms - at : length;
  }
  return ms - off;
}

/// Where [soundMs] into [ref]'s sound is after its start: past every
/// stretch nothing was recorded before it.
int meetingAtSound(NoteMeetingRef ref, int soundMs) {
  var ms = soundMs;
  for (final (at, length) in ref.gaps) {
    if (at > ms) break;
    ms += length;
  }
  return ms;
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

/// [ref] as plain markdown, for an export or a copy that can't carry the
/// block: what the meeting came to, then who said what. Times are into the
/// sound, as its player shows them, which read the same in any time zone.
String meetingMarkdown(NoteMeetingRef ref) {
  final out = <String>[];
  void section(String title, List<String> lines) {
    if (lines.isEmpty) return;
    if (out.isNotEmpty) out.add('');
    out
      ..add('**$title**')
      ..addAll(lines);
  }

  String clock(int ms) => meetingClock(meetingSoundAt(ref, ms));
  final outline = ref.outline;
  final summary = outline?.summary.trim() ?? '';
  if (summary.isNotEmpty) section('Summary', [summary]);
  section('Decisions', [
    for (final decision in outline?.decisions ?? const <MeetingMoment>[])
      '- [${clock(decision.ms)}] ${decision.t}',
  ]);
  section('To-dos', [
    for (final todo in outline?.todos ?? const <MeetingTodo>[])
      '- [ ] ${todo.t}'
          '${[?todo.who, ?todo.due].isEmpty ? '' : ' (${[?todo.who, ?todo.due].join(', ')})'}',
  ]);
  section('Timeline', [
    for (final row in meetingTimeline(ref))
      row.notRecorded == null
          ? '- [${clock(row.ms)}] ${row.t}'
          : '- [${clock(row.ms)}] ${row.t} · ${meetingSpan(row.notRecorded!)}',
  ]);
  final segments = ref.transcript?.segments ?? const <TranscriptSegment>[];
  section('Transcript', [
    for (final line in meetingScript(
      segments,
      time: (ms) => meetingSoundAt(ref, ms),
    ).split('\n'))
      if (line.trim().isNotEmpty) '$line  ',
  ]);
  return out.join('\n');
}
