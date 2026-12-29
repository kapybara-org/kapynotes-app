import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../data/note.dart';
import '../../data/note_attachment.dart';
import '../../data/note_days.dart';
import '../../data/notes_store.dart';
import '../../data/stamped.dart';
import '../../crdt/note_doc.dart';
import '../../data/task_board.dart';
import '../../data/task_details.dart';
import '../../data/task_index.dart';
import '../../data/task_library.dart';
import '../../data/task_lines.dart';
import '../../data/task_repeat.dart';
import '../editor/editor_formatting.dart';
import 'task_choice.dart';

/// What Tasks does to tasks: everything that writes, kept apart from how it
/// looks. A task's box and words live in its note, so ticking, adding and
/// removing write the note; its place in the list, its dot and Do now live
/// in the task index.
///
/// Notifies when the notes or the index change, and reads the board once
/// per change for everything that shows it.
class TasksController extends ChangeNotifier {
  /// The task the menu bar asked the Tasks screen to open a sheet for.
  /// Cleared once the screen has taken it. Not a change to any note.
  ///
  /// Each request carries a number, so asking for the task that is already
  /// asked for still notifies, and a screen that opens after the ask finds it
  /// waiting. See [TasksScreenState._takeSheetRequest].
  final ValueNotifier<({String id, int seq})?> sheetRequest = ValueNotifier(
    null,
  );
  int _sheetSeq = 0;

  void requestSheet(String taskId) =>
      sheetRequest.value = (id: taskId, seq: ++_sheetSeq);

  /// Words Search asked the Tasks screen to find, from its "Show all N in
  /// Tasks". Cleared once the screen has taken them, as [sheetRequest].
  final ValueNotifier<({String text, int seq})?> findRequest = ValueNotifier(
    null,
  );

  void requestFind(String text) =>
      findRequest.value = (text: text, seq: ++_sheetSeq);
  TasksController({
    required this.notes,
    required this.library,
    required this.canEdit,
    DateTime Function()? now,
  }) : now = now ?? DateTime.now {
    _sources.addListener(_changed);
  }

  final NotesStore notes;
  final TaskLibrary library;
  final bool Function(Note note) canEdit;
  final DateTime Function() now;

  late final Listenable _sources = Listenable.merge([notes, library]);
  TaskBoard? _board;

  TaskIndex get index => library.index;

  NoteDoc? docOf(String noteId) =>
      library.isLoaded ? library.docs.get(noteId)?.doc : null;

  Future<void> reconcileNow() => library.reconcileNow();

  void _changed() {
    _board = null;
    if (library.isLoaded) {
      final resets = index.takeRepeatResets(_canEmpty);
      if (resets.isNotEmpty) scheduleMicrotask(() => _emptyBoxes(resets));
      if (_aside != null) scheduleMicrotask(_checkAside);
    }
    notifyListeners();
  }

  bool _canEmpty(String id) {
    final entry = index.byId(id);
    final note = entry == null ? null : notes.byId(entry.noteId);
    return note != null && canEdit(note);
  }

  /// Empties the boxes of repeating tasks ticked in their note that have
  /// moved on: the tick is in their record, and the line waits for the next
  /// date. A box someone emptied already, or a line the note no longer
  /// holds, is left as it is.
  void _emptyBoxes(Set<String> ids) {
    for (final id in ids) {
      final entry = index.byId(id);
      final note = entry == null ? null : notes.byId(entry.noteId);
      final doc = entry == null ? null : docOf(entry.noteId);
      if (entry == null || note == null || doc == null) continue;
      if (doc.text != note.body || !canEdit(note)) continue;
      final lines = taskLines(note.body);
      final at = taskLineIndex(doc, lines, entry.anchor);
      if (at < 0 || !lines[at].done) continue;
      _mark(note, lines[at], done: false);
    }
  }

  /// Writes [line]'s box in [note] as ticked or empty.
  void _mark(Note note, TaskLine line, {required bool done}) {
    final head = note.body.substring(line.start, line.textStart);
    final glyph = head.indexOf(RegExp('[☐☑]'));
    final box = glyph >= 0 ? glyph : head.indexOf('[') + 1;
    final mark = glyph >= 0 ? (done ? '☑' : '☐') : (done ? 'x' : ' ');
    _rewrite(note, line.start + box, line.start + box + 1, mark);
  }

  @override
  void dispose() {
    sheetRequest.dispose();
    findRequest.dispose();
    _sources.removeListener(_changed);
    super.dispose();
  }

  TaskBoard read() => _board ??= TaskBoard.read(
    entries: index.entries,
    notes: notes.notes,
    docOf: docOf,
    memo: _memo,
  );

  late final TaskBoardMemo _memo = TaskBoardMemo((noteId) {
    final record = library.isLoaded ? library.docs.get(noteId) : null;
    return record == null ? null : (record, record.revision);
  });

  int _stamp() => now().millisecondsSinceEpoch;

  /// The record as the index holds it now, changed by [change].
  void _change(TaskItem item, TaskEntry Function(TaskEntry entry) change) {
    final entry = index.byId(item.id);
    if (entry != null) index.update(change(entry));
  }

