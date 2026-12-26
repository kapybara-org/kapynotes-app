import '../../data/task_repeat.dart';
import '../import_model.dart';
import '../task_lists.dart';
import '../todo_graph.dart';

/// One step of a To Do task: a small task under it.
class TodoStep {
  const TodoStep(this.name, {this.done = false});

  final String name;
  final bool done;
}

/// One To Do task, however it was read. Days and times are on this
/// device's clock already.
class TodoTask {
  const TodoTask({
    required this.title,
    this.done = false,
    this.important = false,
    this.notes = '',
    this.due,
    this.reminder,
    this.rule,
    this.repeat,
    this.created,
    this.modified,
    this.completed,
    this.categories = const [],
    this.steps = const [],
    this.files = const [],
  });

  final String title;
  final bool done;
  final bool important;

  /// The task's own notes, as plain text.
  final String notes;

  /// The day it's due, local midnight.
  final DateTime? due;

  /// When it reminds, on this device's clock; null when it doesn't.
  final DateTime? reminder;

  /// How it repeats, when Kapy Notes can follow To Do's rule; otherwise
  /// [repeat] says how in words.
  final TaskRepeat? rule;
  final String? repeat;
  final DateTime? created;
  final DateTime? modified;
  final DateTime? completed;
  final List<String> categories;
  final List<TodoStep> steps;
  final List<ImportedFile> files;
}

enum TodoListKind {
  /// To Do's own Tasks list.
  tasks,

  /// Flagged email: emails flagged in Outlook, which stay there.
  flaggedEmail,

  /// A list the person made.
  made,
}

/// One To Do list with its tasks, in the order To Do gave them.
class TodoList {
  const TodoList({
    required this.id,
    required this.name,
    this.kind = TodoListKind.made,
    this.tasks = const [],
    this.flagged = 0,
  });

  final String id;
  final String name;
  final TodoListKind kind;
  final List<TodoTask> tasks;

  /// For [TodoListKind.flaggedEmail], how many emails it holds: they stay in
  /// Outlook, so only their number is read, and [tasks] stays empty.
  final int flagged;
}

/// Reads To Do's lists, one way or another: signed in to Microsoft now, and
/// later perhaps from the file Microsoft's own export saves.
abstract class TodoReader {
  /// Every list, with every task. [progress] hears how many lists are read,
  /// out of how many.
  Future<List<TodoList>> lists({void Function(int done, int total)? progress});

  /// Lets go of whatever reading needed, a sign-in included: nothing more
  /// can be read after, the import's files included.
  Future<void> close();
}

/// How the To Do import gets a [TodoReader].
abstract class TodoConnection {
  /// Signs in, or opens what's to be read. Throws [ImportCancelled],
  /// [ImportNotAllowed], [ImportUnreachable] or [ImportSignInFailed].
  Future<TodoReader> open();

  /// Stops [open] waiting, which then throws [ImportCancelled].
  Future<void> cancel();
}

/// Reads Microsoft To Do. Each list becomes a note in From Microsoft To Do,
/// its tasks in To Do's order with the finished ones last, each with its
/// steps under it, its notes, files, due date, reminder and repeat, and
/// bold when it's important. Lists are picked before the import, and the
/// finished tasks come only when asked for. Flagged emails stay in Outlook.
class MicrosoftTodoSource extends ImportDirectSource {
  const MicrosoftTodoSource(this.connection, {this.now});

  /// Signing in to Microsoft, as this build does.
  factory MicrosoftTodoSource.signingIn({DateTime Function()? now}) =>
      MicrosoftTodoSource(GraphTodoConnection(), now: now);

  /// Whether this build can sign in to Microsoft at all.
  static bool get offered => GraphTodoConnection.configured;

  final TodoConnection connection;
  final DateTime Function()? now;

  @override
  ImportApp get app => ImportApp.microsoftTodo;

  @override
  Future<void> stopReading() => connection.cancel();

