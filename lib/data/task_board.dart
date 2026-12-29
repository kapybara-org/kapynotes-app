import 'dart:math' as math;

import '../crdt/note_doc.dart';
import 'note.dart';
import 'task_details.dart';
import 'task_index.dart';
import 'task_lines.dart';

/// A task as Tasks shows it: its record, the note it lives in, and the words
/// on its line.
class TaskItem {
  const TaskItem({
    required this.entry,
    required this.note,
    required this.words,
    required this.line,
    this.details,
    this.demoted = false,
    this.groupDone = 0,
    this.groupTotal = 1,
  });

  final TaskEntry entry;
  final Note note;
  final String words;

  /// Its line in the note's text, as the board read it.
  final TaskLine line;

  /// The lines indented under it, as the board read them.
  final TaskDetails? details;

  String get id => entry.id;
  bool get dotted => entry.dot.v;

  /// Do now, unless another open task's Do now is newer (two devices can
  /// each make a different task Do now before they hear of each other).
  bool get doNow => entry.doNow.v && !demoted;

  /// Whether a newer Do now elsewhere has taken this task's, which is still
  /// stored on its record.
  final bool demoted;

  /// Done and total for this task and the smaller tasks indented under it.
  /// A task with none is 0 of 1, or 1 of 1 once it is done.
  final int groupDone;
  final int groupTotal;

  bool get hasGroup => groupTotal > 1;
  DateTime? get doneAt => switch (entry.doneAt.v) {
    final at? => DateTime.fromMillisecondsSinceEpoch(at),
    null => null,
  };

  TaskItem asPicked() => TaskItem(
    entry: entry,
    note: note,
    words: words,
    line: line,
    details: details,
    demoted: true,
    groupDone: groupDone,
    groupTotal: groupTotal,
  );

  /// When it was last added, put back, picked, edited or kept.
  int get lastTouched => [
    entry.addedAt,
    entry.enteredAt,
    entry.touchedAt,
  ].reduce((a, b) => a > b ? a : b);
}

/// Every task the person can act on, read from the task index and the
/// notes: the one list in its fixed order, and what is done, newest first.
///
/// A note's tasks count while the note is in My notes or a shared space.
/// Archived and hidden notes are left out, and so are drawings.
class TaskBoard {
  TaskBoard._(this.open, this.done, this.home);

  /// The note a task with no note of its own goes into: the oldest of the
  /// person's own notes called [homeTitle], made on first use.
  static const String homeTitle = 'Tasks';

  /// How long a task can sit untouched before it asks whether it is still
  /// wanted.
  static const Duration staleAfter = Duration(days: 14);

  /// Whether [note]'s checkbox lines are tasks: not a drawing, and not
  /// archived, hidden or deleted.
  static bool counts(Note note) =>
      !(note.isDrawing || note.isArchived || note.isHidden || note.isTrashed);

  factory TaskBoard.read({
    required Iterable<TaskEntry> entries,
    required List<Note> notes,
    required NoteDoc? Function(String noteId) docOf,
    TaskBoardMemo? memo,
  }) {
    final next = memo == null ? null : <String, _NoteTasks>{};
    final byNote = <String, List<TaskEntry>>{};
    for (final entry in entries) {
      if (entry.dismissed.v) continue;
      (byNote[entry.noteId] ??= []).add(entry);
    }
    Note? home;
    final open = <TaskItem>[];
    final done = <TaskItem>[];
    for (final note in notes) {
      if (!counts(note)) continue;
      if (_mayBeHome(note) &&
          (home == null || note.createdAt.isBefore(home.createdAt))) {
        home = note;
      }
      final mine = byNote[note.id];
      if (mine == null) continue;
      mine.sort((a, b) => a.addedAt.compareTo(b.addedAt));
      final kept = memo?._kept[note.id];
      final version = memo?.docVersion(note.id);
      final tasks =
          kept != null &&
              identical(kept.note, note) &&
              kept.version == version &&
              _sameEntries(kept.entries, mine)
          ? kept
          : _readNote(note, mine, docOf(note.id), version);
      if (tasks == null) continue;
      next?[note.id] = tasks;
      open.addAll(tasks.open);
      done.addAll(tasks.done);
    }
    memo?._kept = next!;
    open.sort(listOrder);
    done.sort((a, b) => b.entry.doneAt.v!.compareTo(a.entry.doneAt.v!));
    TaskItem? newest;
    for (final item in open) {
      if (!item.entry.doNow.v) continue;
      final held = newest?.entry.doNow.at;
      if (held == null ||
          item.entry.doNow.at > held ||
          (item.entry.doNow.at == held && item.id.compareTo(newest!.id) > 0)) {
        newest = item;
      }
    }
    if (newest != null) {
      for (var i = 0; i < open.length; i++) {
        final item = open[i];
        if (item.entry.doNow.v && item.id != newest.id) {
          open[i] = item.asPicked();
        }
      }
    }
    return TaskBoard._(open, done, home);
  }

