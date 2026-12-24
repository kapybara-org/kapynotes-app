import '../calendar/calendar_model.dart';

/// What a "Get me ready" answer may name and open (F11, V10).
enum KapyLinkKind { meeting, note, task }

/// A meeting, a note or a task a meeting's answer names: its [title] as
/// written, and the [id] that opens it (a note's or a task's, or for a
/// meeting, the key it has on this device, held in memory only).
class KapyLink {
  const KapyLink(this.kind, this.id, this.title);

  final KapyLinkKind kind;
  final String id;
  final String title;

  @override
  bool operator ==(Object other) =>
      other is KapyLink &&
      other.kind == kind &&
      other.id == id &&
      other.title == title;

  @override
  int get hashCode => Object.hash(kind, id, title);
}

/// What Kapy AI reads about a meeting a question names: [text], the
/// meeting, the people in it and what's still open, read as one more note;
/// the earlier [noteIds] it reads beside it; and the [links] its answer
/// may name.
class KapyMeetingBrief {
  const KapyMeetingBrief({
    required this.text,
    this.noteIds = const [],
    this.links = const [],
  });

  final String text;
  final List<String> noteIds;
  final List<KapyLink> links;
}

/// Finds the meeting [question] is about among what the calendar already
/// holds, or null for a question about none.
typedef KapyMeetingReader = KapyMeetingBrief? Function(String question);

/// The title Kapy AI reads a meeting under: an entry from the calendar,
/// never one of the person's notes.
const String kapyMeetingTitle = 'Meeting from your calendar';

/// What a question about a meeting is about, so the answer takes the
/// meeting from the calendar rather than from times written in notes.
const String kapyMeetingLine =
    'About my meeting in "$kapyMeetingTitle", which Kapy Notes read from my '
    'calendar just now:';

/// Words a question names its meeting with that say nothing of which.
const _plain = {
  'with',
  'from',
  'about',
  'meeting',
  'meetings',
  'call',
  'ready',
  'review',
  'sync',
  'weekly',
  'daily',
  'team',
  'chat',
  'this',
  'that',
  'next',
  'today',
  'tomorrow',
  'notes',
  'note',
  'prep',
  'prepare',
};

final RegExp _word = RegExp(r'[\p{L}\p{N}]+', unicode: true);

Set<String> _words(String text) => {
  for (final match in _word.allMatches(text.toLowerCase())) match[0]!,
};

/// A question about getting ready for a meeting: only these read the
/// calendar.
final RegExp _aboutMeeting = RegExp(
  r'\b(get (me )?ready|ready for|prepare|prep|brief me|meeting|agenda)\b',
  caseSensitive: false,
);

/// One that names no meeting but means the next.
final RegExp _next = RegExp(
  r'\b(get me ready|next meeting|my meeting)\b',
  caseSensitive: false,
);

/// The one of [titles] that [question] asks to get ready for: the title
/// sharing the most telling words with it, or for "get me ready" naming
/// none, [next]. Null for a question about no meeting.
int? namedMeeting(String question, List<String> titles, {int? next}) {
  if (!_aboutMeeting.hasMatch(question)) return null;
  final asked = _words(question);
  int? best;
  var most = 0;
  for (final (i, title) in titles.indexed) {
    final shared = _words(title)
        .where((word) => word.length >= 3 && !_plain.contains(word))
        .where(asked.contains)
        .length;
    if (shared > most) {
      most = shared;
      best = i;
    }
  }
  if (best != null) return best;
  return _next.hasMatch(question) ? next : null;
}

/// The meeting of [events] that [question] asks to get ready for: a timed
/// one, since an all-day event is no meeting, or for "get me ready" naming
/// none, the next not over by [now]. Null for a question about no meeting.
CalendarEvent? askedMeeting(
  String question,
  List<CalendarEvent> events, {
  required DateTime now,
}) {
  final timed = [
    for (final event in events)
      if (!event.allDay) event,
  ];
  final next = timed.indexWhere((event) => event.end.isAfter(now));
  final picked = namedMeeting(question, [
    for (final event in timed) event.title,
  ], next: next < 0 ? null : next);
  return picked == null ? null : timed[picked];
}