  /// [item]'s note and line as they are now, once the index has caught up
  /// with the note. Null when the task has gone, or when the note's text and
  /// its document disagree and a write would land in the wrong place.
  Future<(Note, TaskLine)?> _current(TaskItem item) async {
    await reconcileNow();
    final note = notes.byId(item.note.id);
    final doc = docOf(item.note.id);
    final entry = index.byId(item.id);
    if (note == null || doc == null || entry == null) return null;
    if (doc.text != note.body || !canEdit(note)) return null;
    final lines = taskLines(note.body);
    final at = taskLineIndex(doc, lines, entry.anchor);
    return at < 0 ? null : (note, lines[at]);
  }

  /// Replaces [start]..[end] of [note]'s text with [replacement], carrying
  /// its styles and pictures across.
  void _rewrite(Note note, int start, int end, String replacement) {
    final body = note.body.replaceRange(start, end, replacement);
    notes.updateDocument(
      note.id,
      body,
      rebaseNoteFormats(
        oldText: note.body,
        newText: body,
        formats: note.formats,
        insertedFormats: const {},
      ),
      rebaseNoteAttachments(
        oldText: note.body,
        newText: body,
        attachments: note.attachments,
        selectionStart: start,
        selectionEnd: end,
      ),
      (start: start, oldEnd: end, newEnd: start + replacement.length),
    );
  }

  /// Ticks or unticks [item]'s box in its note. Unticked from Done, it goes
  /// back in at the end of the list. False when the box can't be written: a
  /// note shared to view only, or one whose text and document disagree.
  ///
  /// A repeating task's tick goes through [tickRepeat].
  Future<bool> setDone(TaskItem item, {required bool done}) async {
    if (done && index.byId(item.id)?.repeating != null) {
      return await tickRepeat(item) != null;
    }
    final current = await _current(item);
    if (current == null) return false;
    final (note, line) = current;
    _mark(note, line, done: done);
    final at = _stamp();
    _change(
      item,
      (entry) => entry.copyWith(
        doneAt: Stamped(done ? at : null, at),
        dot: Stamped(false, at),
        doNow: Stamped(false, at),
        enteredAt: done ? null : at,
        touchedAt: at,
      ),
    );
    await reconcileNow();
    return true;
  }

  /// The one tick for a repeating task, whichever box was ticked: the tick
  /// is recorded for the date it's on, or today when that's passed, and the
  /// task moves to the date after it, its line's box staying empty. On the
  /// last date it's done, as any task: its line is ticked. Null when the
  /// box can't be written, as [setDone].
  Future<RepeatTick?> tickRepeat(TaskItem item) async {
    final current = await _current(item);
    final before = index.byId(item.id);
    if (current == null || before?.repeating == null) return null;
    final at = _stamp();
    final ticked = before!.tickRepeat(at: at, today: now(), stamp: at);
    var entry = ticked.entry.copyWith(
      dot: Stamped(false, at),
      doNow: Stamped(false, at),
      touchedAt: at,
    );
    if (ticked.last) {
      final (note, line) = current;
      _mark(note, line, done: true);
      entry = entry.copyWith(doneAt: Stamped(at, at));
    }
    index.update(entry);
    await reconcileNow();
    return RepeatTick(
      before: before,
      day: ticked.day,
      next: ticked.last ? null : entry.placedDay!,
    );
  }

  /// Takes [tick] back: the task is on its date again, the tick is undone,
  /// and a last one is open again.
  Future<void> undoTick(TaskItem item, RepeatTick tick) async {
    final last = tick.next == null;
    final current = last ? await _current(item) : null;
    final entry = index.byId(item.id);
    if (entry == null) return;
    if (current != null && current.$2.done) {
      _mark(current.$1, current.$2, done: false);
    }
    final at = _stamp();
    final before = tick.before;
    index.update(
      entry
          .placedBackAt(TaskPlace.of(before), at)
          .copyWith(
            repeat: entry.repeat,
            ticks: capTicks({...entry.ticks, dayKey(tick.day): -at}),
            dot: Stamped(before.dot.v, at),
            doNow: Stamped(before.doNow.v, at),
            doneAt: last ? Stamped(null, at) : null,
            touchedAt: at,
          ),
    );
    await reconcileNow();
  }

  /// Takes back a repeating task's latest tick, as unticking its struck
  /// row on the Calendar does: the tick is undone, and the task goes back
  /// to that day while it has moved on past it. False for any other day.
  bool untickLatest(TaskItem item, DateTime day) {
    final entry = index.byId(item.id);
    final own = entry?.placedDay;
    final days = entry == null ? const <DateTime>[] : takenDays(entry.ticks);
    final note = notes.byId(item.note.id);
    if (entry == null || own == null || days.isEmpty) return false;
    if (days.last != day || note == null || !canEdit(note)) return false;
    final at = _stamp();
    final unticked = entry.copyWith(
      ticks: {...entry.ticks, dayKey(day): -at},
      touchedAt: at,
    );
    index.update(own.isAfter(day) ? _onDay(unticked, day, at) : unticked);
    return true;
  }

