import 'package:flutter/foundation.dart';
import 'package:timezone/timezone.dart' as tz;

import '../ai/kapy_ai.dart';
import '../data/note.dart';
import '../data/note_attachment.dart';
import '../data/task_board.dart';
import '../ui/notes_grouping.dart';
import 'recap_digest.dart';
import 'recap_period.dart';
import 'recap_record.dart';

/// How far along a recap being made is: [made] of its [parts] are back.
typedef RecapProgress = ({int made, int parts});

/// What a period's recap icon shows.
enum RecapStage {
  /// There is enough in it, and no recap of it yet.
  ready,

  /// A recap of it was made, and opens free.
  made,

  /// Too little in it for a recap ([RecapCounts.tooLittleFor]).
  tooLittle,

  /// It is still going, and the pie shows how much of it has passed.
  going,

  /// A recap of it is being made, and the pie fills as each part comes back.
  making,
}

/// A period's recap icon: its [stage], and what that stage draws.
@immutable
class RecapState {
  const RecapState._(
    this.stage, {
    this.chat,
    this.passed = 0,
    this.made = 0,
    this.parts = 0,
  });

  final RecapStage stage;

  /// The recap made of it, the one made last where two devices each made
  /// one. Set when [stage] is [RecapStage.made].
  final KapyChat? chat;

  /// How much of a period still going has passed, from 0 to 1.
  final double passed;

  /// The parts back and all the parts, while it is [RecapStage.making].
  final int made;
  final int parts;

  @override
  String toString() => 'RecapState(${stage.name})';
}

/// A row on the timeline's rail, top to bottom.
sealed class RecapRow {
  const RecapRow();
}

/// A day's heading and its notes, in the order they were given.
class RecapDayRow extends RecapRow {
  const RecapDayRow(this.day, this.notes);

  final DateTime day;
  final List<Note> notes;
}

/// An earlier month or year folded into one card, or its header when [open],
/// with its days or months under it.
class RecapGroupRow extends RecapRow {
  const RecapGroupRow(
    this.period,
    this.counts,
    this.state, {
    required this.open,
  });

  final RecapPeriod period;

  /// The whole period's counts, which its card shows and its recap reads.
  final RecapCounts counts;
  final RecapState state;
  final bool open;
}

/// The heading over folded cards. "November 2026" is the month's own row
/// and "Earlier this year" the year's, both still going; "Earlier years"
/// has no [period], and neither has "Earlier this week" ([thisWeek]), which
/// heads a desktop's days of this week that reach into last month.
class RecapSectionRow extends RecapRow {
  const RecapSectionRow(this.period, this.counts, this.state)
    : thisWeek = false;

  const RecapSectionRow.thisWeek()
    : period = null,
      counts = null,
      state = null,
      thisWeek = true;

  final RecapPeriod? period;
  final RecapCounts? counts;
  final RecapState? state;
  final bool thisWeek;
}

/// Which cards are open, on this device for as long as the app runs. It is
/// never synced or written down.
class RecapFolds extends ChangeNotifier {
  final Set<RecapPeriod> _open = {};

  bool isOpen(RecapPeriod period) => _open.contains(period);

  /// Opens a folded card, or folds an open one.
  void toggle(RecapPeriod period) {
    if (!_open.remove(period)) _open.add(period);
    notifyListeners();
  }

  /// Opens every card in [periods], such as [RecapTimeline.holding] gives
  /// for a note that search or a link opens.
  void open(Iterable<RecapPeriod> periods) {
    var opened = false;
    for (final period in periods) {
      opened = _open.add(period) || opened;
    }
    if (opened) notifyListeners();
  }

  String? _revealed;

  /// Opens the cards [holding] says fold [noteId] away, the first time it is
  /// asked for that note, so the list being built shows the note that search,
  /// a link or a new selection opened. Listeners aren't told: the caller is
  /// building what they would build. Folding one of those cards afterwards
  /// keeps it folded until another note is revealed, or until the list asks
  /// for none and then for this note again.
  void reveal(
    String? noteId,
    List<RecapPeriod> Function(String noteId) holding,
  ) {
    if (noteId == null) _revealed = null;
    if (noteId == null || noteId == _revealed) return;
    _revealed = noteId;
    _open.addAll(holding(noteId));
  }
}

