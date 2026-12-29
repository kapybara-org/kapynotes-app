import 'dart:math';

import 'package:flutter/foundation.dart';

import '../calc/engine.dart';
import '../crdt/text_diff.dart';
import '../data/folders.dart';
import '../data/note.dart';
import '../data/note_days.dart';
import '../data/note_attachment.dart';
import '../data/note_drawing.dart';
import '../data/note_format.dart';
import '../data/notes_store.dart';
import '../data/shown_results.dart';
import '../data/task_index.dart';
import '../data/tags.dart';
import '../data/task_lines.dart';
import '../data/task_repeat.dart';
import 'mcp_drawing.dart';
import 'mcp_settings.dart';

/// Something an assistant asked for that it can't have, in one sentence it
/// can show the person.
class McpRefusal implements Exception {
  const McpRefusal(this.message);

  final String message;

  @override
  String toString() => message;
}

/// One checklist line, as an assistant sees it.
typedef McpTask = ({
  String id,
  Note note,
  String text,
  bool done,
  TaskLine line,
});

/// One change [McpLibrary.edit] makes.
sealed class McpEdit {
  const McpEdit();
}

/// Puts [replacement] in place of [find]: its only occurrence, the
/// [occurrence]th from 1, or every one when [occurrence] is 0. [formats]
/// are the bold, italic, heading and subtitle [replacement] carries, from
/// its own start.
class McpReplace extends McpEdit {
  const McpReplace({
    required this.find,
    required this.replacement,
    this.occurrence,
    this.formats = const [],
  });

  final String find;
  final String replacement;
  final int? occurrence;
  final List<NoteFormatRange> formats;
}

/// Puts [text] on lines of its own just after the line where [anchor]
/// ends, or just before the line where it starts when [before]. [anchor]
/// is in the note exactly once; without one, [text] goes at the end.
/// [formats] are the styles [text] carries, from its own start.
class McpInsert extends McpEdit {
  const McpInsert({
    this.anchor,
    this.before = false,
    required this.text,
    this.formats = const [],
  });

  final String? anchor;
  final bool before;
  final String text;
  final List<NoteFormatRange> formats;
}

/// Puts [text] between [start] and [end], offsets in the text read_note
/// gives, or at [start] when [end] is null. [expected], when given, must be
/// what is there now.
class McpSplice extends McpEdit {
  const McpSplice({
    required this.start,
    this.end,
    required this.text,
    this.expected,
  });

  final int start;
  final int? end;
  final String text;
  final String? expected;
}

/// Text that goes between [start] and [end] of a note's own text, with the
/// styles it carries from its own start.
typedef McpRegion = ({
  int start,
  int end,
  String text,
  List<NoteFormatRange> formats,
});

/// A change the person can take back while [possible] says nothing has
/// changed it since.
typedef McpUndo = ({bool Function() possible, void Function() run});

/// A change to a note's text: the note after it, the stretches of its text
/// that are new, and how to take it back. [undo] is null when nothing
/// changed.
typedef McpWritten = ({
  Note note,
  List<({int start, int end})> changed,
  McpUndo? undo,
});

/// The pictures and words of what a note holds, which take reading from
/// disk: a file's text, a picture made small enough to send, and a drawing
/// as a picture. Each is null when there's nothing this device can read.
abstract interface class McpMedia {
  Future<String?> fileText(NoteFileRef file);
  Future<Uint8List?> picture(NoteImageRef image);
  Future<Uint8List?> drawing(Note note);
}

/// Where [McpLibrary.list] looks.
enum McpPlace { notes, archive, notesAndArchive, recentlyDeleted }

/// Notes by their tasks: some open, every one done, any at all, or none.
enum McpTaskFilter { open, allDone, any, none }

/// Everything an assistant can reach, and the only way it reaches anything:
/// assistants on this computer, assistants on the web through it, and Kapy
/// AI.
///
/// The rules live here rather than in the tools so no tool can step around
/// them: Hidden notes do not exist, archived notes are read-only and listed
/// only on request, notes shared to view only stay so, notes Free holds
/// read-only past its limit stay so, and nothing is ever deleted for good:
/// deleting moves a note to Recently deleted. A Hidden note's id is refused
/// with exactly the words an unknown id gets, so an assistant can't tell one
/// is there.
class McpLibrary {
  McpLibrary({
    required this.notes,
    required CalcEngine Function() engine,
    this.tags,
    this.folders,
    this.days,
    this.media,
    this.settings,
    bool Function()? canCreate,
    bool Function(Note note)? isLocked,
    bool Function(Note note)? sharedWithMe,
    bool Function(Note note)? canEditShared,
    String? Function(Note note)? sharedBy,
    Future<bool> Function()? hiddenReady,
    DateTime Function(DateTime instant)? displayTime,
    bool Function()? markdown,
    TaskEntry? Function(Note note, TaskLine line)? taskEntry,
    void Function(TaskEntry entry)? saveTaskEntry,
    Future<void> Function()? catchUpTasks,
    String? Function(Note note)? pageOffLine,
    void Function(Note note)? pageOffUnsaid,
  }) : _engine = engine,
       _pageOffLine = pageOffLine ?? ((_) => null),
       _pageOffUnsaid = pageOffUnsaid ?? ((_) {}),
       _taskEntry = taskEntry,
       _saveTaskEntry = saveTaskEntry,
       _catchUpTasks = catchUpTasks,
       _markdown = markdown ?? (() => true),
       _canCreate = canCreate ?? (() => true),
       _isLocked = isLocked ?? ((_) => false),
       _sharedWithMe = sharedWithMe ?? ((note) => note.isShared),
       _canEditShared = canEditShared,
       _sharedBy = sharedBy ?? ((_) => null),
       _hiddenReady = hiddenReady ?? (() async => false),
       _displayTime = displayTime ?? ((instant) => instant.toLocal());

  final NotesStore notes;

  /// The days notes were given, or null in a build without them.
  final NoteDayStore? days;

  /// Files, pictures and drawings, or null where they can't be read.
  final McpMedia? media;

  /// The person's settings, or null in a build that offers none.
  final McpSettings? settings;

  /// The person's tags, or null in a build without them.
  final TagStore? tags;

  /// The person's folders, or null in a build without them. They stay on the
  /// account and never enter a shared space.
  final FolderStore? folders;
  final CalcEngine Function() _engine;

  /// Whether notes read as markdown, which decides the lines that show a
  /// result.
  final bool Function() _markdown;
  final bool Function() _canCreate;
  final bool Function(Note note) _isLocked;
  final bool Function(Note note) _sharedWithMe;

  /// Whether the person may change a shared note, or null when every shared
  /// note is read-only here, as it is for Kapy AI.
  final bool Function(Note note)? _canEditShared;
  final String? Function(Note note) _sharedBy;
  final Future<bool> Function() _hiddenReady;
  final String? Function(Note note) _pageOffLine;
  final void Function(Note note) _pageOffUnsaid;

  /// What hiding or deleting [note] adds when its page goes off with it,
  /// or null when it has none. Asked just before, so the page going off is
  /// said here and not again.
  String? pageOffLine(Note note) => _pageOffLine(note);

  /// [note] didn't leave after all: its page going off is not said here.
  void pageOffUnsaid(Note note) => _pageOffUnsaid(note);
  final DateTime Function(DateTime instant) _displayTime;

  /// A task line's record, or null in a build that keeps none.
  final TaskEntry? Function(Note note, TaskLine line)? _taskEntry;

  /// Writes a task line's record, or null where records can't be changed.
  final void Function(TaskEntry entry)? _saveTaskEntry;

  /// Brings the records up to the notes' latest lines, so a task just
  /// written has one.
  final Future<void> Function()? _catchUpTasks;

