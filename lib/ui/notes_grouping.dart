import 'package:material_ui/material_ui.dart';

import '../core/region_time.dart';
import '../data/layout_prefs.dart';
import '../data/note.dart';
import 'sidebar_timestamp.dart';

/// How far back the notes list reaches: the notes filter's When menu.
enum NotesWhen {
  anyTime('Any time', 'at any time'),
  today('Today', 'today'),
  thisWeek('This week', 'this week'),
  lastWeek('Last week', 'last week'),
  thisMonth('This month', 'this month');

  const NotesWhen(this.label, this.phrase);

  /// What the View menu's When row and the list's chip say: "This week".
  final String label;

  /// How a sentence says it: "No notes this week".
  final String phrase;

  /// The days it covers on [today], in weeks that start on [firstWeekday],
  /// a [DateTime.weekday]; null for any time.
  DaySpan? span({required DateTime today, required int firstWeekday}) {
    DateTime after(DateTime day, int days) =>
        DateTime(day.year, day.month, day.day + days);
    final week = after(today, -((today.weekday - firstWeekday) % 7));
    return switch (this) {
      NotesWhen.anyTime => null,
      NotesWhen.today => DaySpan(today, today),
      NotesWhen.thisWeek => DaySpan(week, after(week, 6)),
      NotesWhen.lastWeek => DaySpan(after(week, -7), after(week, -1)),
      NotesWhen.thisMonth => DaySpan(
        DateTime(today.year, today.month),
        DateTime(today.year, today.month + 1, 0),
      ),
    };
  }

  /// What this span covers on [today], beside it in When's menu: "Wed 19",
  /// "10–16 Nov" or "November", and nothing for any time.
  String? detail({required DateTime today, required int firstWeekday}) {
    final span = this.span(today: today, firstWeekday: firstWeekday);
    if (span == null) return null;
    return switch (this) {
      NotesWhen.today => SidebarTimestamp.weekdayAndDay(today),
      NotesWhen.thisMonth => SidebarTimestamp.monthName(today),
      _ => SidebarTimestamp.dayRange(span.first, span.last),
    };
  }
}

/// The days a When span reaches over, from [first] to [last].
class DaySpan {
  const DaySpan(this.first, this.last);

  final DateTime first;
  final DateTime last;

  bool covers(DateTime day) => !day.isBefore(first) && !day.isAfter(last);
}

/// The [DateTime.weekday] weeks start on where the app is used: the device's
/// own setting when it gave one, else Sunday, which is what the app's
/// localizations have always said. See [RegionTime].
int firstWeekday(BuildContext context) {
  final set = RegionTime.current.value.firstWeekday;
  if (set != null) return set;
  final index = MaterialLocalizations.of(context).firstDayOfWeekIndex;
  return index == 0 ? DateTime.sunday : index;
}

/// The calendar day [instant] falls on, as the list shows times.
DateTime dayShown(DateTime instant, DateTime Function(DateTime) displayTime) {
  final shown = displayTime(instant);
  return DateTime(shown.year, shown.month, shown.day);
}

/// The day a note sits under in the list: the day it was given, or the day it
/// was last edited when it has none of its own. Grouping by day, When and the
/// days that show notes all ask this.
DateTime noteDay(
  Note note,
  DateTime Function(DateTime) displayTime, {
  DateTime? ownDay,
}) => ownDay ?? dayShown(note.updatedAt, displayTime);

/// [noteDay] for many notes in a row. Making a local midnight asks the
/// system for its time zone, so each day's is made once however many notes
/// it holds: a notebook's page and the week's dots go through every note on
/// each redraw.
DateTime Function(Note note, {DateTime? ownDay}) noteDays(
  DateTime Function(DateTime) displayTime,
) {
  final midnights = <int, DateTime>{};
  return (note, {ownDay}) {
    if (ownDay != null) return ownDay;
    final shown = displayTime(note.updatedAt);
    return midnights.putIfAbsent(
      (shown.year * 100 + shown.month) * 100 + shown.day,
      () => DateTime(shown.year, shown.month, shown.day),
    );
  };
}

/// Whether a note given the day [own] waits for a day after [today]: it stays
/// off the lists until that day, found by its day in the week or the month,
/// or by search.
bool waitsForLaterDay(DateTime? own, DateTime today) =>
    own != null && own.isAfter(DateTime(today.year, today.month, today.day));

/// A heading in the notes list, and the notes under it. [day] is the one day
/// a group by day holds, so its notes need give only their time; null for
/// every other grouping.
typedef NoteGroup = ({
  String label,
  String? detail,
  List<Note> notes,
  DateTime? day,
});

/// [notes] under the headings [grouping] gives them, each group keeping the
/// order the notes came in: a heading for each day, newest first; one for
/// each first tag, by name, and then the untagged; or one for each first
/// letter of the titles, sorted A to Z, with anything that is not a letter
/// last.
/// [ownDay] is the day a note was given, where it has one: grouping by day
/// leaves out those waiting for a day after [today], and puts the rest under
/// the day they were given rather than the day they were last edited.
List<NoteGroup> groupNotes(
  List<Note> notes,
  NotesGrouping grouping, {
  required DateTime today,
  required DateTime Function(DateTime) displayTime,
  required String? Function(Note note) firstTag,
  DateTime? Function(Note note)? ownDay,
}) {
  final groups = <Object?, NoteGroup>{};
  void add(Object? key, String Function() label, Note note, {DateTime? day}) =>
      groups
          .putIfAbsent(
            key,
            () => (label: label(), detail: null, notes: <Note>[], day: day),
          )
          .notes
          .add(note);

  switch (grouping) {
    case NotesGrouping.byDate:
      final dayOf = noteDays(displayTime);
      for (final note in notes) {
        final own = ownDay?.call(note);
        if (waitsForLaterDay(own, today)) continue;
        final day = dayOf(note, ownDay: own);
        // The page's week already says which day Today and Yesterday are.
        add(
          day,
          () => SidebarTimestamp.dayHeading(day, today: today).$1,
          note,
          day: day,
        );
      }
      final days = groups.keys.cast<DateTime>().toList()
        ..sort((a, b) => b.compareTo(a));
      return [for (final day in days) groups[day]!];
    case NotesGrouping.byTag:
      for (final note in notes) {
        final tag = firstTag(note);
        add(tag?.toLowerCase(), () => tag ?? 'No tag', note);
      }
      final names = groups.keys.whereType<String>().toList()..sort();
      return [for (final name in names) groups[name]!, ?groups[null]];
    case NotesGrouping.aToZ:
      final sorted = [...notes]
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      for (final note in sorted) {
        final first = note.name.trimLeft().runes.firstOrNull;
        final letter = first == null
            ? null
            : String.fromCharCode(first).toUpperCase();
        final key = letter != null && _letter.hasMatch(letter) ? letter : null;
        add(key, () => key ?? '#', note);
      }
      return [
        for (final entry in groups.entries)
          if (entry.key != null) entry.value,
        ?groups[null],
      ];
  }
}

final _letter = RegExp(r'^\p{L}', unicode: true);