/// The notes list as the timeline's rail lays it out. Today and the rest of
/// this week go day by day, then this month's earlier days. While those hold
/// fewer than [keptInView] days with notes, the months before show their
/// days too, a whole month at a time under its name, newest first, so the
/// last few weeks are always in view (KAP-960). Then come this year's other
/// earlier months and the earlier years, each folded into a card that
/// carries its counts and its recap's state. A month opens straight to its
/// days, newest first, and a year to its months (KAP-598).
///
/// A day goes under its own month and year, and a period with no notes has
/// no row. This week has no row of its own, and this month and year head
/// their earlier days and months from below it. In January, where the month
/// and the year start on the same day, only the year heads them.
///
/// It counts the [notes] it is given that are not hidden or archived, as
/// [RecapCounts.of] does, so pass NotesStore's active notes: never notes
/// waiting to be deleted.
class RecapTimeline {
  RecapTimeline({
    required List<Note> notes,
    required TaskBoard tasks,
    required DateTime Function(DateTime) displayTime,
    required this.firstWeekday,
    required DateTime now,
    DateTime? Function(Note note)? ownDay,
    Iterable<KapyChat> chats = const [],
    RecapProgress? Function(RecapPeriod period)? making,
    this.daysInView = keptInView,
  }) : _now = displayTime(now),
       _making = making {
    _Kept.keepFor((
      displayTime,
      switch (_now) {
        tz.TZDateTime(:final location) => location.name,
        _ => _now.timeZoneName,
      },
      _now.timeZoneOffset,
      now.timeZoneOffset,
      firstWeekday,
    ));
    today = DateTime(_now.year, _now.month, _now.day);
    week = _period(today, RecapKind.week);
    month = _period(today, RecapKind.month);
    year = _period(today, RecapKind.year);
    final visible = <String>{};
    for (final note in notes) {
      if (note.isHidden || note.isArchived) continue;
      final own = ownDay?.call(note);
      if (waitsForLaterDay(own, today)) continue;
      visible.add(note.id);
      final shown = own ?? _Kept.shownDay(note, note.updatedAt, displayTime);
      // An edit from a clock ahead of this one counts as today's, as the
      // notes list shows it.
      final day = shown.isAfter(today) ? today : shown;
      var tally = _days[_number(day)];
      if (tally == null) {
        _days[_number(day)] = tally = _Day();
        _years.add(day.year);
      }
      tally.notes.add(note);
      for (final voice in note.attachments.whereType<NoteVoiceRef>()) {
        tally.voiceNotes++;
        tally.voiceMs += voice.durationMs;
      }
      _dayOf[note.id] = day;
    }
    for (final item in tasks.done) {
      final at = item.doneAt;
      if (at == null || !visible.contains(item.note.id)) continue;
      (_days[_number(_Kept.shownDay(item, at, displayTime))] ??= _Day())
          .tasksDone++;
    }
    for (final chat in chats) {
      final record = recapOf(chat);
      if (record == null) continue;
      final best = _recaps[record.period];
      if (best == null || record.madeAt.isAfter(best.madeAt)) {
        _recaps[record.period] = (chat: chat, madeAt: record.madeAt);
      }
    }
  }

  /// The [DateTime.weekday] weeks start on.
  final int firstWeekday;

  /// The fewest days with notes the list shows before it folds a month
  /// away, on every device.
  static const keptInView = 15;

  /// [keptInView], but for a test of the folds alone, which passes 0 to fold
  /// every month but this one.
  final int daysInView;

  /// Today, and the week, month and year still going.
  late final DateTime today;
  late final RecapPeriod week;
  late final RecapPeriod month;
  late final RecapPeriod year;

  final DateTime _now;
  final RecapProgress? Function(RecapPeriod period)? _making;
  final Map<int, _Day> _days = {};
  final Map<String, DateTime> _dayOf = {};
  final Set<int> _years = {};
  final Map<RecapPeriod, ({KapyChat chat, DateTime madeAt})> _recaps = {};
  final Map<RecapPeriod, RecapCounts> _counts = {};

  /// The months before this one that show their days rather than fold,
  /// newest first: as many as it takes, with this week and this month, to
  /// show [daysInView] days with notes, or every one there is.
  late final List<RecapPeriod> _shownMonths = () {
    final months = <RecapPeriod>[];
    if (_years.isEmpty) return months;
    final earliest = _years.reduce((a, b) => a < b ? a : b);
    var shown = _daysWithNotes(
      week.first.isBefore(month.first) ? week.first : month.first,
      today,
    );
    for (
      var at = DateTime(month.first.year, month.first.month - 1);
      shown < daysInView && at.year >= earliest;
      at = DateTime(at.year, at.month - 1)
    ) {
      final earlier = _period(at, RecapKind.month);
      final days = _daysWithNotes(earlier.first, _beforeThisWeek(earlier));
      if (days == 0) continue;
      months.add(earlier);
      shown += days;
    }
    return months;
  }();