  /// [entry] on [day], at its minute with its alert when it has an hour,
  /// else on [day] with none.
  static TaskEntry _onDay(TaskEntry entry, DateTime day, int at) =>
      switch (entry.time.v) {
        final t? => entry.copyWith(
          time: Stamped(TaskTime(day, t.minute, alert: t.alert), at),
        ),
        null => entry.copyWith(
          time: Stamped(null, at),
          day: Stamped(dateOnlyOf(day), at),
        ),
      };

  /// Moves a repeating task to its next date without a tick, or an overdue
  /// one to the first date that's today or later, at its hour or with none
  /// as it had. Returns where it was, for [restorePlace], and the date it
  /// moved to, or null when there's none left to move to or its note can't
  /// be changed.
  ({TaskPlace from, DateTime to})? skip(TaskItem item) {
    final entry = index.byId(item.id);
    final note = notes.byId(item.note.id);
    if (entry == null || note == null || !canEdit(note)) return null;
    final to = entry.skipTo(now());
    if (to == null) return null;
    final at = _stamp();
    index.update(_onDay(entry.copyWith(touchedAt: at), to, at));
    return (from: TaskPlace.of(entry), to: to);
  }

  /// Writes [body] over [note]'s text as the one stretch that differs, so
  /// the characters either side keep their place, and the tasks anchored in
  /// them their identity.
  void _rewriteTo(Note note, String body) {
    if (body == note.body) return;
    var start = 0;
    final oldLen = note.body.length;
    final newLen = body.length;
    while (start < oldLen &&
        start < newLen &&
        note.body.codeUnitAt(start) == body.codeUnitAt(start)) {
      start++;
    }
    var tail = 0;
    while (tail < oldLen - start &&
        tail < newLen - start &&
        note.body.codeUnitAt(oldLen - 1 - tail) ==
            body.codeUnitAt(newLen - 1 - tail)) {
      tail++;
    }
    _rewrite(note, start, oldLen - tail, body.substring(start, newLen - tail));
  }

  /// Writes [plain] as the words under [item], in its note: its description.
  /// Pictures already there stay. An empty [plain] takes an empty block away
  /// and leaves a note that had no details exactly as it was.
  Future<void> setDetails(TaskItem item, String plain) async {
    final current = await _current(item);
    if (current == null) return;
    final (note, line) = current;
    _rewriteTo(note, replaceTaskDetails(note.body, line, plain));
    await reconcileNow();
  }

  /// Changes [item]'s words in its note, on one line. Its place in the list,
  /// its picks and its time stay with it, even when the edit takes the first
  /// character its record is anchored to. False when nothing was written:
  /// empty words, a note shared to view only, or the task gone. Returns the
  /// task's id afterwards, which a new first character can change.
  Future<String?> setWords(TaskItem item, String words) async {
    final text = words.replaceAll(RegExp(r'\s*\n\s*'), ' ').trim();
    if (text.isEmpty) return null;
    final current = await _current(item);
    if (current == null) return null;
    final (note, line) = current;
    if (note.body.substring(line.textStart, line.end) == text) return item.id;
    final before = index.byId(item.id)!;
    final from = _stamp();
    _rewriteTo(note, note.body.replaceRange(line.textStart, line.end, text));
    await reconcileNow();
    if (index.byId(item.id) != null) return item.id;
    return _carry(before, noteId: note.id, from: from, words: text);
  }

  /// Gives [before]'s place, picks and time to the task that came back in
  /// [noteId] since [from] with [words], once its own record has gone, and
  /// returns that task's id.
  String? _carry(
    TaskEntry before, {
    required String noteId,
    required int from,
    required String words,
  }) {
    for (final back in [...read().open, ...read().done]) {
      if (back.note.id != noteId || back.entry.addedAt < from) continue;
      if (back.words != words) continue;
      index.update(
        before.movedTo(
          id: back.id,
          anchor: back.entry.anchor,
          words: back.entry.words,
          noteId: noteId,
        ),
      );
      return back.id;
    }
    return null;
  }

  /// Whether [item] can go to another note: its note is this person's to
  /// change and nothing under it is a picture, a video or a file, which stay
  /// with the note they were added to.
  bool canMove(TaskItem item) =>
      canEdit(item.note) &&
      !(item.details?.hasMedia ?? false) &&
      !_holdsPicture(item.note.body, item.line);

  /// Whether a picture's mark sits on the task's own line, as a paste or an
  /// older note can leave it: a move would part it from its picture.
  bool _holdsPicture(String body, TaskLine line) =>
      body.substring(line.start, line.end).contains('\uFFFC');

