import '../data/task_index.dart';
import '../data/task_repeat.dart';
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
    this.rule,
    this.repeat,
    this.remind,
    this.aside,
    this.important = false,
    this.details = const [],
    this.files = const [],
    this.section,
  });

  final String text;
  final bool done;

  /// 0 for a task of its own, 1 for a subtask, and so on.
  final int depth;

  /// The due day, local midnight, and the minute of it when it has a time.
  final DateTime? due;
  final int? dueMinute;

  /// How it repeats, when Kapy Notes can follow the app's rule: the task
  /// repeats from [due].
  final TaskRepeat? rule;

  /// How it repeats in the app's own words, kept after the task when there's
  /// no [rule].
  final String? repeat;

  /// Whether the app reminds at [dueMinute]; null when the app doesn't say,
  /// and then a time still to come reminds, as When sets one.
  final bool? remind;

  /// Words kept after the task whatever else it has, such as a deadline.
  final String? aside;

  /// Starred or marked important in the app: its words are bold.
  final bool important;

  /// Lines that belong under the task: its description and comments.
  final List<String> details;

  /// Pictures and files kept with the task, under it.
  final List<ImportedFile> files;

  /// The section of the list it sits in, if the app has sections.
  final String? section;
}

/// The minute an open task with only a day is given: 9:00, as Kapy AI gives
/// a task it was told a day for, without a reminder, since the other app
/// had none.
const int importedTaskMinute = 9 * 60;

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

/// What one task's line says after its box, and its time when it is open
/// and has a date: that day at its minute, or at [importedTaskMinute], with
/// its repeat. A finished task, or one with no date, keeps its date, time
/// and repeat in its words instead. [inWords] says the repeat stayed as
/// words on an open task.
({String words, ImportedTaskTime? time, bool inWords}) importedTaskLine(
  ImportedTask task,
  DateTime now,
) {
  final text = task.text.replaceAll(RegExp(r'\s+'), ' ').trim();
  final due = task.due;
  final repeatWords = task.repeat?.trim() ?? '';
  final aside = task.aside?.trim() ?? '';
  if (!task.done && due != null) {
    final day = DateTime(due.year, due.month, due.day);
    final minute = task.dueMinute ?? importedTaskMinute;
    final ahead = DateTime(
      day.year,
      day.month,
      day.day,
      minute ~/ 60,
      minute % 60,
    ).isAfter(now);
    final rule = task.rule;
    final inWords = rule == null && repeatWords.isNotEmpty;
    final words = [
      text,
      if (inWords) repeatWords,
      if (aside.isNotEmpty) aside,
    ].join(' · ');
    return (
      words: words,
      time: ImportedTaskTime(
        words,
        TaskTime(
          day,
          minute,
          alert: task.dueMinute != null && (task.remind ?? ahead),
        ),
        repeat: rule,
        dayOnly: task.dueMinute == null,
      ),
      inWords: inWords,
    );
  }
  final minute = task.dueMinute;
  final words = [
    text,
    if (due != null) importDayLabel(due, now),
    if (due != null && minute != null)
      '${_two(minute ~/ 60)}:${_two(minute % 60)}',
    if (!task.done && repeatWords.isNotEmpty) repeatWords,
    if (aside.isNotEmpty) aside,
  ].join(' · ');
  return (
    words: words,
    time: null,
    inWords: !task.done && repeatWords.isNotEmpty,
  );
}

/// One list's tasks as one note named for the list. An open task with a
/// date gets that date as its own time once the note is written (see
/// [ImportedNote.times]), so Tasks shows it then, repeating where the app's
/// rule can be followed; a finished one keeps its date in its words.
ImportedNote taskListNote({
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
  final b = ContentBuilder(list);
  if (description != null && description.trim().isNotEmpty) {
    b.line();
    b.write(description.trim());
  }
  final times = <ImportedTaskTime>[];
  final formerKeys = <String>{};
  DateTime? rootDue;
  var inWords = 0;
  String? section;
  for (final task in tasks) {
    if (task.depth == 0) rootDue = task.due;
    if (rootDue case final due?) {
      formerKeys.add(
        '$key:day:${due.year}-${_two(due.month)}-${_two(due.day)}',
      );
    }
    if (task.section != section) {
      section = task.section;
      if (section != null) b.heading(section, 2);
    }
    final line = importedTaskLine(task, now);
    if (line.time case final time?) times.add(time);
    if (line.inWords) inWords++;
    b.task(done: task.done, depth: task.depth);
    final text = task.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (task.important && line.words.startsWith(text) && text.isNotEmpty) {
      b.write(text, bold: true);
      b.write(line.words.substring(text.length));
    } else {
      b.write(line.words);
    }
    for (final detail in task.details) {
      for (final words in detail.split('\n')) {
        if (words.trim().isEmpty) continue;
        b.indent(task.depth + 1);
        b.write(words.trim());
      }
    }
    for (final file in task.files) {
      b.file(file, depth: task.depth + 1);
    }
  }
  return ImportedNote(
    key: key,
    content: b.build(),
    createdAt: createdAt,
    updatedAt: updatedAt,
    folder: folder,
    tags: tags,
    tasks: b.tasks,
    times: times,
    repeatsInWords: inWords,
    formerKeys: formerKeys.toList(),
  );
}
