import '../data/stamped.dart';
import '../data/task_index.dart';
import '../data/task_library.dart';
import '../data/task_lines.dart';
import 'import_model.dart';

/// Gives the open tasks of the notes an import just wrote their times: each
/// note's [ImportedNote.times] go, in order, to the open task lines whose
/// words they name, through the same records When writes. Answers how many
/// tasks got one. A task its time can't find (its line was changed or gone
/// before this ran) keeps none.
Future<int> timeImportedTasks(
  TaskLibrary library,
  Map<String, List<ImportedTaskTime>> byNote, {
  DateTime Function()? now,
}) async {
  if (byNote.values.every((times) => times.isEmpty)) return 0;
  await library.reconcileNow();
  final index = library.index;
  final at = (now ?? DateTime.now)().millisecondsSinceEpoch;
  var timed = 0;
  index.hold();
  try {
    final entries = <String, List<TaskEntry>>{};
    for (final entry in index.entries) {
      if (byNote.containsKey(entry.noteId)) {
        entries.putIfAbsent(entry.noteId, () => []).add(entry);
      }
    }
    for (final MapEntry(key: noteId, value: times) in byNote.entries) {
      final doc = library.docs.get(noteId)?.doc;
      if (doc == null || times.isEmpty) continue;
      final text = doc.text;
      final lines = taskLines(text);
      final byLine = <int, TaskEntry>{};
      for (final entry in entries[noteId] ?? const <TaskEntry>[]) {
        final i = taskLineIndex(doc, lines, entry.anchor);
        if (i >= 0) byLine[i] = entry;
      }
      var next = 0;
      for (var i = 0; i < lines.length && next < times.length; i++) {
        final line = lines[i];
        if (line.done) continue;
        final words = text.substring(line.textStart, line.end).trim();
        final time = times[next];
        if (words != time.words.trim()) continue;
        next++;
        final entry = byLine[i];
        if (entry == null) continue;
        index.update(
          entry.copyWith(
            time: Stamped(time.time, at),
            repeat: time.repeat == null ? null : Stamped(time.repeat, at),
            touchedAt: at,
          ),
        );
        timed++;
      }
    }
  } finally {
    index.release();
  }
  return timed;
}