  /// How [task] repeats and the day it's next due, or null when it doesn't.
  ({TaskRepeat rule, DateTime next})? repeatOf(McpTask task) {
    final entry = _taskEntry?.call(task.note, task.line);
    final rule = entry?.repeating;
    final day = entry?.placedDay;
    if (rule == null || day == null) return null;
    return (rule: rule, next: day);
  }

  /// The day [task] is due, with its time when it has an hour, or null
  /// when it has no date of its own.
  TaskDue? dueOf(McpTask task) => _taskEntry?.call(task.note, task.line)?.due;

  static const String notFound = 'No note with that id.';
  static final RegExp _glyphBox = RegExp(r'^[ \t]*[☐☑]');
  static const int maxTitle = 200;
  static const int maxNoteText = 100000;
  static const int maxAppend = 20000;
  static const int maxTaskText = 500;
  static const int maxNoteLength = 1000000;
  static const int maxEdits = 50;

  /// The most of a note one read returns; the rest follows from its offset.
  static const int pageSize = 50000;

  /// Notes in the order the app lists them: pinned first, then the most
  /// recently changed, from [place]. Each filter given narrows it: every
  /// one of [tagNames], in [folderId] or a folder inside it, on a day from
  /// [from] to [to], by [tasks], pinned or not, shared or not, and [kind].
  List<Note> list({
    String query = '',
    McpPlace place = McpPlace.notes,
    List<String> tagNames = const [],
    String? folderId,
    DateTime? from,
    DateTime? to,
    McpTaskFilter? tasks,
    bool? pinned,
    bool? shared,
    bool? drawing,
  }) {
    final trimmed = query.trim();
    final tagged = {for (final name in tagNames) _tag(name).id};
    final inFolder = folderId == null ? null : _folderStore().tree;
    if (inFolder != null && inFolder.byId(folderId!) == null) {
      throw const McpRefusal('No notebook with that id.');
    }
    final pool =
        switch (place) {
          McpPlace.notes => notes.notes,
          McpPlace.archive => notes.archivedNotes,
          McpPlace.notesAndArchive => [...notes.notes, ...notes.archivedNotes],
          McpPlace.recentlyDeleted => notes.trashedNotes,
        }.where((note) {
          if (note.isHidden ||
              note.isTrashed != (place == McpPlace.recentlyDeleted)) {
            return false;
          }
          if (pinned != null && notes.isPinned(note.id) != pinned) {
            return false;
          }
          if (shared != null && note.isShared != shared) return false;
          if (drawing != null && note.isDrawing != drawing) return false;
          if (tagged.isNotEmpty) {
            final on = {for (final tag in tagsOf(note)) tag.id};
            if (!tagged.every(on.contains)) return false;
          }
          if (inFolder != null) {
            final at = inFolder.folderOf(note.id);
            if (at == null || !inFolder.isWithin(at, folderId!)) return false;
          }
          if (from != null || to != null) {
            final day = dayOf(note);
            if (from != null && day.isBefore(from)) return false;
            if (to != null && day.isAfter(to)) return false;
          }
          if (tasks != null) {
            final done = [for (final task in tasksIn(note)) task.done];
            final keep = switch (tasks) {
              McpTaskFilter.open => done.contains(false),
              McpTaskFilter.allDone => done.isNotEmpty && !done.contains(false),
              McpTaskFilter.any => done.isNotEmpty,
              McpTaskFilter.none => done.isEmpty,
            };
            if (!keep) return false;
          }
          return true;
        });
    final matches = trimmed.isEmpty
        ? pool.toList()
        : pool.where((note) => note.matches(trimmed)).toList();
    matches.sort((a, b) {
      final pinned =
          (notes.isPinned(b.id) ? 1 : 0) - (notes.isPinned(a.id) ? 1 : 0);
      return pinned != 0 ? pinned : b.updatedAt.compareTo(a.updatedAt);
    });
    return matches;
  }

  /// The note with [id], unless it is Hidden, in Recently deleted or gone.
  Note read(String id) {
    final note = notes.byId(id);
    if (note == null || note.isHidden || note.isTrashed) {
      throw const McpRefusal(notFound);
    }
    return note;
  }

  /// What a note says, with each attachment as a word in brackets in place
  /// of the character that anchors it. A drawing says only its title.
  String bodyOf(Note note) {
    if (note.isDrawing) return '';
    final body = note.body;
    if (note.attachments.isEmpty) return body;
    final out = StringBuffer();
    var from = 0;
    for (final attachment in note.attachments) {
      final at = attachment.offset;
      if (at < from || at >= body.length) continue;
      out
        ..write(body.substring(from, at))
        ..write(_placeholder(attachment.mime));
      from = at + 1;
    }
    out.write(body.substring(from));
    return out.toString();
  }

  static String _placeholder(String mime) => switch (mime.split('/').first) {
    'image' => '[image]',
    'audio' => '[voice note]',
    'video' => '[video]',
    _ => '[file]',
  };

  /// What the note shows beside each line, keyed by line number from 1:
  /// the results the person sees, as Print and Kapy AI read them.
  Map<int, String> resultsOf(Note note) => {
    for (final MapEntry(key: line, value: result) in shownResults(
      note,
      noteAnalysis(note, markdown: _markdown()),
      engine: _engine(),
      calculationsHidden: notes.calculationsHidden(note.id),
    ).entries)
      line + 1: result.text,
  };

  /// Checklist lines in every note an assistant can see, archived ones aside.
  List<McpTask> tasks({String? noteId}) {
    final pool = noteId == null
        ? list()
        : [read(noteId)].where((note) => !note.isArchived);
    return [for (final note in pool) ...tasksIn(note)];
  }

  /// The checklist lines in [note], which the caller has already read.
  List<McpTask> tasksIn(Note note) {
    if (note.isDrawing) return const [];
    final seen = <String, int>{};
    return [for (final line in taskLines(note.body)) _task(note, line, seen)];
  }

  McpTask _task(Note note, TaskLine line, Map<String, int> seen) {
    final text = note.body.substring(line.textStart, line.end).trim();
    final digest = wordsDigest(text);
    final n = seen[digest] = (seen[digest] ?? -1) + 1;
    return (
      id: '${note.id}~$digest~$n',
      note: note,
      text: text,
      done: line.done,
      line: line,
    );
  }

  /// A new note called [title] that says [body] below it, with [formats]
  /// over [body] from its start, under [id] when one was promised for it.
  Note create({
    required String title,
    String body = '',
    List<NoteFormatRange> formats = const [],
    String? id,
  }) {
    final heading = _clean(title, maxTitle, 'title').trim();
    if (heading.isEmpty) throw const McpRefusal('A note needs a title.');
    final rest = _clean(body, maxNoteText, 'body');
    _checkCreate();
    final text = rest.isEmpty ? heading : '$heading\n$rest';
    final note = notes.create(body: text, id: id, authored: false);
    if (formats.isEmpty || rest.isEmpty) return note;
    notes.updateForAssistant(
      note.id,
      text,
      diffTexts(text, text),
      formats: _shift(formats, heading.length + 1),
    );
    return notes.byId(note.id)!;
  }