  /// Moves [item], with its description, to the end of [noteId], or of the
  /// note for tasks with no note when null. It keeps its place in the list,
  /// its picks and its time. Returns its id there and what moves it back, or
  /// null when it couldn't move: see [canMove], and a target this person
  /// can't change.
  Future<({String? id, Future<void> Function() undo})?> moveTo(
    TaskItem item,
    String? noteId,
  ) async {
    if (!canMove(item)) return null;
    final target = noteId == null ? read().home : notes.byId(noteId);
    if (noteId != null && target == null) return null;
    if (target?.id == item.note.id) return null;
    if (target != null && !canEdit(target)) return null;
    final current = await _current(item);
    if (current == null) return null;
    final (source, line) = current;
    final block = taskBlockOf(source.body, line);
    if ((block?.details?.hasMedia ?? false) ||
        _holdsPicture(source.body, line)) {
      return null;
    }
    final end = block?.details?.end ?? line.end;
    final indent = RegExp(
      r'^[ \t]*',
    ).stringMatch(source.body.substring(line.start, line.textStart))!;
    final lines = source.body.substring(line.start, end).split('\n');
    final moved = [
      for (final each in lines)
        each.startsWith(indent)
            ? each.substring(indent.length)
            : each.trimLeft(),
    ].join('\n');
    final last = end >= source.body.length;
    final cutFrom = last && line.start > 0 ? line.start - 1 : line.start;
    final cutTo = last ? end : end + 1;
    final cut = source.body.substring(cutFrom, cutTo);
    final before = index.byId(item.id)!;
    final words = item.words;
    final from = _stamp();
    _rewrite(source, cutFrom, cutTo, '');
    final String into;
    if (target == null) {
      into = notes.create(body: '${TaskBoard.homeTitle}\n$moved').id;
    } else {
      final now = notes.byId(target.id)!;
      final glue = now.body.isEmpty || now.body.endsWith('\n') ? '' : '\n';
      _rewrite(now, now.body.length, now.body.length, '$glue$moved');
      into = target.id;
    }
    await reconcileNow();
    final id = _carry(before, noteId: into, from: from, words: words);
    Future<void> undo() async {
      final there = read().open
          .followedBy(read().done)
          .where((each) => each.note.id == into && each.words == words);
      final back = notes.byId(source.id);
      if (there.isEmpty || back == null) return;
      final current = await _current(there.last);
      if (current == null) return;
      final (holder, at) = current;
      final heldEnd = taskBlockOf(holder.body, at)?.details?.end ?? at.end;
      final heldLast = heldEnd >= holder.body.length;
      final takeFrom = heldLast && at.start > 0 ? at.start - 1 : at.start;
      final takeTo = heldLast ? heldEnd : heldEnd + 1;
      final carried = index.byId(there.last.id)!;
      final again = _stamp();
      _rewrite(holder, takeFrom, takeTo, '');
      // The note for tasks with no note goes again if this move made it and
      // nothing else came to it.
      if (target == null &&
          notes.byId(holder.id)?.body.trim() == TaskBoard.homeTitle) {
        notes.delete(holder.id);
      }
      final home = notes.byId(source.id)!;
      final put = cutFrom.clamp(0, home.body.length);
      _rewrite(home, put, put, cut);
      await reconcileNow();
      _carry(carried, noteId: source.id, from: again, words: words);
    }

    return (id: id, undo: undo);
  }

  /// Adds a task at the end of [noteId]'s text, or on the line starting at
  /// [at] in it, with an empty line between it and any text right below, or
  /// at the end of the note for tasks with no note, made on first use, with
  /// [time], or [day] with no hour,
  /// and [description] when given, the description as the lines indented
  /// under it. Returns the
  /// new task's id once the index holds it. Adds nothing to a note this
  /// person cannot change, and takes its line back out, or the note it made,
  /// when the index never takes the task in.
  Future<String?> add(
    String words, {
    String? noteId,
    int? at,
    TaskTime? time,
    DateTime? day,
    TaskRepeat? repeat,
    String description = '',
  }) async {
    final text = words.trim();
    if (text.isEmpty) return null;
    final from = _stamp();
    final target = noteId == null ? read().home : notes.byId(noteId);
    if (target != null && !canEdit(target)) return null;
    final String id;
    final String line;
    var put = 0;
    if (target == null) {
      line = '$uncheckedPrefix$text';
      id = notes.create(body: '${TaskBoard.homeTitle}\n$line').id;
    } else {
      final body = target.body;
      put = (at ?? body.length).clamp(0, body.length);
      if (at != null && put > 0 && body.codeUnitAt(put - 1) == 0x0A) {
        // Written from the end of the line above rather than at the start of
        // its own, so a blank line an open editor holds for typing at the
        // note's end stays below it.
        final next = body.indexOf('\n', put);
        final below = body.substring(put, next < 0 ? body.length : next);
        put--;
        line = '\n$uncheckedPrefix$text${below.trim().isEmpty ? '' : '\n'}';
      } else if (put < body.length) {
        line = '$uncheckedPrefix$text\n';
      } else {
        final glue = body.isEmpty || body.endsWith('\n') ? '' : '\n';
        line = '$glue$uncheckedPrefix$text';
      }
      _rewrite(target, put, put, line);
      id = target.id;
    }
    await reconcileNow();
    final added = [
      for (final item in read().open)
        if (item.note.id == id && item.entry.addedAt >= from) item,
    ];
    if (added.isEmpty) {
      final now = notes.byId(id);
      if (target == null) {
        notes.delete(id);
      } else if (now != null &&
          put + line.length <= now.body.length &&
          now.body.startsWith(line, put)) {
        _rewrite(now, put, put + line.length, '');
      }
      return null;
    }
    if (time != null) {
      setWhen(added.last, time, repeat: repeat);
    } else if (day != null) {
      setDay(added.last, day, repeat: repeat, keepRepeat: false);
    }
    if (description.trim().isNotEmpty) {
      await setDetails(added.last, description.trim());
    }
    return added.last.id;
  }