  @override
  Future<ImportRead> readHere({
    void Function(int done, int total)? progress,
  }) async {
    final reader = await connection.open();
    final List<TodoList> lists;
    try {
      lists = await reader.lists(progress: progress);
    } on Object {
      await reader.close();
      rethrow;
    }
    final moment = (now ?? DateTime.now)();
    final kept =
        [
          for (final list in lists)
            if (list.kind != TodoListKind.flaggedEmail) list,
        ]..sort(
          (a, b) => (a.kind == TodoListKind.tasks ? 0 : 1).compareTo(
            b.kind == TodoListKind.tasks ? 0 : 1,
          ),
        );
    final byKey = {for (final list in kept) list.id: list};
    List<ImportedNote> pick(Set<String> keys, {required bool finished}) => [
      for (final list in kept)
        if (keys.contains(list.id))
          ?todoListNote(list, finished: finished, now: moment),
    ];
    // Counted as the note counts them: each task and its steps.
    int lines(Iterable<TodoTask> tasks) => tasks.fold(
      0,
      (sum, t) =>
          sum + 1 + t.steps.where((s) => s.name.trim().isNotEmpty).length,
    );
    final groups = [
      for (final list in kept)
        ImportGroup(
          key: list.id,
          name: list.name,
          open: lines(list.tasks.where((t) => !t.done)),
          finished: lines(list.tasks.where((t) => t.done)),
        ),
    ];
    return ImportRead(
      app: app,
      notes: pick(byKey.keys.toSet(), finished: false),
      groups: groups,
      pick: pick,
      skipped: [
        for (final list in lists)
          if (list.kind == TodoListKind.flaggedEmail)
            for (var i = 0; i < list.flagged; i++)
              const ImportSkip(ImportSkipReason.flaggedEmail),
      ],
      cleanUp: reader.close,
    );
  }
}

/// [list] as a note, with its finished tasks or without; null when that
/// leaves it no tasks.
ImportedNote? todoListNote(
  TodoList list, {
  required bool finished,
  required DateTime now,
}) {
  final open = list.tasks.where((t) => !t.done);
  final done = finished ? list.tasks.where((t) => t.done) : const <TodoTask>[];
  final chosen = [...open, ...done];
  if (chosen.isEmpty) return null;
  final tasks = <ImportedTask>[];
  final tags = <String>[];
  final moments = <DateTime>[];
  for (final task in chosen) {
    tasks.add(_task(task, now));
    for (final step in task.steps) {
      if (step.name.trim().isEmpty) continue;
      tasks.add(ImportedTask(text: step.name, done: step.done, depth: 1));
    }
    for (final tag in task.categories) {
      final clean = tag.trim();
      if (clean.isEmpty) continue;
      if (!tags.any((t) => t.toLowerCase() == clean.toLowerCase())) {
        tags.add(clean);
      }
    }
    moments.addAll([?task.created, ?task.modified, ?task.completed]);
  }
  moments.sort();
  final name = list.name.trim().isEmpty ? 'Tasks' : list.name.trim();
  return taskListNote(
    key: 'microsoft-todo:${list.id}',
    list: name,
    folder: const [],
    tasks: tasks,
    createdAt: moments.firstOrNull ?? now,
    updatedAt: moments.lastOrNull ?? now,
    now: now,
    tags: tags,
  );
}

DateTime _day(DateTime at) => DateTime(at.year, at.month, at.day);

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// A To Do task as an import's task. Its reminder is its time, on the day
/// it's due, or on its own day with the due date kept in words when the two
/// differ; with no reminder it has only its day.
ImportedTask _task(TodoTask task, DateTime now) {
  final reminder = task.reminder;
  var due = task.due;
  int? minute;
  String? aside;
  if (reminder != null) {
    if (due != null && !_sameDay(due, reminder)) {
      aside = 'due ${importDayLabel(due, now)}';
    }
    due = _day(reminder);
    minute = reminder.hour * 60 + reminder.minute;
  }
  return ImportedTask(
    text: task.title,
    done: task.done,
    due: due,
    dueMinute: minute,
    rule: aside == null ? task.rule : null,
    repeat: task.rule != null && aside == null ? null : task.repeat,
    remind: reminder != null,
    aside: aside,
    important: task.important,
    details: [if (task.notes.trim().isNotEmpty) task.notes.trim()],
    files: task.files,
  );
}