  /// A new note called [title] with [media] below it, each file on a line
  /// of its own in the order given, then [body] with [formats] over it from
  /// its start. Every file must be on this device already.
  Future<Note> createWithMedia({
    required String title,
    required List<NoteAttachmentRef> media,
    String body = '',
    List<NoteFormatRange> formats = const [],
  }) async {
    if (media.isEmpty) {
      return create(title: title, body: body, formats: formats);
    }
    final heading = _clean(title, maxTitle, 'title').trim();
    if (heading.isEmpty) throw const McpRefusal('A note needs a title.');
    if (heading.contains('\n')) {
      throw const McpRefusal('A title is one line of text.');
    }
    final rest = _clean(body, maxNoteText, 'body');
    _checkCreate();
    for (final ref in media) {
      if (!await notes.blobs.has(ref.hash)) {
        throw const McpRefusal(
          'Something you attached isn’t on this device any more. Attach it '
          'again.',
        );
      }
    }
    final placed = <NoteAttachmentRef>[];
    final text = StringBuffer(heading);
    for (final ref in media) {
      text.write('\n');
      placed.add(ref.copyWith(offset: text.length));
      text.write(NoteAttachmentRef.placeholder);
    }
    final start = text.length + 1;
    if (rest.isNotEmpty) text.write('\n$rest');
    final written = text.toString();
    final note = notes.create(body: heading, authored: false);
    notes.updateForAssistant(
      note.id,
      written,
      diffTexts(heading, written),
      formats: _shift(formats, start),
      attachments: placed,
    );
    return notes.byId(note.id)!;
  }

  void _checkCreate() {
    if (!_canCreate()) {
      throw const McpRefusal(
        'This account is at its note limit, so Kapy Notes can’t add another.',
      );
    }
  }

  McpWritten append(String id, String text) {
    final addition = _clean(text, maxAppend, 'text');
    if (addition.trim().isEmpty) {
      throw const McpRefusal('There’s no text to add.');
    }
    final note = _writable(id);
    return _splice(note, [_atEnd(note.body, addition)]);
  }

  ({McpTask task, McpUndo? undo}) addTask(String noteId, String text) {
    final words = _taskWords(text);
    final note = _writable(noteId);
    final written = _splice(note, [
      _atEnd(note.body, '${taskBoxOf(note)}$words'),
    ]);
    return (
      task: tasksIn(written.note).lastWhere((task) => task.text == words),
      undo: written.undo,
    );
  }

  /// [text] at the end of [body], on a line of its own.
  static McpRegion _atEnd(
    String body,
    String text, [
    List<NoteFormatRange> formats = const [],
  ]) {
    final lead = body.isEmpty || body.endsWith('\n') ? '' : '\n';
    return (
      start: body.length,
      end: body.length,
      text: '$lead$text',
      formats: _shift(formats, lead.length),
    );
  }

  static List<NoteFormatRange> _shift(List<NoteFormatRange> formats, int by) =>
      [
        for (final range in formats)
          NoteFormatRange(
            start: range.start + by,
            end: range.end + by,
            format: range.format,
          ),
      ];

  /// [next] is where a repeating task ticked off moves on to, null on its
  /// last date; [repeats] is false for every other change.
  ({McpTask task, McpUndo? undo, bool repeats, DateTime? next}) setTaskDone(
    String taskId, {
    required bool done,
  }) {
    final task = _taskAt(taskId);
    if (task.done == done) {
      return (task: task, undo: null, repeats: false, next: null);
    }
    final repeat = done ? repeatOf(task) : null;
    final today = dateOnlyOf(notes.now());
    final next = repeat?.rule.nextAfter(
      repeat.next.isAfter(today) ? repeat.next : today,
    );
    final note = task.note;
    final body = note.body;
    final boxed = body.substring(task.line.start, task.line.textStart);
    final box = _glyphBox.hasMatch(boxed)
        ? boxed.replaceFirst(done ? '☐' : '☑', done ? '☑' : '☐')
        : boxed.replaceFirst(
            RegExp(done ? r'\[ \]' : r'\[[xX]\]'),
            done ? '[x]' : '[ ]',
          );
    final written = _write(
      note,
      body.replaceRange(task.line.start, task.line.textStart, box),
    );
    final ticked = tasksIn(written).firstWhere((each) => each.id == taskId);
    return (
      task: ticked,
      repeats: repeat != null,
      next: next,
      undo: (
        possible: () {
          final note = notes.byId(written.id);
          if (note == null || !_live(note.id) || readOnlyReason(note) != null) {
            return false;
          }
          return tasksIn(
            note,
          ).any((each) => each.id == taskId && each.done == done);
        },
        run: () => setTaskDone(taskId, done: !done),
      ),
    );
  }

  /// Puts [taskId]'s task on [day] at [minute], with a reminder when
  /// [alert]; on [day] with no hour when [minute] is null; or, with a null
  /// [day], off the calendar, its repeat with it. A repeat stays with a
  /// day. Undo puts it back where it was.
  Future<({McpTask task, McpUndo? undo})> setTaskWhen(
    String taskId, {
    required DateTime? day,
    int? minute,
    bool alert = false,
  }) async {
    _taskAt(taskId);
    final save = _saveTaskEntry;
    if (_taskEntry == null || save == null) {
      throw const McpRefusal('Tasks can’t be given a day here.');
    }
    if (minute != null && (minute < 0 || minute >= 24 * 60)) {
      throw const McpRefusal('time is HH:MM, from 00:00 to 23:59.');
    }
    await _catchUpTasks?.call();
    final task = _taskAt(taskId);
    final entry = _taskEntry(task.note, task.line);
    if (entry == null) {
      throw const McpRefusal('That task changed; list the tasks again.');
    }
    final before = TaskPlace.of(entry);
    final at = max(notes.now().millisecondsSinceEpoch, entry.touchedAt + 1);
    final after = switch ((day, minute)) {
      (null, _) => entry.timedAt(null, repeat: null, at: at),
      (final day?, null) => entry.onDayAt(day, repeat: entry.repeat.v, at: at),
      (final day?, final minute?) => entry.timedAt(
        TaskTime(dateOnlyOf(day), minute, alert: alert),
        repeat: entry.repeat.v,
        at: at,
      ),
    };
    final placed = TaskPlace.of(after);
    if (placed == before) return (task: task, undo: null);
    save(after);
    TaskEntry? now() {
      final note = notes.byId(task.note.id);
      if (note == null || !_live(note.id) || readOnlyReason(note) != null) {
        return null;
      }
      final line = tasksIn(
        note,
      ).where((each) => each.id == taskId).firstOrNull?.line;
      return line == null ? null : _taskEntry(note, line);
    }

    return (
      task: task,
      undo: (
        possible: () => switch (now()) {
          final current? => TaskPlace.of(current) == placed,
          null => false,
        },
        run: () {
          final current = now();
          if (current == null) return;
          save(
            current.placedBackAt(
              before,
              max(notes.now().millisecondsSinceEpoch, current.touchedAt + 1),
            ),
          );
        },
      ),
    );
  }

  /// Why an assistant may not change what [note] says, its title or its
  /// drawing, or null when it may.
  String? readOnlyReason(Note note) {
    if (note.isArchived) return 'Archived notes are read-only.';
    if (note.isShared) {
      final canEdit = _canEditShared;
      if (canEdit == null) return 'Notes in shared spaces are read-only here.';
      if (!canEdit(note)) {
        return 'This note is shared with the person to view only.';
      }
    }
    if (_isLocked(note)) return 'Read-only on Free.';
    return null;
  }

  /// Who shared [note] with the person, or null for their own.
  String? sharedByOf(Note note) => _sharedWithMe(note) ? _sharedBy(note) : null;

  /// The day [note] sits under in the list: the day it was given, or the day
  /// it was last changed.
  DateTime dayOf(Note note) {
    if (days?.dayOf(note.id) case final day?) {
      return DateTime(day.year, day.month, day.day);
    }
    final shown = _displayTime(note.updatedAt);
    return DateTime(shown.year, shown.month, shown.day);
  }

  /// The folder [note] is filed in, if any.
  String? folderIdOf(Note note) => folders?.tree.folderOf(note.id);

  /// The note with [id] if an assistant may change its content. Read again
  /// at the moment of writing, so a note hidden since it was listed is
  /// refused.
  Note _changeable(String id) {
    final note = read(id);
    final reason = readOnlyReason(note);
    if (reason != null) throw McpRefusal(reason);
    return note;
  }

