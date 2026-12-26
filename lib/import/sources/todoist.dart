import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';

import '../csv.dart';
import '../../data/task_repeat.dart';
import '../import_model.dart';
import '../repeats.dart';
import '../task_lists.dart';

/// Reads Todoist from its backup zip of "Project [id].csv" files, or from
/// project CSVs. A project becomes a folder and a note of its tasks, each
/// with its date, and its repeat where Kapy Notes can follow it.
class TodoistSource extends ImportSource {
  const TodoistSource({this.now});

  final DateTime Function()? now;

  @override
  ImportApp get app => ImportApp.todoist;

  @override
  bool claims(ImportInput input) {
    if (input.isDirectory) return false;
    final head = firstBytesAsText(input.path);
    if (head == null) return false;
    final name = input.name.toLowerCase();
    if (name.endsWith('.zip')) {
      return head.startsWith('PK') && RegExp(r'\[\d+\]\.csv').hasMatch(head);
    }
    return name.endsWith('.csv') && head.startsWith('TYPE,');
  }

  @override
  Future<ImportRead> read(List<ImportInput> inputs) async {
    final clock = now ?? DateTime.now;
    final notes = <ImportedNote>[];
    final skipped = <ImportSkip>[];
    var found = false;
    final pause = ImportPause();

    for (final input in inputs) {
      final Map<String, String> files;
      try {
        files = _projectFiles(input);
      } on Object {
        skipped.add(ImportSkip(ImportSkipReason.unreadable, name: input.name));
        continue;
      }
      for (final MapEntry(key: file, value: text) in files.entries) {
        await pause();
        final table = CsvTable.parse(text);
        if (table == null || !table.hasColumns(['TYPE', 'CONTENT'])) {
          skipped.add(ImportSkip(ImportSkipReason.unreadable, name: file));
          continue;
        }
        found = true;
        final now = clock();
        final stem = file.replaceFirst(
          RegExp(r'\.csv$', caseSensitive: false),
          '',
        );
        final id = RegExp(r'^(.*?)\s*\[(\d+)\]$').firstMatch(stem);
        final name = (id?.group(1) ?? stem).trim();
        final list = name.isEmpty ? 'Todoist' : name;
        final project = _readProject(table, now);
        if (project.tasks.isEmpty) {
          skipped.add(ImportSkip(ImportSkipReason.empty, name: list));
          continue;
        }
        notes.add(
          taskListNote(
            key: 'todoist:${id?.group(2) ?? list}',
            list: list,
            folder: [list],
            tasks: project.tasks,
            createdAt: now,
            updatedAt: now,
            now: now,
            description: project.comments.join('\n'),
            tags: project.tags,
          ),
        );
      }
    }

    if (!found) throw const ImportNotThisApp(ImportApp.todoist);
    return ImportRead(
      app: app,
      notes: notes,
      skipped: skipped,
      inputNames: [for (final input in inputs) input.name],
    );
  }
}

/// The CSV text of each project file an input holds, by file name.
Map<String, String> _projectFiles(ImportInput input) {
  String text(List<int> bytes) => utf8.decode(bytes, allowMalformed: true);
  if (!input.name.toLowerCase().endsWith('.zip')) {
    return {input.name: text(File(input.path).readAsBytesSync())};
  }
  final stream = InputFileStream(input.path);
  try {
    final archive = ZipDecoder().decodeStream(stream);
    return {
      for (final entry in archive.files)
        if (entry.isFile &&
            entry.name.toLowerCase().endsWith('.csv') &&
            !entry.name
                .split('/')
                .any((part) => part.startsWith('.') || part == '__MACOSX'))
          entry.name.substring(entry.name.lastIndexOf('/') + 1): text(
            entry.readBytes() ?? const [],
          ),
    };
  } finally {
    stream.closeSync();
  }
}

class _Project {
  final tasks = <ImportedTask>[];
  final comments = <String>[];
  final tags = <String>[];
}

final RegExp _label = RegExp(r'(^|\s)@([^\s@]+)');

_Project _readProject(CsvTable table, DateTime now) {
  final project = _Project();
  String? section;
  ImportedTask? last;

  void add(ImportedTask task) {
    project.tasks.add(task);
    last = task;
  }

  for (final row in table.rows) {
    final content = row['CONTENT'].trim();
    switch (row['TYPE'].trim().toLowerCase()) {
      case 'section':
        section = content.isEmpty ? null : content;
      case 'note':
        if (content.isEmpty) continue;
        final task = last;
        if (task == null) {
          project.comments.add(content);
          continue;
        }
        project.tasks[project.tasks.length - 1] = _withDetails(task, [
          ...task.details,
          content,
        ]);
        last = project.tasks.last;
      case 'task':
        for (final match in _label.allMatches(content)) {
          final tag = match.group(2)!;
          if (!project.tags.any((t) => t.toLowerCase() == tag.toLowerCase())) {
            project.tags.add(tag);
          }
        }
        final text = content
            .replaceAll(_label, ' ')
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        if (text.isEmpty) continue;
        final date = _readDate(row['DATE'], now);
        final description = row['DESCRIPTION'].trim();
        add(
          ImportedTask(
            text: text,
            depth: ((int.tryParse(row['INDENT'].trim()) ?? 1).clamp(1, 5)) - 1,
            due: date.due,
            dueMinute: date.minute,
            rule: date.rule,
            repeat: date.repeat,
            aside: _deadline(row['DEADLINE'], now),
            details: [if (description.isNotEmpty) description],
            section: section,
          ),
        );
    }
  }
  return project;
}