  /// Takes the empty line starting at [at] out of [noteId]: what an Undo of
  /// [add] at a line does with the one it kept above the text below. False
  /// when that line isn't empty or the note isn't this person's to change.
  bool removeEmptyLine(String noteId, int at) {
    final note = notes.byId(noteId);
    if (note == null || !canEdit(note)) return false;
    final body = note.body;
    if (at < 0 || at >= body.length || body.codeUnitAt(at) != 0x0A) {
      return false;
    }
    _rewrite(note, at, at + 1, '');
    return true;
  }

  /// Takes [item]'s line out of its note, and returns what puts it back
  /// where it was, in its old place in the list. A task in a note this
  /// person cannot change is only dismissed from Tasks.
  Future<Future<void> Function()?> remove(TaskItem item) async {
    final current = await _current(item);
    if (current == null) {
      final note = notes.byId(item.note.id);
      if (note == null || canEdit(note)) return null;
      _change(item, (e) => e.copyWith(dismissed: Stamped(true, _stamp())));
      return () async =>
          _change(item, (e) => e.copyWith(dismissed: Stamped(false, _stamp())));
    }
    final (note, line) = current;
    final last = line.end >= note.body.length;
    final start = last && line.start > 0 ? line.start - 1 : line.start;
    final end = last ? line.end : line.end + 1;
    final removed = note.body.substring(start, end);
    final before = index.byId(item.id)!;
    _rewrite(note, start, end, '');
    await reconcileNow();
    return () async {
      final now = notes.byId(note.id);
      if (now == null) return;
      final from = _stamp();
      final at = start.clamp(0, now.body.length);
      _rewrite(now, at, at, removed);
      await reconcileNow();
      for (final back in read().open) {
        if (back.note.id != note.id || back.entry.addedAt < from) continue;
        if (back.entry.words.v != before.words.v) continue;
        index.update(
          before.movedTo(
            id: back.id,
            anchor: back.entry.anchor,
            words: back.entry.words,
          ),
        );
        return;
      }
    };
  }

  /// Back in at the end of the list, without its dot. Returns its new place.
  int sendToEnd(TaskItem item) {
    _added.removeWhere((each) => each.id == item.id);
    final at = _stamp();
    _change(
      item,
      (entry) => entry.copyWith(
        enteredAt: at,
        touchedAt: at,
        dot: Stamped(false, at),
        doNow: Stamped(false, at),
      ),
    );
    return at;
  }

  /// Gives [item] a time, or with null takes it off the calendar, its day
  /// and all. A repeat stays with a time that moves, as a drag on the
  /// Calendar moves one date, and goes with a date taken away, since a
  /// repeat needs one.
  void setTime(TaskItem item, TaskTime? time) {
    final entry = index.byId(item.id);
    if (entry == null) return;
    setWhen(item, time, repeat: entry.repeat.v);
  }

  /// Gives [item] a time and how it repeats, as When saves them: [repeat]
  /// a rule, or null for one date. A null [time] takes it off the calendar,
  /// its day and its repeat too. The rule is written only when it changes,
  /// so a task that never repeated carries none.
  void setWhen(TaskItem item, TaskTime? time, {required TaskRepeat? repeat}) {
    final at = _stamp();
    _change(item, (entry) => entry.timedAt(time, repeat: repeat, at: at));
  }

  /// Puts [item] on [day] with no hour, so it shows in the day's All day,
  /// or with null takes it off the calendar as [setTime] does. A day keeps
  /// its repeat with [keepRepeat], unless [repeat] names another; with
  /// [keepRepeat] false it takes [repeat], null for one date.
  void setDay(
    TaskItem item,
    DateTime? day, {
    TaskRepeat? repeat,
    bool keepRepeat = true,
  }) {
    if (day == null) {
      setWhen(item, null, repeat: null);
      return;
    }
    final at = _stamp();
    _change(
      item,
      (entry) => entry.onDayAt(
        day,
        repeat: repeat ?? (keepRepeat ? entry.repeat.v : null),
        at: at,
      ),
    );
  }

  /// Takes [item]'s hour away and keeps it on its day, with its repeat.
  /// Changes nothing when it has no hour.
  void removeTime(TaskItem item) {
    final day = index.byId(item.id)?.time.v?.day;
    if (day != null) setDay(item, day);
  }