  /// [note]'s tasks, in [mine]'s order, as its document [doc] has them.
  static _NoteTasks? _readNote(
    Note note,
    List<TaskEntry> mine,
    NoteDoc? doc,
    Object? version,
  ) {
    if (doc == null) return null;
    final open = <TaskItem>[];
    final done = <TaskItem>[];
    final text = doc.text;
    final blocks = taskBlocks(text);
    final lines = [for (final block in blocks) block.task];
    final nested = {
      for (final block in blocks)
        for (final child in block.details?.children ?? const <TaskLine>[])
          child.start,
    };
    final taken = <int>{};
    for (final entry in mine) {
      final index = taskLineIndex(doc, lines, entry.anchor);
      if (index < 0 || !taken.add(index)) continue;
      final line = lines[index];
      if (nested.contains(line.start)) continue;
      final details = blocks[index].details;
      final children = details?.children ?? const <TaskLine>[];
      final item = TaskItem(
        entry: entry,
        note: note,
        words: text.substring(line.textStart, line.end).trim(),
        line: line,
        details: details,
        groupDone:
            (line.done ? 1 : 0) + children.where((child) => child.done).length,
        groupTotal: 1 + children.length,
      );
      if (!line.done) {
        open.add(item);
      } else if (entry.doneAt.v != null) {
        done.add(item);
      }
    }
    return _NoteTasks(note, version, List.of(mine), open, done);
  }

  static bool _sameEntries(List<TaskEntry> a, List<TaskEntry> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }

  /// Where [a] sits against [b] in [open]: by place, then by [tieOrder].
  static int listOrder(TaskItem a, TaskItem b) {
    final byPosition = a.entry.position.compareTo(b.entry.position);
    return byPosition != 0 ? byPosition : tieOrder(a, b);
  }

  /// Where [a] sits against [b] when they share a place: by their note,
  /// oldest first, then by line.
  static int tieOrder(TaskItem a, TaskItem b) {
    final byNote = a.note.createdAt.compareTo(b.note.createdAt);
    if (byNote != 0) return byNote;
    final byNoteId = a.note.id.compareTo(b.note.id);
    if (byNoteId != 0) return byNoteId;
    final byLine = a.line.start.compareTo(b.line.start);
    return byLine != 0 ? byLine : a.id.compareTo(b.id);
  }

  /// The one list, in the order tasks were added or went back in at the end.
  final List<TaskItem> open;

  /// Finished tasks, the most recently finished first.
  final List<TaskItem> done;
  final Note? home;

  /// Whether [item] lives in the note for tasks with no note.
  bool isHome(TaskItem item) => item.note.id == home?.id;

  static bool _mayBeHome(Note note) =>
      !note.isShared &&
      !note.isDrawing &&
      !note.isArchived &&
      !note.isHidden &&
      !note.isTrashed &&
      note.title == homeTitle;

