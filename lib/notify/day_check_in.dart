import 'package:clock/clock.dart';

import '../data/check_in_prefs.dart';
import '../data/note.dart';
import '../data/note_days.dart';
import '../data/notes_store.dart';
import '../data/task_repeat.dart' show dateOnlyOf;
import 'reminder.dart';

/// The day's question, as its notification says it. Nothing else shows on
/// the lock screen: never a word of a note.
const String checkInTitle = 'How was your day?';

/// Whether [note] is a day's entry: its first line is
/// [Note.dayEntryTitle], one a day on that day's page.
bool isDayEntry(Note note) => note.title.trim() == Note.dayEntryTitle;

/// Whether [note] holds anything under its name: words, a picture, a
/// recording or a drawing. An entry with its name alone was never written.
bool hasDayWords(Note note) =>
    (!note.isEmpty && note.body.trim() != Note.dayEntryTitle) ||
    note.attachments.isNotEmpty ||
    !(note.drawing?.isEmpty ?? true);

/// [day]'s entry among [notes], the one written in last when there are
/// several, or null when it has none. [dayOf] says which day a note sits
/// on. One archived, deleted or hidden isn't looked for: a hidden note says
/// nothing of itself until Hidden Notes is open.
Note? dayEntryOf(
  Iterable<Note> notes,
  DateTime day,
  DateTime Function(Note note) dayOf,
) {
  Note? found;
  for (final note in notes) {
    if (note.isArchived || note.isTrashed || note.isHidden) continue;
    if (!isDayEntry(note) || !_sameDay(dayOf(note), day)) continue;
    if (found == null || note.updatedAt.isAfter(found.updatedAt)) {
      found = note;
    }
  }
  return found;
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// The system's id of [day]'s question.
int checkInId(DateTime day) =>
    reminderId(ReminderKind.checkIn, dayKey(dateOnlyOf(day)));

/// The day's question at [minute] for the next [checkInWindow] days from
/// [today], or from tomorrow when today is [answered]. The scheduler hands
/// over those still ahead, so one today whose time has passed waits only
/// where the app keeps the schedule, and only until midnight.
/// With [call], each offers a call with Kapy beside Write.
List<Reminder> checkInReminders({
  required DateTime today,
  required int minute,
  required bool answered,
  bool call = false,
}) {
  final from = dateOnlyOf(today);
  return [
    for (var i = answered ? 1 : 0; i < checkInWindow; i++)
      _question(DateTime(from.year, from.month, from.day + i), minute, call),
  ];
}

Reminder _question(DateTime day, int minute, bool call) => Reminder(
  kind: ReminderKind.checkIn,
  recordId: dayKey(day),
  noteId: '',
  day: day,
  minute: minute,
  title: checkInTitle,
  body: '',
  actions: [ReminderAction.write, if (call) ReminderAction.call],
);

/// The questions that must no longer show though one may still be on
/// screen: the last [checkInWindow] days before [today], and today's once
/// it is [answered]. Nobody is asked about yesterday.
List<int> staleCheckIns({required DateTime today, required bool answered}) {
  final from = dateOnlyOf(today);
  return [
    if (answered) checkInId(from),
    for (var i = 1; i <= checkInWindow; i++)
      checkInId(DateTime(from.year, from.month, from.day - i)),
  ];
}

/// The day's question for the scheduler: while [prefs] says it's on, one
/// a day at the person's time, quiet on a day whose entry already has
/// words in it, on this device or arrived from another. Off, it asks
/// nothing and takes back whatever it had asked.
class DayCheckIn {
  DayCheckIn({
    required this.prefs,
    required NotesStore notes,
    required NoteDayStore? days,
    DateTime Function()? now,
  }) : _notes = notes,
       _days = days,
       _now = now ?? (() => clock.now());

  final CheckInPrefs prefs;
  final NotesStore _notes;
  final NoteDayStore? _days;
  final DateTime Function() _now;

  /// Today on this device's clock, the clock the question keeps.
  DateTime get today => dateOnlyOf(_now());

  /// The day a note sits on: the day it was given, or else the day it was
  /// started, on the same clock as [today].
  DateTime dayOf(Note note) {
    if (_days?.shownDayOf(note.id) case final day?) return day;
    return dateOnlyOf(note.createdAt.toLocal());
  }

  /// [day]'s entry, written in or not.
  Note? entryOf(DateTime day) =>
      dayEntryOf(_notes.allNotes, dateOnlyOf(day), dayOf);

  /// Today's entry, written in or not.
  Note? get todaysEntry => entryOf(today);

  /// The day a tapped question opens: the [day] it asked about, or today
  /// when it says none or a day still to come.
  DateTime askedDay(DateTime? day) {
    final asked = day == null ? null : dateOnlyOf(day);
    return asked == null || asked.isAfter(today) ? today : asked;
  }

  /// A new entry for [day], under its name alone: made by the app, in no
  /// notebook, never hidden, and on that day.
  Note makeEntry(DateTime day) {
    final note = _notes.create(body: Note.dayEntryBody, authored: false);
    _days?.startOn(note.id, dateOnlyOf(day));
    return note;
  }

  /// Whether today is answered: its entry has words in it.
  bool get answered {
    final entry = todaysEntry;
    return entry != null && hasDayWords(entry);
  }

  /// What the scheduler hands over.
  List<Reminder> get reminders => prefs.isOn
      ? checkInReminders(
          today: today,
          minute: prefs.minute,
          answered: answered,
          call: prefs.callOffered,
        )
      : const [];

  /// What the scheduler takes back. Off, nothing: what was still to come
  /// goes with the next pass, as any reminder no longer wanted does.
  List<int> get stale =>
      prefs.isOn ? staleCheckIns(today: today, answered: answered) : const [];
}