  late final Set<RecapPeriod> _shown = _shownMonths.toSet();

  /// The rows the rail draws, with the cards [folds] has open opened.
  ///
  /// [todayApart] is a desktop's list (E3, p-H-0): today alone at the top,
  /// then the rest of this month's days under its month's name when this
  /// week starts in it, or this week's under "Earlier this week" when the
  /// week reaches back into last month, which leaves this month no days
  /// before the week.
  List<RecapRow> rows(RecapFolds folds, {bool todayApart = false}) {
    final rows = <RecapRow>[];
    void heading(RecapPeriod? period) => rows.add(
      RecapSectionRow(
        period,
        period == null ? null : countsOf(period),
        period == null ? null : stateOf(period),
      ),
    );
    void section(RecapPeriod? period, List<RecapPeriod> cards) {
      if (cards.isEmpty) return;
      heading(period);
      for (final card in cards) {
        _addCard(rows, folds, card);
      }
    }

    final yesterday = DateTime(today.year, today.month, today.day - 1);
    if (!todayApart) {
      _addDays(rows, week);
      if (_hasEarlierDays(month)) {
        heading(month.first == year.first ? year : month);
        _addDays(rows, month);
      }
    } else if (week.first.isBefore(month.first)) {
      _addRange(rows, today, today);
      if (_hasDays(week.first, yesterday)) {
        rows.add(const RecapSectionRow.thisWeek());
        _addRange(rows, yesterday, week.first);
      }
    } else {
      _addRange(rows, today, today);
      if (_hasDays(month.first, yesterday)) {
        heading(month.first == year.first ? year : month);
        _addRange(rows, yesterday, month.first);
      }
    }
    for (final shown in _shownMonths) {
      heading(shown);
      _addDays(rows, shown);
    }
    if (month.first != year.first) section(year, _monthsIn(year.first.year));
    section(null, [
      for (final number in _years.toList()..sort((a, b) => b - a))
        if (number < year.first.year) ?_shownYear(number),
    ]);
    return rows;
  }

  /// The cards, outermost first, that fold the note [noteId] away, so that
  /// opening them all shows it. None when it sits in this week, this month
  /// or a month that shows its days, or isn't on the timeline.
  List<RecapPeriod> holding(String noteId) {
    final day = _dayOf[noteId];
    if (day == null || !day.isBefore(week.first)) return const [];
    final itsMonth = _period(day, RecapKind.month);
    if (itsMonth == month || _shown.contains(itsMonth)) return const [];
    if (day.year == year.first.year) return [itsMonth];
    return [_period(day, RecapKind.year), itsMonth];
  }

  /// Whether [period]'s card, folded, holds [day]'s notes: a day of the
  /// period before this week, whose days are on the rail already, in a
  /// month that doesn't show its days.
  bool folds(RecapPeriod period, DateTime day) =>
      day.isBefore(week.first) &&
      period.contains(day) &&
      !_shown.contains(_period(day, RecapKind.month));

  /// [period]'s counts, the same as [RecapCounts.of] gives.
  RecapCounts countsOf(RecapPeriod period) => _counts[period] ??= () {
    var notes = 0;
    var tasksDone = 0;
    var voiceNotes = 0;
    var voiceMs = 0;
    for (var n = _number(period.first); n <= _number(period.last); n++) {
      final day = _days[n];
      if (day == null) continue;
      notes += day.notes.length;
      tasksDone += day.tasksDone;
      voiceNotes += day.voiceNotes;
      voiceMs += day.voiceMs;
    }
    return RecapCounts(
      notes: notes,
      tasksDone: tasksDone,
      voiceNotes: voiceNotes,
      voiceMinutes: (voiceMs + 59999) ~/ 60000,
    );
  }();

  /// What [period]'s recap icon shows: one being made first, then one
  /// made, then a period still going, then too little.
  RecapState stateOf(RecapPeriod period) {
    if (_making?.call(period) case final progress?) {
      return RecapState._(
        RecapStage.making,
        made: progress.made,
        parts: progress.parts,
      );
    }
    if (_recaps[period] case final recap?) {
      return RecapState._(RecapStage.made, chat: recap.chat);
    }
    if (period.isOngoing(today)) {
      return RecapState._(RecapStage.going, passed: period.elapsed(_now));
    }
    return countsOf(period).tooLittleFor(period.kind)
        ? const RecapState._(RecapStage.tooLittle)
        : const RecapState._(RecapStage.ready);
  }