  /// The note among [notes] that [home] is, by the same rule, worked out from
  /// titles alone so a list can ask without reading every note's tasks.
  static Note? homeIn(Iterable<Note> notes) {
    Note? home;
    for (final note in notes) {
      if (_mayBeHome(note) &&
          (home == null || note.createdAt.isBefore(home.createdAt))) {
        home = note;
      }
    }
    return home;
  }

  /// Whether a list, a count or a picker offers a note among [notes]: every
  /// one but [homeIn]'s, the note new tasks go into, while it holds nothing
  /// but tasks, which Tasks shows (KAP-562). Once the person writes anything
  /// else in it, it is their note and lists like any other.
  static bool Function(Note note) listsAsNote(Iterable<Note> notes) {
    final home = homeIn(notes);
    if (home == null || !holdsOnlyTasks(home)) return (_) => true;
    return (note) => note.id != home.id;
  }

  /// Whether [note] holds only its title line, tasks with the lines indented
  /// under them, and blank lines, so the person has written nothing there
  /// that they would look for as a note.
  static bool holdsOnlyTasks(Note note) {
    final text = note.body;
    final blocks = taskBlocks(text);
    var titled = false;
    var next = 0;
    var detailsEnd = -1;
    var start = 0;
    for (final line in text.split('\n')) {
      final isBlank = line.trim().isEmpty;
      var isTask = false;
      if (next < blocks.length && blocks[next].task.start == start) {
        isTask = true;
        detailsEnd = math.max(detailsEnd, blocks[next].details?.end ?? -1);
        next++;
      }
      start += line.length + 1;
      if (isBlank) continue;
      if (!titled) {
        titled = true;
        continue;
      }
      if (!isTask && start - 1 > detailsEnd) return false;
    }
    return true;
  }

  /// The open tasks under a filter: every one, or one note's.
  List<TaskItem> openIn(String? noteId) => noteId == null
      ? open
      : [
          for (final item in open)
            if (item.note.id == noteId) item,
        ];

  /// Whether [terms], as [noteSearchTerms] reads what was typed, are all in
  /// [item]'s words, its description or its note's name: how Find a task
  /// and Search find a task. Nothing typed finds nothing.
  bool finds(TaskItem item, List<String> terms) {
    if (terms.isEmpty) return false;
    final body = item.note.body;
    final details = item.details;
    final text = [
      item.words,
      if (details != null &&
          details.start <= details.end &&
          details.end <= body.length)
        body.substring(details.start, details.end),
      if (item.note.id != home?.id) item.note.name,
    ].join('\n').toLowerCase();
    return terms.every(text.contains);
  }

  /// How many tasks under [noteId] were finished since [since].
  int doneSince(DateTime since, {String? noteId}) => done
      .where(
        (item) =>
            (noteId == null || item.note.id == noteId) &&
            !item.doneAt!.isBefore(since),
      )
      .length;

  TaskItem? byId(String id) {
    for (final item in open) {
      if (item.id == id) return item;
    }
    for (final item in done) {
      if (item.id == id) return item;
    }
    return null;
  }
}

/// What [TaskBoard.read] found in each note, kept from one read to the next
/// so that a read after one note changed reads that note alone (KAP-518).
///
/// Reading a note's tasks needs its document, and only the few most recent
/// documents stay unpacked. Reading every note's tasks again on each
/// keystroke unpacked and packed nearly all of them every time.
class TaskBoardMemo {
  TaskBoardMemo(this.docVersion);

  /// Changes whenever [noteId]'s document may have changed.
  final Object? Function(String noteId) docVersion;

  Map<String, _NoteTasks> _kept = const {};
}

/// One note's tasks as a read found them, with what they were read from.
class _NoteTasks {
  _NoteTasks(this.note, this.version, this.entries, this.open, this.done);

  final Note note;
  final Object? version;
  final List<TaskEntry> entries;
  final List<TaskItem> open;
  final List<TaskItem> done;
}