ImportedTask _withDetails(ImportedTask task, List<String> details) =>
    ImportedTask(
      text: task.text,
      done: task.done,
      depth: task.depth,
      due: task.due,
      dueMinute: task.dueMinute,
      rule: task.rule,
      repeat: task.repeat,
      aside: task.aside,
      details: details,
      section: task.section,
    );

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

const _monthNames = [
  'january',
  'february',
  'march',
  'april',
  'may',
  'june',
  'july',
  'august',
  'september',
  'october',
  'november',
  'december',
];

/// A DEADLINE cell as the words "deadline 31 Jan" (with the year when it
/// isn't this one), or "deadline" and the cell as it was when it isn't a date.
String? _deadline(String raw, DateTime now) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final due = _readDate(text, now).due;
  if (due == null) return 'deadline $text';
  final year = due.year == now.year ? '' : ' ${due.year}';
  return 'deadline ${due.day} ${_months[due.month - 1]}$year';
}

typedef _Date = ({
  DateTime? due,
  int? minute,
  TaskRepeat? rule,
  String? repeat,
});

const _Date _noDate = (due: null, minute: null, rule: null, repeat: null);

final RegExp _iso = RegExp(
  r'^(\d{4})-(\d{1,2})-(\d{1,2})(?:[ T]+(\d{1,2}):(\d{2})(?::\d{2})?)?$',
);
final RegExp _clock = RegExp(
  r'\s+(?:at\s+)?(?:(\d{1,2}):(\d{2})\s*([ap]m)?|(\d{1,2})\s*([ap]m))$',
  caseSensitive: false,
);
final RegExp _monthDay = RegExp(
  r'^([A-Za-z]{3,9})\.?\s+(\d{1,2})(?:st|nd|rd|th)?(?:,?\s+(\d{4}))?$',
);
final RegExp _dayMonth = RegExp(
  r'^(\d{1,2})(?:st|nd|rd|th)?\s+([A-Za-z]{3,9})\.?(?:,?\s+(\d{4}))?$',
);

/// A DATE cell: ISO ("2026-12-10", "2026-12-10 18:30") or common English
/// ("Dec 12", "12 Dec 2026", "Dec 12 6pm"). Without a year, the next one the
/// date falls on from [now]. A repeat Kapy Notes can follow ("every sat",
/// "every 15th at 9am") is [_Date.rule], from its first date on or after
/// today; anything else stays as words in [_Date.repeat], undated.
_Date _readDate(String raw, DateTime now) {
  final text = raw.trim();
  if (text.isEmpty) return _noDate;
  final today = DateTime(now.year, now.month, now.day);
  var rest = text;
  int? minute;
  final iso = _iso.firstMatch(text);
  int? year, month, day;
  if (iso != null) {
    year = int.parse(iso.group(1)!);
    month = int.parse(iso.group(2)!);
    day = int.parse(iso.group(3)!);
    if (iso.group(4) != null) {
      minute = int.parse(iso.group(4)!) * 60 + int.parse(iso.group(5)!);
    }
  } else {
    final time = _clock.firstMatch(text);
    if (time != null) {
      rest = text.substring(0, time.start);
      var hour = int.parse(time.group(1) ?? time.group(4)!);
      final meridiem = (time.group(3) ?? time.group(5))?.toLowerCase();
      if (meridiem != null) hour = hour % 12 + (meridiem == 'pm' ? 12 : 0);
      minute = hour * 60 + int.parse(time.group(2) ?? '0');
    }
    final a = _monthDay.firstMatch(rest);
    final b = _dayMonth.firstMatch(rest);
    final word = a?.group(1) ?? b?.group(2);
    final index = word == null
        ? -1
        : _monthNames.indexWhere((m) => m.startsWith(word.toLowerCase()));
    if (index < 0) {
      final repeat = minute != null && minute >= 24 * 60
          ? null
          : repeatOfWords(rest, today);
      if (repeat == null) {
        return (due: null, minute: null, rule: null, repeat: text);
      }
      return (
        due: repeat.first,
        minute: minute,
        rule: repeat.rule,
        repeat: text,
      );
    }
    month = index + 1;
    day = int.parse((a?.group(2) ?? b?.group(1))!);
    year = int.tryParse((a?.group(3) ?? b?.group(3)) ?? '');
  }
  if (minute != null && minute >= 24 * 60) {
    return (due: null, minute: null, rule: null, repeat: text);
  }
  var due = DateTime(year ?? today.year, month, day);
  if (year == null && due.isBefore(today)) {
    due = DateTime(today.year + 1, month, day);
  }
  if (due.month != month || due.day != day) {
    return (due: null, minute: null, rule: null, repeat: text);
  }
  return (due: due, minute: minute, rule: null, repeat: null);
}