  /// [_changeable], and a note with text rather than a drawing.
  Note _writable(String id) {
    final note = _changeable(id);
    if (note.isDrawing) {
      throw const McpRefusal('A drawing has no text. Use draw to change it.');
    }
    return note;
  }

  // ---------------------------------------------------------------------------
  // Titles, pins and the archive

  /// Puts [title] in place of the note's first line, or a drawing's title.
  Note rename(String id, String title) {
    final heading = _clean(title, maxTitle, 'title').trim();
    if (heading.isEmpty || heading.contains('\n')) {
      throw const McpRefusal('A title is one line of text.');
    }
    final note = _changeable(id);
    if (note.isDrawing) {
      notes.updateDrawing(id, note.drawing!, title: heading, authored: false);
    } else {
      if (note.firstLine.contains(_anchor)) {
        throw const McpRefusal(
          'This note’s first line holds an attachment, so it can’t be renamed '
          'from here.',
        );
      }
      notes.retitle(id, heading);
    }
    return notes.byId(id)!;
  }

  /// Pins or unpins a note; false when it already was. Pins are the
  /// person's own and reach nobody else, so a shared note can be pinned.
  bool setPinned(String id, {required bool pinned}) {
    final note = read(id);
    if (note.isArchived) {
      throw const McpRefusal('Archived notes can’t be pinned.');
    }
    if (notes.isPinned(id) == pinned) return false;
    notes.togglePinned(id);
    return true;
  }

  /// Archives a note or brings it back; false when it already was. Never on
  /// a shared note, which would leave everyone's list.
  bool setArchived(String id, {required bool archived}) {
    final note = read(id);
    if (note.isShared) {
      throw const McpRefusal(
        'Notes in shared spaces can’t be archived from here.',
      );
    }
    if (note.isArchived == archived) return false;
    archived ? notes.archive(id) : notes.restore(id);
    return true;
  }

  /// Shows or hides the calculator's answers in a note; false when they
  /// already were. It's how the person sees the note, so any note they can
  /// read.
  bool showAnswers(String id, {required bool shown}) {
    final note = read(id);
    if (note.isDrawing) {
      throw const McpRefusal('A drawing has no answers to show.');
    }
    if (notes.calculationsHidden(id) == !shown) return false;
    notes.setCalculationsHidden(id, hidden: !shown);
    return true;
  }

  // ---------------------------------------------------------------------------
  // Recently deleted, Hidden Notes, days and copies

  /// Moves a note to Recently deleted, where it waits before it goes for
  /// good, and gives the way to put it back. Never a shared note, which
  /// would leave everyone's list.
  McpUndo trash(String id) {
    final note = read(id);
    if (note.isShared) {
      throw const McpRefusal(
        'Notes in shared spaces can’t be deleted from here.',
      );
    }
    final before = notes.trashAll([id]);
    return (
      possible: () => notes.byId(id)?.isTrashed ?? false,
      run: () => notes.undoTrash(before),
    );
  }

  /// Puts a note in Recently deleted back where it was.
  McpUndo putBack(String id) {
    final note = notes.byId(id);
    if (note == null || note.isHidden || !note.isTrashed) {
      throw const McpRefusal('No note with that id in Recently deleted.');
    }
    notes.putBackAll([id]);
    return (possible: () => _live(id), run: () => notes.trashAll([id]));
  }

  /// Moves a note behind Hidden Notes. Only the person brings it back, in
  /// the app, so there's nothing to undo here.
  Future<void> hide(String id) async {
    final ready = await _hiddenReady();
    final note = read(id);
    if (note.isShared) {
      throw const McpRefusal('Notes in shared spaces can’t be hidden.');
    }
    if (note.isArchived) {
      throw const McpRefusal('Archived notes can’t be hidden.');
    }
    if (!ready) {
      throw const McpRefusal(
        'Hidden Notes isn’t set up on this computer yet. The person sets it '
        'up in Kapy Notes first.',
      );
    }
    notes.hide(id);
  }

  /// Gives a note [day], or takes its own day away when null so it sits on
  /// the day it was last changed. Null when nothing changed.
  McpUndo? setDay(String id, DateTime? day) {
    final store = days;
    if (store == null) throw const McpRefusal('Days aren’t available here.');
    final note = read(id);
    if (note.isArchived) {
      throw const McpRefusal('Archived notes can’t be moved to another day.');
    }
    final old = store.dayOf(id);
    final DateTime? wanted = day == null
        ? null
        : DateTime(day.year, day.month, day.day);
    if (wanted == null) {
      if (!store.clearDay(id)) return null;
    } else {
      if (old != null && _sameDay(old, wanted)) return null;
      if (!store.setDay(id, wanted)) {
        throw const McpRefusal(
          'This account has given as many notes a day as it can.',
        );
      }
    }
    return (
      possible: () {
        final now = store.dayOf(id);
        return _live(id) &&
            (wanted == null
                ? now == null
                : now != null && _sameDay(now, wanted));
      },
      run: () => old == null ? store.clearDay(id) : store.setDay(id, old),
    );
  }

  static bool _sameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  /// A new note of the person's own with [id]'s words, styles, attachments
  /// or drawing, its tags and its folder, called [title] when given.
  Future<({Note note, McpUndo undo})> duplicate(
    String id, {
    String? title,
  }) async {
    final source = read(id);
    _checkCreate();
    for (final ref in source.attachments) {
      // A meeting has no file of its own: its words ride in the note.
      if (ref is NoteMeetingRef) continue;
      for (final hash in [
        ref.hash,
        if (ref case NoteImageRef(:final thumbHash?)) thumbHash,
      ]) {
        if (!await notes.blobs.has(hash)) {
          throw const McpRefusal(
            'That note’s files aren’t all on this computer yet. The person '
            'opens it in Kapy Notes first.',
          );
        }
      }
    }
    final heading = title == null
        ? null
        : _clean(title, maxTitle, 'title').trim();
    if (heading != null && (heading.isEmpty || heading.contains('\n'))) {
      throw const McpRefusal('A title is one line of text.');
    }
    final copy = notes.copyOf(source);
    if (heading != null) rename(copy.id, heading);
    final tagStore = tags;
    if (tagStore != null && !_sharedWithMe(source)) {
      tagStore.setTags(copy.id, [
        for (final tag in tagsOf(source))
          if (_visible(tag)) tag.id,
      ]);
    }
    final folder = showsInFolder(source) ? folderIdOf(source) : null;
    if (folder != null) folders!.file([copy.id], folder);
    final made = notes.byId(copy.id)!;
    return (note: made, undo: createdUndo(made));
  }

  /// Puts a note an assistant made in Recently deleted, while it is still as
  /// it was made.
  McpUndo createdUndo(Note created) => (
    possible: () {
      final now = notes.byId(created.id);
      return now != null &&
          !now.isTrashed &&
          !now.isHidden &&
          now.body == created.body &&
          readOnlyReason(now) == null;
    },
    run: () => notes.trashAll([created.id]),
  );

  bool _live(String id) {
    final note = notes.byId(id);
    return note != null && !note.isHidden && !note.isTrashed;
  }

  // ---------------------------------------------------------------------------
  // Editing text

  /// Makes every edit in [edits] to the note as it stands now: offsets and
  /// matches all refer to that one text, and no two may overlap. An edit
  /// can't cut an attachment out. Styles and attachments move with the text
  /// around them. At most [limit] edits, each adding at most [maxText]
  /// characters.
  McpWritten edit(
    String id,
    List<McpEdit> edits, {
    int limit = maxEdits,
    int maxText = maxAppend,
  }) {
    final planned = plan(id, edits, limit: limit, maxText: maxText);
    return _splice(planned.note, planned.regions);
  }