  void _addCard(List<RecapRow> rows, RecapFolds folds, RecapPeriod period) {
    final open = folds.isOpen(period);
    rows.add(
      RecapGroupRow(period, countsOf(period), stateOf(period), open: open),
    );
    if (!open) return;
    if (period.kind == RecapKind.year) {
      for (final month in _monthsIn(period.first.year)) {
        _addCard(rows, folds, month);
      }
    } else {
      _addDays(rows, period);
    }
  }

  /// [span]'s days that have notes, newest first: up to today for this
  /// week, and before this week for an earlier span, whose days in this
  /// week are on the rail already.
  void _addDays(List<RecapRow> rows, RecapPeriod span) =>
      _addRange(rows, span == week ? today : _beforeThisWeek(span), span.first);

  /// The days from [last] back to [first] that have notes, newest first.
  void _addRange(List<RecapRow> rows, DateTime last, DateTime first) {
    for (
      var day = last;
      !day.isBefore(first);
      day = DateTime(day.year, day.month, day.day - 1)
    ) {
      final notes = _days[_number(day)]?.notes;
      if (notes == null || notes.isEmpty) continue;
      rows.add(RecapDayRow(day, List.unmodifiable(notes)));
    }
  }

  /// [span]'s last day before this week.
  DateTime _beforeThisWeek(RecapPeriod span) {
    final before = DateTime(
      week.first.year,
      week.first.month,
      week.first.day - 1,
    );
    return span.last.isAfter(before) ? before : span.last;
  }

  /// Whether [span] has notes on days before this week, which it opens to.
  bool _hasEarlierDays(RecapPeriod span) =>
      _hasDays(span.first, _beforeThisWeek(span));

  /// Whether any day from [first] to [last] has notes.
  bool _hasDays(DateTime first, DateTime last) {
    for (var n = _number(first); n <= _number(last); n++) {
      if (_days[n]?.notes.isNotEmpty ?? false) return true;
    }
    return false;
  }

  /// How many days from [first] to [last] have notes.
  int _daysWithNotes(DateTime first, DateTime last) {
    var days = 0;
    for (var n = _number(first); n <= _number(last); n++) {
      if (_days[n]?.notes.isNotEmpty ?? false) days++;
    }
    return days;
  }

  /// [number]'s months before this one that have notes before this week and
  /// fold, newest first.
  List<RecapPeriod> _monthsIn(int number) => [
    for (var index = 12; index >= 1; index--)
      if (_period(DateTime(number, index), RecapKind.month) case final month
          when month.first.isBefore(this.month.first) &&
              !_shown.contains(month) &&
              _hasEarlierDays(month))
        month,
  ];

  RecapPeriod? _shownYear(int number) => _monthsIn(number).isEmpty
      ? null
      : _period(DateTime(number), RecapKind.year);

  RecapPeriod _period(DateTime day, RecapKind kind) =>
      _Kept.periods[(day, kind)] ??= RecapPeriod.containing(
        day,
        kind,
        firstWeekday: firstWeekday,
      );

  /// [date]'s calendar day as a number, whole days since 1 January 1970.
  static int _number(DateTime date) => _Kept.numbers[date] ??=
      DateTime.utc(date.year, date.month, date.day).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;
}

/// What every timeline works out the same way, kept from one to the next
/// while the zones and the first weekday stay as they were (KAP-518).
///
/// The rail builds a new timeline on every keystroke, and turning each note's
/// edit time into a day, and each day into its periods, asks the time zone
/// again for every one of them.
abstract final class _Kept {
  static Object? _key;
  static Expando<(DateTime, DateTime)> _days = Expando();
  static final Map<DateTime, int> numbers = {};
  static final Map<(DateTime, RecapKind), RecapPeriod> periods = {};

  /// Starts over unless [key] names the zones and first weekday of the last
  /// timeline.
  static void keepFor(Object key) {
    if (key == _key) return;
    _key = key;
    _days = Expando();
    numbers.clear();
    periods.clear();
  }

  /// The day [instant] shows on, as [dayShown] gives it, kept on [holder]: a
  /// note or a task, which never change.
  static DateTime shownDay(
    Object holder,
    DateTime instant,
    DateTime Function(DateTime) displayTime,
  ) {
    if (_days[holder] case (final at, final day) when at == instant) {
      return day;
    }
    final day = dayShown(instant, displayTime);
    _days[holder] = (instant, day);
    return day;
  }
}

/// What one day holds, counted once so that every period sums its days.
class _Day {
  final List<Note> notes = [];
  int tasksDone = 0;
  int voiceNotes = 0;
  int voiceMs = 0;
}