  /// Moves [item] to [day]: at its hour with its alert when it has one,
  /// else on the day with no hour. Its repeat stays.
  void moveToDay(TaskItem item, DateTime day) {
    final entry = index.byId(item.id);
    if (entry == null) return;
    switch (entry.time.v) {
      case final t?:
        setTime(item, TaskTime(dateOnlyOf(day), t.minute, alert: t.alert));
      case null:
        setDay(item, day);
    }
  }

  /// Where [item] is now, its time, day and repeat, for [restorePlace] to
  /// put back as an Undo. Null when the task is gone.
  TaskPlace? placeOf(TaskItem item) => switch (index.byId(item.id)) {
    final entry? => TaskPlace.of(entry),
    null => null,
  };

  /// Puts [item] back where [place] says it was, as an Undo of [setTime],
  /// [setWhen], [setDay], [removeTime], [moveToDay] or [skip]: timed, on a
  /// day with no hour, or with no date, on every device.
  void restorePlace(TaskItem item, TaskPlace place) {
    final at = _stamp();
    _change(item, (entry) => entry.placedBackAt(place, at));
  }

  /// Gives the open task [words] in the note [noteId] [time], repeating
  /// never: what Kapy AI does for a task it has just written. False when
  /// the note holds no such task.
  Future<bool> timeTaskIn(String noteId, String words, TaskTime time) async {
    await reconcileNow();
    final item = read().open
        .where((item) => item.note.id == noteId && item.words == words)
        .lastOrNull;
    if (item == null) return false;
    setWhen(item, time, repeat: null);
    return true;
  }

  /// Puts the open task [words] in the note [noteId] on [day] with no hour,
  /// repeating never: what Kapy AI does for a task it has just written with
  /// a day alone. False when the note holds no such task.
  Future<bool> dayTaskIn(String noteId, String words, DateTime day) async {
    await reconcileNow();
    final item = read().open
        .where((item) => item.note.id == noteId && item.words == words)
        .lastOrNull;
    if (item == null) return false;
    setDay(item, day, keepRepeat: false);
    return true;
  }

  /// Puts the open tasks of the note [noteId], in the order its lines hold
  /// them, on [days] with no hour, one for one, repeating never: what Add to
  /// my to-dos does for the note it has just written. A null day leaves its
  /// task without one. Answers how many went on a day.
  Future<int> dayTasksInOrder(String noteId, List<DateTime?> days) async {
    if (days.every((day) => day == null)) return 0;
    await reconcileNow();
    final items = read().open.where((item) => item.note.id == noteId).toList()
      ..sort((a, b) => a.line.start.compareTo(b.line.start));
    var placed = 0;
    for (final (i, item) in items.take(days.length).indexed) {
      final day = days[i];
      if (day == null) continue;
      setDay(item, day, keepRepeat: false);
      placed++;
    }
    return placed;
  }

  /// Chosen: a dot, so it waits in Up next or is your choice so far.
  void dot(TaskItem item) {
    _added.removeWhere((each) => each.id == item.id);
    final at = _stamp();
    _change(
      item,
      (entry) => entry.copyWith(dot: Stamped(true, at), touchedAt: at),
    );
  }

  /// The end of a pass: [item] is Do now, with its dot. Any other task left
  /// as Do now, in whichever note, is cleared, whatever the view shows.
  void doNow(TaskItem item) {
    _added.removeWhere((each) => each.id == item.id);
    final at = _stamp();
    for (final other in read().open) {
      if (other.entry.doNow.v && other.id != item.id) {
        _change(other, (entry) => entry.copyWith(doNow: Stamped(false, at)));
      }
    }
    _change(
      item,
      (entry) => entry.copyWith(
        dot: Stamped(true, at),
        doNow: Stamped(true, at),
        touchedAt: at,
      ),
    );
  }

  /// Clear pick: the dot goes, and the task stays where it is on
  /// the list. A Do now another device left on it goes too, or it would come
  /// back the moment the newer Do now was done.
  void takeOutOfUpNext(TaskItem item) {
    final at = _stamp();
    _change(
      item,
      (entry) => entry.copyWith(
        dot: Stamped(false, at),
        doNow: Stamped(false, at),
        touchedAt: at,
      ),
    );
  }

  /// Every dot and Do now cleared, for a fresh round.
  void clearPicks(Iterable<TaskItem> open) {
    final at = _stamp();
    for (final item in open) {
      if (!item.dotted && !item.doNow) continue;
      _change(
        item,
        (entry) =>
            entry.copyWith(dot: Stamped(false, at), doNow: Stamped(false, at)),
      );
    }
  }

  /// Still wanted: it stops asking for another [TaskBoard.staleAfter].
  void keep(TaskItem item) =>
      _change(item, (entry) => entry.copyWith(touchedAt: _stamp()));

  // Where the pair has got to, held in memory like main's question position:
  // nothing here is stored or synced. See [TaskChoice].
  TaskItem? _seenUpTo;
  int? _since;
  String? _justDone;
  DateTime? _keptGoing;

  int _listEnd() => read().open.fold(
    0,
    (end, item) => item.entry.position > end ? item.entry.position : end,
  );