  /// Where each of [edits] would land in the note with [id], checked as
  /// [edit] checks them, without writing anything: the note as read, and
  /// the regions in its own text, sorted and apart. Text inserted where
  /// another edit starts goes before it, in the order the edits came.
  ({Note note, List<McpRegion> regions}) plan(
    String id,
    List<McpEdit> edits, {
    int limit = maxEdits,
    int maxText = maxAppend,
  }) {
    if (edits.isEmpty) throw const McpRefusal('There are no edits.');
    if (edits.length > limit) {
      throw McpRefusal('That’s more than $limit edits at once.');
    }
    final note = _writable(id);
    final body = note.body;
    final regions = <McpRegion>[];
    for (final edit in edits) {
      switch (edit) {
        case McpReplace(
          :final find,
          :final replacement,
          :final occurrence,
          :final formats,
        ):
          final needle = _clean(find, maxText, 'find');
          final text = _clean(replacement, maxText, 'replacement');
          if (needle.isEmpty) throw const McpRefusal('find can’t be empty.');
          final found = _occurrences(body, needle);
          final quoted = '“${_clipped(needle)}”';
          final List<int> chosen;
          if (occurrence == null) {
            chosen = [_only(found, quoted)];
          } else if (occurrence == 0) {
            if (found.isEmpty) throw McpRefusal('$quoted isn’t in the note.');
            chosen = found;
          } else if (occurrence > found.length) {
            throw McpRefusal(
              found.isEmpty
                  ? '$quoted isn’t in the note.'
                  : '$quoted is in the note only ${found.length} times.',
            );
          } else {
            chosen = [found[occurrence - 1]];
          }
          for (final at in chosen) {
            regions.add((
              start: at,
              end: at + needle.length,
              text: text,
              formats: formats,
            ));
          }
        case McpInsert(
          :final anchor,
          :final before,
          :final text,
          :final formats,
        ):
          final lines = _clean(
            text,
            maxText,
            'text',
          ).replaceFirst(RegExp(r'\n+$'), '');
          if (lines.trim().isEmpty) {
            throw const McpRefusal('There’s no text to add.');
          }
          if (anchor == null) {
            regions.add(_atEnd(body, lines, formats));
            break;
          }
          final needle = _clean(
            anchor,
            maxText,
            'anchor',
          ).replaceAll(RegExp(r'^\n+|\n+$'), '');
          if (needle.isEmpty) throw const McpRefusal('anchor can’t be empty.');
          final at = _only(_occurrences(body, needle), '“${_clipped(needle)}”');
          if (before) {
            final start = at == 0 ? 0 : body.lastIndexOf('\n', at - 1) + 1;
            regions.add((
              start: start,
              end: start,
              text: '$lines\n',
              formats: formats,
            ));
          } else {
            final lineEnd = body.indexOf('\n', at + needle.length);
            final end = lineEnd < 0 ? body.length : lineEnd;
            regions.add((
              start: end,
              end: end,
              text: '\n$lines',
              formats: _shift(formats, 1),
            ));
          }
        case McpSplice(:final start, :final end, :final text, :final expected):
          final from = _realOffset(note, start);
          final to = _realOffset(note, end ?? start);
          if (to < from) {
            throw const McpRefusal('end comes before start.');
          }
          final there = body.substring(from, to);
          if (expected != null && there != expected) {
            throw const McpRefusal('That note changed; read it again.');
          }
          if (there.contains(_anchor)) {
            throw const McpRefusal(
              'That would remove an attachment, and assistants can’t.',
            );
          }
          regions.add((
            start: from,
            end: to,
            text: _clean(text, maxText, 'text'),
            formats: const [],
          ));
      }
    }
    final sorted = [for (var i = 0; i < regions.length; i++) (i, regions[i])]
      ..sort(
        (a, b) => a.$2.start != b.$2.start
            ? a.$2.start.compareTo(b.$2.start)
            : a.$2.end != b.$2.end
            ? a.$2.end.compareTo(b.$2.end)
            : a.$1.compareTo(b.$1),
      );
    final apart = <McpRegion>[];
    for (final (_, region) in sorted) {
      final last = apart.isEmpty ? null : apart.last;
      if (last != null &&
          last.start == last.end &&
          last.start == region.start) {
        apart.last = (
          start: last.start,
          end: region.end,
          text: last.text + region.text,
          formats: [
            ...last.formats,
            ..._shift(region.formats, last.text.length),
          ],
        );
      } else if (last != null && region.start < last.end) {
        throw const McpRefusal('Two of those edits overlap.');
      } else {
        apart.add(region);
      }
    }
    return (note: note, regions: apart);
  }

  static List<int> _occurrences(String body, String needle) => [
    for (
      var at = body.indexOf(needle);
      at >= 0;
      at = body.indexOf(needle, at + needle.length)
    )
      at,
  ];

  /// The one place [found] holds, or a refusal that names [quoted].
  static int _only(List<int> found, String quoted) {
    if (found.isEmpty) throw McpRefusal('$quoted isn’t in the note.');
    if (found.length > 1) {
      throw McpRefusal(
        '$quoted is in the note ${found.length} times. Say which '
        'occurrence, or all.',
      );
    }
    return found.single;
  }

  /// Writes [regions], sorted and apart, into [note], moving styles and
  /// attachments along and giving each region its own styles. None of them
  /// holds an attachment's anchor.
  McpWritten _splice(Note note, List<McpRegion> regions) {
    var text = note.body;
    var formats = note.formats;
    var attachments = note.attachments;
    for (final region in regions.reversed) {
      final newEnd = region.start + region.text.length;
      final delta = newEnd - region.end;
      int moved(int at) => at <= region.start
          ? at
          : at >= region.end
          ? at + delta
          : newEnd;
      text = text.replaceRange(region.start, region.end, region.text);
      formats = [
        for (final range in formats)
          NoteFormatRange(
            start: moved(range.start),
            end: moved(range.end),
            format: range.format,
          ),
        for (final range in region.formats)
          if (range.start < range.end && range.end <= region.text.length)
            NoteFormatRange(
              start: region.start + range.start,
              end: region.start + range.end,
              format: range.format,
            ),
      ];
      attachments = [
        for (final ref in attachments)
          ref.offset >= region.end
              ? ref.copyWith(offset: ref.offset + delta)
              : ref,
      ];
    }
    final written = _write(
      note,
      text,
      formats: normalizeNoteFormats(formats, text.length),
      attachments: attachments,
    );
    final changed = <({int start, int end})>[];
    final back = <McpRegion>[];
    var shift = 0;
    for (final region in regions) {
      final start = region.start + shift;
      final end = start + region.text.length;
      changed.add((start: start, end: end));
      back.add((
        start: start,
        end: end,
        text: note.body.substring(region.start, region.end),
        formats: _within(note.formats, region.start, region.end),
      ));
      shift += region.text.length - (region.end - region.start);
    }
    final same =
        written.body == note.body &&
        listEquals(written.formats, note.formats) &&
        listEquals(written.attachments, note.attachments);
    return (
      note: written,
      changed: changed,
      undo: same ? null : _undo(note, written, back),
    );
  }

  /// The parts of [formats] between [start] and [end], from [start].
  static List<NoteFormatRange> _within(
    List<NoteFormatRange> formats,
    int start,
    int end,
  ) => [
    for (final range in formats)
      if (range.start < end && range.end > start)
        NoteFormatRange(
          start: max(range.start, start) - start,
          end: min(range.end, end) - start,
          format: range.format,
        ),
  ];

