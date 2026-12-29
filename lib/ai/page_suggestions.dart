import 'kapy_ai.dart';
import 'posts.dart' show postSuggestion;
import '../recaps/recap_period.dart';

/// Which tab a phone's ask bar is opened from, for what it suggests.
enum KapyPage { notes, tasks, calendar }

/// What a suggestion is about, for the mark before it.
enum KapySuggestionMark { tasks, note, catchUp, meeting, day, write }

/// A question the ask bar offers before anything is typed: its words, which
/// are what is asked, and what it is asked about, a note or a period, when
/// it names one.
class KapyPageSuggestion {
  const KapyPageSuggestion(this.text, this.mark, {this.noteId, this.period});

  final String text;
  final KapySuggestionMark mark;
  final String? noteId;
  final RecapPeriod? period;

  @override
  bool operator ==(Object other) =>
      other is KapyPageSuggestion &&
      other.text == text &&
      other.mark == mark &&
      other.noteId == noteId &&
      other.period == period;

  @override
  int get hashCode => Object.hash(text, mark, noteId, period);
}

/// A note a suggestion names: its id and its title as the list shows it.
typedef KapyNamedNote = ({String id, String title});

/// What the page on screen holds, read on the phone from the note store, the
/// task board and the calendar it already has. None of it is sent anywhere:
/// only a suggestion tapped is asked, as any question is.
class KapyPageFacts {
  const KapyPageFacts({
    required this.now,
    this.yesterday,
    this.lastNoteToday,
    this.week,
    this.openTasksToday = 0,
    this.busiestNote,
    this.doneThisWeek,
    this.nextMeeting,
    this.nextPerson,
    this.lastWithPerson,
    this.laterToday = false,
  });

  final DateTime now;

  /// Yesterday, while Kapy AI can read it: null when it holds nothing.
  final RecapPeriod? yesterday;

  /// The note last written today, for Sum up.
  final KapyNamedNote? lastNoteToday;

  /// This week, while Kapy AI can read it.
  final RecapPeriod? week;

  /// How many tasks are open for today, and the note most of them are in.
  final int openTasksToday;
  final KapyNamedNote? busiestNote;

  /// This week, while tasks were ticked in it.
  final RecapPeriod? doneThisWeek;

  /// The next meeting not over yet, today's or tomorrow's.
  final String? nextMeeting;

  /// The first name of someone else in [nextMeeting], and the last note with
  /// the same people, for what was agreed then.
  final String? nextPerson;
  final KapyNamedNote? lastWithPerson;

  /// Whether anything is still on today after [now]: an event or a timed
  /// task.
  final bool laterToday;
}

/// The most the bar suggests at once.
const int kapyMostSuggestions = 3;

/// [title] as a suggestion quotes it: on one line, cut short past 40.
String _quoted(String title) {
  final line = title.replaceAll(RegExp(r'\s+'), ' ').trim();
  final runes = line.runes.toList();
  final cut = runes.length <= 40
      ? line
      : '${String.fromCharCodes(runes.take(39)).trimRight()}…';
  return '“$cut”';
}

/// What the bar suggests on [page], from [facts]: each only while what it is
/// about is there, and never more than [kapyMostSuggestions].
List<KapyPageSuggestion> kapyPageSuggestions(
  KapyPage page,
  KapyPageFacts facts,
) {
  final suggestions = switch (page) {
    KapyPage.notes => [
      if (facts.yesterday case final yesterday?)
        KapyPageSuggestion(
          'What’s still open from yesterday?',
          KapySuggestionMark.tasks,
          period: yesterday,
        ),
      if (facts.lastNoteToday case final note? when note.title.trim() != '')
        KapyPageSuggestion(
          'Sum up ${_quoted(note.title)}',
          KapySuggestionMark.note,
          noteId: note.id,
        ),
      if (facts.week case final week?)
        KapyPageSuggestion(
          'Catch me up on this week',
          KapySuggestionMark.catchUp,
          period: week,
        ),
    ],
    KapyPage.tasks => [
      if (facts.openTasksToday > 1)
        const KapyPageSuggestion(
          'What should I do first?',
          KapySuggestionMark.tasks,
        ),
      if (facts.busiestNote case final note? when note.title.trim() != '')
        KapyPageSuggestion(
          'What’s left in ${_quoted(note.title)}?',
          KapySuggestionMark.note,
          noteId: note.id,
        ),
      if (facts.doneThisWeek case final week?)
        KapyPageSuggestion(
          'What did I get done this week?',
          KapySuggestionMark.catchUp,
          period: week,
        ),
    ],
    KapyPage.calendar => [
      if (facts.nextMeeting case final meeting? when meeting.trim() != '')
        KapyPageSuggestion(
          'Get me ready for ${_quoted(meeting)}',
          KapySuggestionMark.meeting,
        ),
      if ((facts.nextPerson, facts.lastWithPerson) case (
        final person?,
        final note?,
      ) when person.trim() != '')
        KapyPageSuggestion(
          'What did ${person.trim()} and I agree on last time?',
          KapySuggestionMark.note,
          noteId: note.id,
        ),
      if (facts.laterToday && facts.now.hour < 17)
        const KapyPageSuggestion(
          'What’s on this afternoon?',
          KapySuggestionMark.day,
        ),
    ],
  };
  return suggestions.take(kapyMostSuggestions).toList();
}

/// What the bar suggests inside a note, asked about that note: its tasks,
/// a summary, for a meeting's note with someone in it the follow-up, and
/// with [post], a note Make a post is offered on, a post; never more than
/// [kapyMostSuggestions].
List<KapyPageSuggestion> kapyNoteSuggestions({
  String? person,
  bool post = false,
}) => [
  const KapyPageSuggestion('Make tasks from this', KapySuggestionMark.tasks),
  const KapyPageSuggestion('Sum it up', KapySuggestionMark.note),
  if (person != null && person.trim().isNotEmpty)
    KapyPageSuggestion(
      'Write the follow-up to ${person.trim()}',
      KapySuggestionMark.write,
    ),
  if (post) const KapyPageSuggestion(postSuggestion, KapySuggestionMark.write),
].take(kapyMostSuggestions).toList();

/// What a meeting's note suggests once what was said is written down,
/// asked about that note only: the follow-up, what was agreed, and what was
/// missed. [person] is the first of the others by first name, when the
/// meeting names anyone, whom the follow-up is to; what was agreed is
/// everyone's.
List<KapyPageSuggestion> kapyMeetingSuggestions({String? person}) {
  final name = person?.trim() ?? '';
  return [
    KapyPageSuggestion(
      name.isEmpty ? 'Write the follow-up' : 'Write the follow-up to $name',
      KapySuggestionMark.write,
    ),
    const KapyPageSuggestion('What did we agree on?', KapySuggestionMark.note),
    const KapyPageSuggestion('Anything I missed?', KapySuggestionMark.catchUp),
  ];
}

/// Whether anything can answer [ai]'s questions: Kapy AI Cloud on Pro or a
/// trial, a model on the device, or a connected account. With nothing, the
/// box offers no suggestions, and asking shows the Pro notice (B9).
bool kapyAnyoneAnswers(KapyAi ai) =>
    ai.isPro ||
    ai.onTrial ||
    switch (ai.device.status) {
      DeviceModelStatus.builtIn || DeviceModelStatus.ready => true,
      _ => false,
    } ||
    ai.accounts.any((account) => account.status == KapyAccountStatus.connected);
