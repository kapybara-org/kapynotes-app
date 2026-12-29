import '../data/note_attachment.dart';
import '../data/note_format.dart';
import '../data/task_lines.dart';

/// [body] with [ref] on a line of its own under the title, its first line,
/// and [existing] moved along to make room: where a meeting's note shows
/// what the meeting came to, above what the person wrote. The next part of
/// a meeting recorded in parts goes under the part before.
///
/// A note that already holds [ref]'s meeting is left as it is.
({
  String body,
  List<NoteAttachmentRef> attachments,
  List<NoteFormatRange> formats,
})
placeMeetingInBody({
  required String body,
  required List<NoteAttachmentRef> existing,
  required NoteMeetingRef ref,
  List<NoteFormatRange> formats = const [],
}) {
  if (existing.any((held) => held.hash == ref.hash)) {
    return (body: body, attachments: existing, formats: formats);
  }
  final parts = existing.whereType<NoteMeetingRef>();
  final after = parts.isEmpty
      ? 0
      : parts.map((part) => part.offset).reduce((a, b) => a > b ? a : b);
  final end = body.indexOf('\n', after);
  final String next;
  final int at;
  final String inserted;
  if (end < 0) {
    at = body.length;
    inserted = '\n${NoteAttachmentRef.placeholder}\n';
  } else {
    at = end + 1;
    inserted = '${NoteAttachmentRef.placeholder}\n';
  }
  next = body.substring(0, at) + inserted + body.substring(at);
  final offset = at + inserted.indexOf(NoteAttachmentRef.placeholder);
  return (
    body: next,
    attachments: [
      for (final held in existing)
        if (held.offset < at)
          held
        else
          held.copyWith(offset: held.offset + inserted.length),
      ref.copyWith(offset: offset),
    ]..sort((a, b) => a.offset.compareTo(b.offset)),
    formats: [
      for (final range in formats)
        if (range.end <= at)
          range
        else
          NoteFormatRange(
            start: range.start >= at
                ? range.start + inserted.length
                : range.start,
            end: range.end + inserted.length,
            format: range.format,
          ),
    ],
  );
}

/// A meeting to-do as its checkbox line holds it, on one line: its words,
/// after the name of whoever said they'd do it when that isn't the person
/// recording, "Arjun: Send the contract".
String meetingTodoWords(MeetingTodo todo) {
  String line(String text) => text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final words = line(todo.t);
  final who = line(todo.who ?? '');
  if (who.isEmpty || who.toLowerCase() == 'you') return words;
  return '$who: $words';
}

/// Where the next of a meeting's to-dos goes in [body] as a line of its own:
/// on the line under the meeting at [offset], after the checkbox lines right
/// under it, so they read in the order they were added. Past an empty line
/// only the meeting's own to-dos, in [ours] words, count: a list the person
/// wrote further down is theirs, and so is any other text.
int meetingTodoAt(String body, int offset, {Set<String> ours = const {}}) {
  final end = body.indexOf('\n', offset);
  if (end < 0) return body.length;
  var at = end + 1;
  final tasks = {
    for (final line in taskLines(body))
      line.start: body.substring(line.textStart, line.end).trim(),
  };
  var gap = false;
  for (var line = at; line < body.length;) {
    final next = body.indexOf('\n', line);
    final lineEnd = next < 0 ? body.length : next;
    final words = tasks[line];
    if (words != null && (!gap || ours.contains(words))) {
      at = next < 0 ? body.length : next + 1;
      gap = false;
    } else if (words == null && body.substring(line, lineEnd).trim().isEmpty) {
      gap = true;
    } else {
      break;
    }
    if (next < 0) break;
    line = next + 1;
  }
  return at;
}

/// Which of [ref]'s to-dos were added to Tasks and are there no more: not
/// lines of their own in the note ([apart]), and their task gone, as
/// [exists] says. The block offers them again.
Set<int> meetingTodosGone(
  NoteMeetingRef ref,
  Set<int> apart, {
  bool Function(String task)? exists,
}) {
  if (exists == null) return const {};
  final todos = ref.outline?.todos ?? const <MeetingTodo>[];
  return {
    for (var i = 0; i < todos.length; i++)
      if (todos[i].task case final task?
          when !apart.contains(i) && !exists(task))
        i,
  };
}

/// Which of [ref]'s to-dos are lines of their own in [body]: added to
/// Tasks, with a checkbox line there in their words, or holding their task
/// once its words were changed, as [holds] says.
Set<int> meetingTodosApart(
  NoteMeetingRef ref,
  String body, {
  bool Function(String task)? holds,
}) {
  final todos = ref.outline?.todos ?? const <MeetingTodo>[];
  if (todos.every((todo) => todo.task == null)) return const {};
  final lines = {
    for (final line in taskLines(body))
      body.substring(line.textStart, line.end).trim(),
  };
  return {
    for (var i = 0; i < todos.length; i++)
      if (todos[i].task case final task?
          when lines.contains(meetingTodoWords(todos[i])) ||
              (holds?.call(task) ?? false))
        i,
  };
}