  /// Where each offset of [after] is in [now], for offsets on lines [now]
  /// kept as they were, or at the start of one; null for the rest. Lines are
  /// matched as the longest run they share in order, so typing on other
  /// lines, however many, moves an offset without losing it.
  static int? Function(int) _keptLines(String after, String now) {
    List<int> starts(String text) => [
      0,
      for (var i = 0; i < text.length; i++)
        if (text.codeUnitAt(i) == 0x0A) i + 1,
    ];
    final a = starts(after);
    final b = starts(now);
    String line(String text, List<int> at, int i) =>
        text.substring(at[i], i + 1 < at.length ? at[i + 1] : text.length);
    final pairs = <int, int>{};
    var head = 0;
    while (head < a.length &&
        head < b.length &&
        line(after, a, head) == line(now, b, head)) {
      pairs[head] = head;
      head++;
    }
    var tail = 0;
    while (tail < a.length - head &&
        tail < b.length - head &&
        line(after, a, a.length - 1 - tail) ==
            line(now, b, b.length - 1 - tail)) {
      pairs[a.length - 1 - tail] = b.length - 1 - tail;
      tail++;
    }
    final n = a.length - head - tail;
    final m = b.length - head - tail;
    if (n > 0 && m > 0 && n * m <= 1000000) {
      final lengths = List.generate(n + 1, (_) => List.filled(m + 1, 0));
      for (var i = n - 1; i >= 0; i--) {
        for (var j = m - 1; j >= 0; j--) {
          lengths[i][j] = line(after, a, head + i) == line(now, b, head + j)
              ? lengths[i + 1][j + 1] + 1
              : max(lengths[i + 1][j], lengths[i][j + 1]);
        }
      }
      for (var i = 0, j = 0; i < n && j < m;) {
        if (line(after, a, head + i) == line(now, b, head + j)) {
          pairs[head + i++] = head + j++;
        } else if (lengths[i + 1][j] >= lengths[i][j + 1]) {
          i++;
        } else {
          j++;
        }
      }
    }
    return (at) {
      var i = a.length - 1;
      while (a[i] > at) {
        i--;
      }
      final j = pairs[i];
      if (j != null) return b[j] + at - a[i];
      final above = i > 0 && at == a[i] ? pairs[i - 1] : null;
      return above == null ? null : b[above] + a[i] - a[i - 1];
    };
  }

  /// Takes [after] back to [before] by writing [back], the old text of each
  /// changed stretch, over it. Possible while the note may still be changed
  /// and every stretch is as it was written; typing elsewhere in the note
  /// since is kept.
  McpUndo _undo(Note before, Note after, List<McpRegion> back) {
    List<McpRegion>? located() {
      final now = notes.byId(after.id);
      if (now == null ||
          now.isHidden ||
          now.isTrashed ||
          now.isDrawing ||
          readOnlyReason(now) != null) {
        return null;
      }
      if (now.body == after.body) return back;
      final edit = diffTexts(after.body, now.body);
      final delta = edit.newEnd - edit.oldEnd;
      final kept = _keptLines(after.body, now.body);
      int? moved(int at, {required bool end}) {
        if (end ? at <= edit.start : at < edit.start) return at;
        if (end ? at > edit.oldEnd : at >= edit.oldEnd) return at + delta;
        return kept(at);
      }

      final out = <McpRegion>[];
      for (final region in back) {
        final start = moved(region.start, end: false);
        final end = moved(region.end, end: true);
        if (start == null ||
            end == null ||
            end - start != region.end - region.start ||
            now.body.substring(start, end) !=
                after.body.substring(region.start, region.end)) {
          return null;
        }
        out.add((
          start: start,
          end: end,
          text: region.text,
          formats: region.formats,
        ));
      }
      return out;
    }

    return (
      possible: () => located() != null,
      run: () {
        final regions = located();
        if (regions == null) return;
        final now = notes.byId(after.id)!;
        if (now.body == after.body &&
            listEquals(now.formats, after.formats) &&
            listEquals(now.attachments, after.attachments)) {
          _write(
            now,
            before.body,
            formats: before.formats,
            attachments: before.attachments,
          );
          return;
        }
        _splice(now, regions);
      },
    );
  }

  /// Where [view], an offset in [bodyOf]'s text, is in the note's own text.
  int _realOffset(Note note, int view) {
    var shift = 0;
    for (final ref in note.attachments) {
      final at = ref.offset + shift;
      if (view <= at) break;
      final width = _placeholder(ref.mime).length;
      if (view < at + width) {
        throw const McpRefusal('That offset is inside an attachment.');
      }
      shift += width - 1;
    }
    final real = view - shift;
    if (real < 0 || real > note.body.length) {
      throw const McpRefusal('That offset is past the end of the note.');
    }
    return real;
  }

  static const String _anchor = '\uFFFC';

  static String _clipped(String text) =>
      text.length <= 40 ? text : '${text.substring(0, 39)}…';

  // ---------------------------------------------------------------------------
  // Tags

  TagStore get _tags =>
      tags ?? (throw const McpRefusal('Tags aren’t available here.'));

  Tag _tag(String name) => switch (_tags.named(name)) {
    final tag? when _visible(tag) => tag,
    _ => throw McpRefusal('There’s no tag called “${name.trim()}”.'),
  };

  /// Whether an assistant may know [tag] exists: no Hidden note carries it,
  /// or a note it can see does too. A tag only Hidden notes carry is as
  /// hidden as they are, its name included.
  bool _visible(Tag tag) =>
      !_onHidden(tag) ||
      notes.allNotes.any(
        (note) => !note.isHidden && !note.isTrashed && _carries(note, tag),
      );

  bool _onHidden(Tag tag) =>
      notes.allNotes.any((note) => note.isHidden && _carries(note, tag));

  bool _carries(Note note, Tag tag) =>
      _tags.tagsOf(note.id).any((each) => each.id == tag.id);

  /// [name]'s tag, if changing it reaches no Hidden note. The refusal says
  /// nothing of why, so it gives no Hidden note away.
  Tag _changeableTag(String name) {
    final tag = _tag(name);
    if (_onHidden(tag)) {
      throw const McpRefusal('Change this tag in Kapy Notes.');
    }
    return tag;
  }

  /// The live tag called [name], ignoring case.
  Tag tagNamed(String name) => _tag(name);

  /// The tags on [note], in its order. Read by every summary.
  List<Tag> tagsOf(Note note) => tags?.tagsOf(note.id) ?? const [];

  /// Every tag, with how many notes an assistant can see carry it.
  List<({Tag tag, int notes})> allTags() {
    final store = _tags;
    final counts = <String, int>{};
    for (final note in list(place: McpPlace.notesAndArchive)) {
      for (final tag in store.tagsOf(note.id)) {
        counts[tag.id] = (counts[tag.id] ?? 0) + 1;
      }
    }
    return [
      for (final tag in store.tags)
        if (_visible(tag)) (tag: tag, notes: counts[tag.id] ?? 0),
    ];
  }

  /// Adds and takes off tags by name. Tags are the person's own, so a shared
  /// or archived note can carry them too. Returns which tags it actually
  /// added, took off and created, for Recent activity and Undo.
  ({List<Tag> added, List<Tag> removed, List<Tag> created}) retag(
    String id, {
    List<String> add = const [],
    List<String> remove = const [],
    bool createMissing = false,
  }) {
    read(id);
    final store = _tags;
    final current = [for (final tag in store.tagsOf(id)) tag.id];
    final off = {for (final name in remove) _tag(name).id};
    final existing = <Tag>[];
    final missing = <String>[];
    for (final name in add) {
      final tag = store.named(name);
      if (tag != null && (createMissing || _visible(tag))) {
        existing.add(tag);
      } else if (!createMissing) {
        throw McpRefusal(
          'There’s no tag called “${name.trim()}”. Set create_missing to '
          'make it.',
        );
      } else if (!missing.any(
        (m) => m.toLowerCase() == name.trim().toLowerCase(),
      )) {
        _clean(name, tagNameMax * 2, 'tag name');
        if (name.trim().isEmpty || name.trim().runes.length > tagNameMax) {
          throw const McpRefusal(
            'A tag’s name is 1 to $tagNameMax characters.',
          );
        }
        missing.add(name.trim());
      }
    }
    final keep = [
      for (final tagId in current)
        if (!off.contains(tagId)) tagId,
    ];
    final adding = {
      for (final tag in existing)
        if (!keep.contains(tag.id)) tag.id,
    }.toList();
    if (keep.length + adding.length + missing.length > noteTagsMax) {
      throw const McpRefusal('A note carries at most $noteTagsMax tags.');
    }
    final created = [for (final name in missing) store.create(name)!];
    store.setTags(id, [...keep, ...adding, for (final tag in created) tag.id]);
    return (
      added: [...existing.where((tag) => adding.contains(tag.id)), ...created],
      removed: [
        for (final tagId in current)
          if (off.contains(tagId)) store.byId(tagId)!,
      ],
      created: created,
    );
  }