  /// The task just finished, while the pair asks about tasks that joined
  /// since you chose.
  TaskItem? get justDone =>
      _since == null || _justDone == null ? null : read().byId(_justDone!);

  /// Today under [noteId] as Tasks shows it.
  /// Whether a task's note waits for a later day: such a task is off
  /// today's list, the pair and Up next. Set by the page from its days.
  bool Function(TaskItem item)? waits;

  /// Today's open tasks, in list order, without those that wait for a day.
  List<TaskItem> openIn(String? noteId) => [
    for (final item in read().openIn(noteId))
      if (!(waits?.call(item) ?? false)) item,
  ];

  TaskChoice choiceIn(String? noteId) {
    final board = read();
    final at = now();
    final today = DateTime(at.year, at.month, at.day);
    return TaskChoice.read(
      openIn(noteId),
      seenUpTo: _seenUpTo,
      since: _since,
      evening:
          at.hour >= 18 &&
          _keptGoing != today &&
          board.doneSince(today, noteId: noteId) > 0,
    );
  }

  /// Forgets where the pair had got to, as when the filter changes, and
  /// what a task started out of turn set aside.
  void forgetPair() {
    _seenUpTo = null;
    _since = null;
    _justDone = null;
    _aside = null;
    _resumed = null;
  }

  /// ← or a click on the left card: your choice so far stays.
  void keepChoice(PairStage pair) {
    if (!pair.chosen) dot(pair.left);
    _seenUpTo = pair.right;
    if (pair.pairsLeft == 0) return startWith(pair.left);
    notifyListeners();
  }

  /// → or a click on the right card: it becomes your choice so far, and the
  /// old choice waits at the top of Up next.
  void takeNext(PairStage pair) {
    if (!pair.chosen) dot(pair.left);
    dot(pair.right);
    _seenUpTo = pair.right;
    if (pair.pairsLeft == 0) return startWith(pair.right);
    notifyListeners();
  }

  /// Stop choosing and start your pick so far: it becomes Do now, earlier
  /// picks stay in Up next, and the tasks not yet shown stay on the list.
  void startWith(TaskItem item) {
    forgetPair();
    // A burst of tasks picked up together, or another device's clock, can
    // stamp the list ahead of now, and nothing already on it is new.
    library.chosenOver = (id: item.id, end: _listEnd());
    doNow(item);
  }

  /// Done on Do now. The pair comes back only for tasks that joined the list
  /// since you chose; with none, the first task in Up next is Do now. When
  /// the tick can't be written, nothing moves on.
  Future<void> finish(TaskItem item, {String? noteId}) async {
    final aside = _aside?.id == item.id ? _aside : null;
    if (aside != null) {
      _aside = null;
      if (!await setDone(item, done: true)) {
        _aside = aside;
        return;
      }
      return _resume(aside);
    }
    final resumed = _resumed?.id == item.id ? _resumed : null;
    final began =
        resumed?.began ?? (item.entry.doNow.v ? item.entry.doNow.at : _stamp());
    final chosen = library.chosenOver;
    final listEnd = chosen?.id == item.id ? chosen!.end : 0;
    if (!await setDone(item, done: true)) return;
    _seenUpTo = null;
    _since = began > listEnd ? began : listEnd;
    _justDone = item.id;
    _settle(noteId);
  }

  /// Not finished: Do now goes to the end of the list, and the first task in
  /// Up next takes its place without asking.
  void notFinished(TaskItem item, {String? noteId}) {
    final aside = _aside?.id == item.id ? _aside : null;
    if (aside != null) {
      _aside = null;
      sendToEnd(item);
      return _resume(aside);
    }
    _seenUpTo = null;
    final listEnd = _listEnd();
    final sent = sendToEnd(item);
    _since = sent > listEnd ? sent : listEnd;
    _justDone = null;
    _settle(noteId);
  }

  /// Choose again: every choice cleared, from the first pair.
  void chooseAgain({String? noteId}) {
    forgetPair();
    clearPicks(openIn(noteId));
    notifyListeners();
  }

  /// Keep going, in the evening: the first pair comes back for today.
  void keepGoing() {
    final at = now();
    _keptGoing = DateTime(at.year, at.month, at.day);
    forgetPair();
    notifyListeners();
  }

  /// Do now, out of turn: from a row, its menu, Just added, the add row or
  /// Find a task. Whatever was Do now, or the round of choosing under way,
  /// is set aside, and comes back once this task is finished, not
  /// finished, ticked, removed or put on a later day.
  void makeDoNow(TaskItem item) {
    final entry = index.byId(item.id);
    if (entry == null || item.doNow) return;
    final aside = _aside;
    if (aside == null) {
      final current = read().open.where((each) => each.doNow).firstOrNull;
      _aside = _Aside(
        id: item.id,
        hadDot: entry.dot.v,
        seenUpTo: _seenUpTo,
        since: _since,
        justDone: _justDone,
        doNow: current?.id,
        began: current == null
            ? null
            : _resumed?.id == current.id
            ? _resumed!.began
            : current.entry.doNow.at,
        chosen: library.chosenOver,
      );
    } else {
      // One started out of turn over another: the first waits in Up next,
      // as any Do now does, and the same round waits for both.
      aside
        ..id = item.id
        ..hadDot = entry.dot.v;
    }
    library.chosenOver = (id: item.id, end: _listEnd());
    doNow(item);
  }

