import 'content_builder.dart';
import 'import_model.dart';

/// One task as a task app keeps it.
class ImportedTask {
  const ImportedTask({
    required this.text,
    this.done = false,
    this.depth = 0,
    this.due,
    this.dueMinute,
    this.repeat,
    this.details = const [],
    this.section,
  });

  final String text;
  final bool done;

  /// 0 for a task of its own, 1 for a subtask, and so on.
  final int depth;

  /// The due day, local midnight, and the minute of it when it has a time.
  final DateTime? due;
  final int? dueMinute;

  /// How it repeats, in the app's own words, kept after the task.
  final String? repeat;

  /// Lines that belong under the task: its description and comments.
  final List<String> details;

  /// The section of the list it sits in, if the app has sections.
  final String? section;
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// "Fri 5 Dec", with the year when it isn't [now]'s.
String importDayLabel(DateTime day, DateTime now) {
  final base =
      '${_weekdays[day.weekday - 1]} ${day.day} ${_months[day.month - 1]}';
  return day.year == now.year ? base : '$base ${day.year}';
}

String _two(int n) => n.toString().padLeft(2, '0');

String _dayKey(DateTime d) => '${d.year}-${_two(d.month)}-${_two(d.day)}';

/// One list's tasks as notes. Undated tasks stay in a note named for the
/// list; dated ones go in a note per day, such as "Errands · Fri 5 Dec",
/// given that day so Tasks shows them then. A subtask goes where its top
/// task goes, and a task with a time keeps it in its words.
List<ImportedNote> taskListNotes({
  required String key,
  required String list,
  required List<String> folder,
  required List<ImportedTask> tasks,
  required DateTime createdAt,
  required DateTime updatedAt,
  required DateTime now,
  String? description,
  List<String> tags = const [],
}) {
  final undated = <ImportedTask>[];
  final byDay = <String, (DateTime, List<ImportedTask>)>{};
  DateTime? rootDue;
  for (final task in tasks) {
    if (task.depth == 0) rootDue = task.due;
    final due = rootDue;
    if (due == null) {
      undated.add(task);
    } else {
      byDay
          .putIfAbsent(_dayKey(due), () => (due, <ImportedTask>[]))
          .$2
          .add(task);
    }
  }

  ImportedNote note(
    String noteKey,
    String title,
    List<ImportedTask> group, {
    DateTime? day,
    String? intro,
  }) {
    final b = ContentBuilder(title);
    if (intro != null && intro.trim().isNotEmpty) {
      b.line();
      b.write(intro.trim());
    }
    String? section;
    for (final task in group) {
      if (task.section != section) {
        section = task.section;
        if (section != null) b.heading(section, 2);
      }
      b.task(done: task.done, depth: task.depth);
      final extras = [
        if (task.due != null && task.dueMinute != null && task.depth > 0)
          importDayLabel(task.due!, now),
        if (task.dueMinute != null)
          '${_two(task.dueMinute! ~/ 60)}:${_two(task.dueMinute! % 60)}',
        if (task.repeat != null && task.repeat!.trim().isNotEmpty)
          task.repeat!.trim(),
      ];
      b.write([task.text.trim(), ...extras].join(' · '));
      for (final detail in task.details) {
        for (final line in detail.split('\n')) {
          if (line.trim().isEmpty) continue;
          b.indent(task.depth + 1);
          b.write(line.trim());
        }
      }
    }
    return ImportedNote(
      key: noteKey,
      content: b.build(),
      createdAt: createdAt,
      updatedAt: updatedAt,
      folder: folder,
      tags: tags,
      day: day,
      tasks: b.tasks,
    );
  }

  final days = byDay.values.toList()..sort((a, b) => a.$1.compareTo(b.$1));
  return [
    if (undated.isNotEmpty || days.isEmpty)
      note(key, list, undated, intro: description),
    for (final (day, group) in days)
      note(
        '$key:day:${_dayKey(day)}',
        '$list · ${importDayLabel(day, now)}',
        group,
        day: day,
      ),
  ];
}