  /// A new tag. Refused if one has that name already.
  Tag createTag(String name, {String? colour}) {
    final store = _tags;
    _clean(name, tagNameMax * 2, 'name');
    final taken = store.named(name);
    if (taken != null) {
      throw McpRefusal(
        _visible(taken)
            ? 'There’s already a tag called “${name.trim()}”.'
            : 'Choose another name for that tag.',
      );
    }
    if (colour != null) _colour(colour);
    final tag =
        store.create(name) ??
        (throw const McpRefusal(
          'A tag’s name is 1 to $tagNameMax characters.',
        ));
    if (colour != null) store.recolour(tag.id, colour);
    return store.byId(tag.id)!;
  }

  Tag renameTag(String name, String to) {
    final tag = _changeableTag(name);
    _clean(to, tagNameMax * 2, 'name');
    if (!_tags.rename(tag.id, to)) {
      throw McpRefusal(
        _tags.named(to) != null
            ? 'There’s already a tag called “${to.trim()}”.'
            : 'A tag’s name is 1 to $tagNameMax characters.',
      );
    }
    return _tags.byId(tag.id)!;
  }

  Tag recolourTag(String name, String colour) {
    final tag = _changeableTag(name);
    _tags.recolour(tag.id, _colour(colour));
    return _tags.byId(tag.id)!;
  }

  /// Deletes a tag and nothing else: every note stays, and Undo puts it
  /// back on them.
  Tag deleteTag(String name) {
    final tag = _changeableTag(name);
    _tags.delete(tag.id);
    return tag;
  }

  static String _colour(String colour) {
    if (colour == noTagColour || tagColours.contains(colour)) return colour;
    throw McpRefusal(
      'A tag’s colour is one of ${tagColours.join(', ')}, or $noTagColour.',
    );
  }

  // ---------------------------------------------------------------------------
  // Tasks

  /// The task [taskId] names, in a note an assistant may change.
  McpTask _taskAt(String taskId) {
    final split = taskId.indexOf('~');
    if (split <= 0) throw const McpRefusal('No task with that id.');
    final note = _writable(taskId.substring(0, split));
    final task = tasksIn(note).where((task) => task.id == taskId).firstOrNull;
    if (task == null) {
      throw const McpRefusal('That task changed; list the tasks again.');
    }
    return task;
  }

  /// Changes a task's words.
  ({McpTask task, McpUndo? undo}) rewordTask(String taskId, String text) {
    final words = _taskWords(text);
    final task = _taskAt(taskId);
    final written = _splice(task.note, [
      (
        start: task.line.textStart,
        end: task.line.end,
        text: words,
        formats: const [],
      ),
    ]);
    return (
      task: tasksIn(
        written.note,
      ).firstWhere((each) => each.line.start == task.line.start),
      undo: written.undo,
    );
  }

  /// Takes a task's line out of its note. The note stays.
  McpWritten removeTask(String taskId) {
    final task = _taskAt(taskId);
    return _splice(task.note, [_lineOf(task)]);
  }

  /// Moves a task to the end of [noteId], or before [beforeTaskId] there,
  /// ticked or not as it was, and in the style that note's tasks use.
  ({McpTask task, McpUndo? undo}) moveTask(
    String taskId, {
    required String noteId,
    String? beforeTaskId,
  }) {
    final task = _taskAt(taskId);
    final target = _writable(noteId);
    if (beforeTaskId == taskId) return (task: task, undo: null);
    final before = beforeTaskId == null ? null : _taskAt(beforeTaskId);
    if (before != null && before.note.id != noteId) {
      throw const McpRefusal('before_task_id is a task in that note.');
    }
    final line = '${taskBoxOf(target, done: task.done)}${task.text}';
    final body = target.body;
    final McpRegion insert = before != null
        ? (
            start: before.line.start,
            end: before.line.start,
            text: '$line\n',
            formats: const [],
          )
        : _atEnd(body, line);
    final removal = _lineOf(task);
    var at = insert.start + (insert.text.startsWith('\n') ? 1 : 0);
    final McpWritten written;
    final List<McpUndo?> undos;
    if (target.id == task.note.id) {
      if (insert.start >= removal.end) at -= removal.end - removal.start;
      written = _splice(
        target,
        [removal, insert]..sort((a, b) => a.start.compareTo(b.start)),
      );
      undos = [written.undo];
    } else {
      if (body.length + insert.text.length > maxNoteLength) {
        throw const McpRefusal('That would make the note too long.');
      }
      written = _splice(target, [insert]);
      undos = [
        written.undo,
        _splice(task.note, [removal]).undo,
      ];
    }
    return (
      task: tasksIn(written.note).firstWhere((each) => each.line.start == at),
      undo: both(undos),
    );
  }

  /// Several undos as one, possible while every one of them is.
  static McpUndo? both(List<McpUndo?> undos) {
    final each = undos.nonNulls.toList();
    if (each.isEmpty) return null;
    return (
      possible: () => each.every((undo) => undo.possible()),
      run: () {
        for (final undo in each.reversed) {
          undo.run();
        }
      },
    );
  }

  /// The whole line [task] is on, with the line break that ends it, or the
  /// one before it at the end of a note.
  McpRegion _lineOf(McpTask task) {
    final body = task.note.body;
    final line = body.substring(task.line.start, task.line.end);
    if (line.contains(_anchor)) {
      throw const McpRefusal(
        'That task holds an attachment, and assistants can’t remove those.',
      );
    }
    if (task.line.end < body.length) {
      return (
        start: task.line.start,
        end: task.line.end + 1,
        text: '',
        formats: const [],
      );
    }
    final start = task.line.start > 0 ? task.line.start - 1 : 0;
    return (start: start, end: task.line.end, text: '', formats: const []);
  }

  String _taskWords(String text) {
    final words = _clean(text, maxTaskText, 'text').trim();
    if (words.isEmpty || words.contains('\n')) {
      throw const McpRefusal('A task is one line of text.');
    }
    return words;
  }

  /// A task box in the style [note]'s tasks already use.
  String taskBoxOf(Note note, {bool done = false}) {
    final existing = taskLines(note.body);
    final markdown =
        existing.isNotEmpty &&
        !_glyphBox.hasMatch(
          note.body.substring(existing.first.start, existing.first.textStart),
        );
    return markdown ? (done ? '- [x] ' : '- [ ] ') : (done ? '☑ ' : '☐ ');
  }

  // ---------------------------------------------------------------------------
  // Drawings