  /// What a task started out of turn set aside, while it is Do now.
  _Aside? _aside;

  /// The task that was Do now before one started out of turn, back as Do
  /// now, with when it first began, so its Done asks about the same tasks.
  ({String id, int began})? _resumed;

  /// Brings back what [_aside] holds once its task is no longer Do now
  /// today: ticked, removed, or put on a later day. A task that took Do now
  /// under a new id, as new first words give it, is still the same one.
  void _checkAside() {
    final aside = _aside;
    if (aside == null || !library.isLoaded) return;
    final doing = read().open
        .where((each) => each.doNow && !(waits?.call(each) ?? false))
        .firstOrNull;
    if (doing != null) {
      if (doing.id != aside.id && doing.id != aside.doNow) aside.id = doing.id;
      return;
    }
    _aside = null;
    _resume(aside);
  }

  /// The round of choosing, or the Do now, that [aside] set aside, back
  /// where it was.
  void _resume(_Aside aside) {
    _seenUpTo = aside.seenUpTo;
    _since = aside.since;
    _justDone = aside.justDone;
    final left = read().byId(aside.id);
    if (left != null && !left.line.done && left.doNow) {
      final at = _stamp();
      _change(
        left,
        (e) => e.copyWith(
          dot: Stamped(aside.hadDot, at),
          doNow: Stamped(false, at),
        ),
      );
    }
    final back = aside.doNow == null ? null : read().byId(aside.doNow!);
    final free = !read().open.any((each) => each.doNow);
    if (back != null &&
        free &&
        !back.line.done &&
        !(waits?.call(back) ?? false)) {
      doNow(back);
      library.chosenOver = aside.chosen;
      if (aside.began case final began?) {
        _resumed = (id: back.id, began: began);
      }
    }
    notifyListeners();
  }

  // What was just added from Tasks, newest first, held in memory like the
  // pair's place: nothing here is stored or synced.
  final List<({String id, DateTime day})> _added = [];

  /// How many tasks Just added holds at most.
  static const int justAddedMost = 3;

  /// [id] was just added from Tasks' add row: it heads Just added, and the
  /// oldest there beyond [justAddedMost] takes its place on the list again.
  void noteAdded(String id) {
    final at = now();
    _added
      ..removeWhere((each) => each.id == id)
      ..insert(0, (id: id, day: DateTime(at.year, at.month, at.day)));
    if (_added.length > justAddedMost) {
      _added.removeRange(justAddedMost, _added.length);
    }
    notifyListeners();
  }

  /// The tasks just added that Today under [noteId] shows as such, newest
  /// first. One leaves for good once it is picked, Do now, done, on a later
  /// day or sent to the end, and all leave when the day does.
  List<TaskItem> justAddedIn(String? noteId) {
    final at = now();
    final today = DateTime(at.year, at.month, at.day);
    final board = read();
    _added.removeWhere((each) {
      final item = board.byId(each.id);
      return each.day != today ||
          item == null ||
          item.line.done ||
          item.dotted ||
          item.doNow ||
          (waits?.call(item) ?? false);
    });
    final open = {for (final item in openIn(noteId)) item.id: item};
    return [for (final each in _added) ?open[each.id]];
  }

  /// Move to the end, from a row's menu.
  void moveToEnd(TaskItem item) => sendToEnd(item);

  /// With nothing chosen any more, a new round starts at the first pair;
  /// with only your last pick left to do, it is Do now.
  void _settle(String? noteId) {
    final open = openIn(noteId);
    if (!open.any((item) => item.dotted || item.doNow)) {
      forgetPair();
      notifyListeners();
      return;
    }
    if (choiceIn(noteId).stage case DoNowStage(:final item) when !item.doNow) {
      startWith(item);
      return;
    }
    notifyListeners();
  }
}

/// What starting a task out of turn set aside: the round of choosing where
/// it had got to, and the task that was Do now with when it began.
class _Aside {
  _Aside({
    required this.id,
    required this.hadDot,
    required this.seenUpTo,
    required this.since,
    required this.justDone,
    required this.doNow,
    required this.began,
    required this.chosen,
  });

  /// The task started out of turn, and whether it was picked before.
  String id;
  bool hadDot;
  final TaskItem? seenUpTo;
  final int? since;
  final String? justDone;
  final String? doNow;
  final int? began;
  final ({String id, int end})? chosen;
}

/// What a repeating task's tick did, for its toast and its Undo.
@immutable
class RepeatTick {
  const RepeatTick({required this.before, required this.day, this.next});

  /// The task as it was.
  final TaskEntry before;

  /// The day the tick counts for.
  final DateTime day;

  /// The date it moved to; null when that was the last one.
  final DateTime? next;
}