  /// Adds [add] to the drawing [id] and takes [remove] off it, or starts a
  /// new drawing called [title] when [id] is null. Returns the drawing and
  /// the ids its new elements were given.
  ({Note note, List<String> added, McpUndo undo}) draw({
    String? id,
    String? title,
    List<Object?> add = const [],
    List<String> remove = const [],
  }) {
    if (add.length > McpDrawing.maxPerCall) {
      throw const McpRefusal(
        'That’s more than ${McpDrawing.maxPerCall} elements at once.',
      );
    }
    String? heading;
    Note? existing;
    if (id == null) {
      heading = _clean(title ?? '', maxTitle, 'title').trim();
      if (heading.isEmpty || heading.contains('\n')) {
        throw const McpRefusal('A new drawing needs a one-line title.');
      }
      if (remove.isNotEmpty) {
        throw const McpRefusal('A new drawing has nothing to remove.');
      }
      _checkCreate();
    } else {
      existing = _changeable(id);
      if (!existing.isDrawing) {
        throw const McpRefusal(
          'That note has text, not a drawing. Leave out note_id to start a '
          'drawing.',
        );
      }
    }
    var drawing = existing?.drawing ?? NoteDrawing.empty;
    final unknown = remove.where((each) => drawing.byId(each) == null);
    if (unknown.isNotEmpty) {
      throw McpRefusal('There’s no element ${unknown.first} in that drawing.');
    }
    final taken = [for (final each in remove) drawing.byId(each)!];
    final z = drawing.nextZ;
    final elements = [
      for (final (i, raw) in add.indexed)
        McpDrawing.parse(raw, id: NotesStore.newId(), z: z + i),
    ];
    drawing = drawing.remove(remove).upsert(elements);
    if (drawing.elements.length > McpDrawing.maxElements) {
      throw const McpRefusal(
        'A drawing holds at most ${McpDrawing.maxElements} elements.',
      );
    }
    final noteId =
        existing?.id ?? notes.create(authored: false, drawing: true).id;
    notes.updateDrawing(noteId, drawing, title: heading, authored: false);
    final made = notes.byId(noteId)!;
    final added = [for (final element in elements) element.id];
    if (existing == null) {
      return (note: made, added: added, undo: createdUndo(made));
    }
    return (
      note: made,
      added: added,
      undo: (
        possible: () {
          final now = notes.byId(noteId);
          final drawn = now?.drawing;
          return now != null &&
              drawn != null &&
              _live(noteId) &&
              readOnlyReason(now) == null &&
              added.every((each) => drawn.byId(each) != null) &&
              taken.every((each) => drawn.byId(each.id) == null);
        },
        run: () {
          final now = notes.byId(noteId)!;
          notes.updateDrawing(
            noteId,
            now.drawing!.remove(added).upsert(taken),
            authored: false,
          );
        },
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Voice notes

  /// What an assistant calls a voice note within its note.
  static String voiceIdOf(NoteAttachmentRef ref) =>
      ref.hash.length > 12 ? ref.hash.substring(0, 12) : ref.hash;

  NoteVoiceRef voice(String noteId, String voiceId) {
    final note = read(noteId);
    for (final ref in note.attachments) {
      if (ref is NoteVoiceRef && voiceIdOf(ref) == voiceId) return ref;
    }
    throw const McpRefusal('No voice note with that id in this note.');
  }

  Note _write(
    Note note,
    String body, {
    List<NoteFormatRange>? formats,
    List<NoteAttachmentRef>? attachments,
  }) {
    if (body.length > maxNoteLength) {
      throw const McpRefusal('That would make the note too long.');
    }
    if (body == note.body && formats == null && attachments == null) {
      return note;
    }
    notes.updateForAssistant(
      note.id,
      body,
      diffTexts(note.body, body),
      formats: formats,
      attachments: attachments,
    );
    return notes.byId(note.id)!;
  }

  FolderStore _folderStore() {
    final store = folders;
    if (store == null) throw const McpRefusal('Notebooks aren’t available.');
    return store;
  }

  static String folderRefusal(FolderRefusal refusal) => switch (refusal) {
    FolderRefusal.emptyName => 'Give the notebook a name.',
    FolderRefusal.longName => 'Use up to $folderNameMax characters.',
    FolderRefusal.nameTaken => 'A notebook here already has that name.',
    FolderRefusal.tooDeep =>
      'Notebooks go at most $folderDepthMax levels deep.',
    FolderRefusal.intoItself => 'A notebook can’t go inside itself.',
    FolderRefusal.gone => 'That notebook was deleted.',
    FolderRefusal.full =>
      'Notebooks are full. Take some notes out of notebooks to make room.',
  };

  /// Whether a note may sit in a folder: the person's own, not a drawing,
  /// not archived, and not one shared with them.
  bool showsInFolder(Note note) =>
      !note.isDrawing &&
      !note.isHidden &&
      !note.isArchived &&
      !_sharedWithMe(note);

  /// The live folders, each under its parent, with the notes filed in it.
  List<Map<String, Object?>> listFolders() {
    final store = _folderStore();
    final tree = store.tree;
    final visible = notes.notes.where(showsInFolder).toList();
    final out = <Folder>[];
    void walk(String? parent) {
      for (final folder in tree.childrenOf(parent)) {
        out.add(folder);
        walk(folder.id);
      }
    }

    walk(null);
    return [
      for (final folder in out)
        {
          'id': folder.id,
          'name': folder.name,
          'parent_id': folder.parentId,
          'notes': [
            for (final note in tree.notesIn(visible, folder.id)) note.id,
          ],
        },
    ];
  }

  Folder createFolder(String name, {String? parentId}) {
    final store = _folderStore();
    final refusal = store.checkCreate(name, parentId: parentId);
    if (refusal != null) throw McpRefusal(folderRefusal(refusal));
    return store.create(name, parentId: parentId)!;
  }

  Folder renameFolder(String id, String name) {
    final store = _folderStore();
    final refusal = store.rename(id, name);
    if (refusal != null) throw McpRefusal(folderRefusal(refusal));
    return store.tree.byId(id)!;
  }

  Folder moveFolder(String id, {String? parentId}) {
    final store = _folderStore();
    final refusal = store.move(id, parentId: parentId);
    if (refusal != null) throw McpRefusal(folderRefusal(refusal));
    return store.tree.byId(id)!;
  }

  Folder deleteFolder(String id) {
    final store = _folderStore();
    final folder = store.tree.byId(id);
    if (folder == null) throw McpRefusal(folderRefusal(FolderRefusal.gone));
    store.delete(id);
    return folder;
  }

  Folder restoreFolder(String id) {
    final store = _folderStore();
    store.restore(id);
    final folder = store.tree.byId(id);
    if (folder == null) throw McpRefusal(folderRefusal(FolderRefusal.gone));
    return folder;
  }

  /// Files [id] in [folderId], or takes it out of every folder when that is
  /// null. A drawing, a Hidden note, an archived note and a note shared with
  /// the person are refused. Hidden reads as missing.
  String? fileNote(String id, String? folderId) {
    final store = _folderStore();
    final note = read(id);
    if (note.isDrawing) throw const McpRefusal('Notebooks hold notes only.');
    if (note.isArchived) {
      throw const McpRefusal('Archived notes can’t be put in a notebook.');
    }
    if (_sharedWithMe(note)) {
      throw const McpRefusal(
        'Notes shared with you can’t be put in a notebook.',
      );
    }
    final from = store.tree.folderOf(id);
    final refusal = store.file([id], folderId);
    if (refusal != null) throw McpRefusal(folderRefusal(refusal));
    return from;
  }

  /// Refuses [text] that has characters a note can't hold.
  static void checkText(String text, String field) =>
      _clean(text, text.length, field);

  /// [text] as it may be written into a note: line breaks as `\n`, and no
  /// control characters or attachment anchors, which would fake a picture.
  static String _clean(String text, int max, String field) {
    final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (normalized.length > max) {
      throw McpRefusal('The $field is longer than $max characters.');
    }
    for (final unit in normalized.codeUnits) {
      if ((unit < 0x20 && unit != 0x0A && unit != 0x09) ||
          unit == 0x7F ||
          unit == 0xFFFC) {
        throw McpRefusal('The $field has characters a note can’t hold.');
      }
    }
    return normalized;
  }
}
