import 'dart:convert';
import 'dart:io';

import '../../paste/markdown_text.dart';
import '../../paste/paste_writers.dart';
import '../content_builder.dart';
import '../csv.dart';
import '../import_model.dart';
import '../repeats.dart';
import '../task_lists.dart';

/// Reads TickTick from its backup CSV. A list becomes a folder under its
/// TickTick folder with one note of its tasks, each with its date, reminder
/// and repeat; a TickTick note stays a note of its own.
class TickTickSource extends ImportSource {
  const TickTickSource({this.now});

  final DateTime Function()? now;

  @override
  ImportApp get app => ImportApp.ticktick;

  @override
  bool claims(ImportInput input) {
    if (input.isDirectory || !input.name.toLowerCase().endsWith('.csv')) {
      return false;
    }
    final head = firstBytesAsText(input.path);
    return head != null &&
        RegExp(r'^"?Date:').hasMatch(head) &&
        head.contains('Version:');
  }

  @override
  Future<ImportRead> read(List<ImportInput> inputs) async {
    final moment = (now ?? DateTime.now)();
    final notes = <ImportedNote>[];
    final skipped = <ImportSkip>[];
    final lists = <String, _List>{};
    final seen = <String>{};
    var found = false;
    var reminders = false;
    final pause = ImportPause();

    for (final input in inputs) {
      final CsvTable? table;
      try {
        table = CsvTable.parse(
          utf8.decode(File(input.path).readAsBytesSync(), allowMalformed: true),
          isHeader: (cells) => cells.first.trim() == 'Folder Name',
        );
      } on Object {
        skipped.add(ImportSkip(ImportSkipReason.unreadable, name: input.name));
        continue;
      }
      if (table == null) {
        skipped.add(ImportSkip(ImportSkipReason.unreadable, name: input.name));
        continue;
      }
      found = true;
      reminders = table.hasColumns(const ['Reminder']);

      for (final row in table.rows) {
        await pause();
        final id = row['taskId'].trim();
        if (id.isNotEmpty && !seen.add(id)) continue;
        final title = row['Title'].trim();
        final content = row['Content'].replaceAll('\r\n', '\n').trim();
        final kind = row['Kind'].trim().toUpperCase();
        final folderName = row['Folder Name'].trim();
        final listName = row['List Name'].trim();
        final folder = [
          if (folderName.isNotEmpty) folderName,
          listName.isEmpty ? 'Inbox' : listName,
        ];
        final created = DateTime.tryParse(row['Created Time'].trim());
        final completed = DateTime.tryParse(row['Completed Time'].trim());
        final tags = [
          for (final tag in row['Tags'].split(','))
            if (tag.trim().isNotEmpty) tag.trim(),
        ];

        if (kind == 'NOTE') {
          final out = writePlainPaste(readNoteMarkdown(content));
          if (title.isEmpty && out.isEmpty) {
            skipped.add(const ImportSkip(ImportSkipReason.empty));
            continue;
          }
          final key = id.isEmpty ? '${folder.join('/')}/$title' : id;
          notes.add(
            ImportedNote(
              key: 'ticktick:$key',
              content: contentFromPaste(title, out),
              createdAt: created ?? moment,
              updatedAt: completed ?? created ?? moment,
              folder: folder,
              tags: tags,
            ),
          );
          continue;
        }

        if (title.isEmpty) {
          skipped.add(const ImportSkip(ImportSkipReason.empty));
          continue;
        }
        final due = DateTime.tryParse(row['Due Date'].trim())?.toLocal();
        final allDay = row['Is All Day'].trim().toLowerCase() == 'true';
        lists
            .putIfAbsent(folder.join('/'), () => _List(folder))
            .rows
            .add(
              _Row(
                id: id,
                parent: row['parentId'].trim(),
                checklist: kind == 'CHECKLIST',
                title: title,
                content: content,
                done: const {'1', '2'}.contains(row['Status'].trim()),
                due: due == null
                    ? null
                    : DateTime(due.year, due.month, due.day),
                dueMinute: due == null || allDay
                    ? null
                    : due.hour * 60 + due.minute,
                repeat: row['Repeat'].trim(),
                remind: reminders ? row['Reminder'].trim().isNotEmpty : null,
                tags: tags,
                created: created,
                updated: completed,
              ),
            );
      }
    }

    if (!found) throw const ImportNotThisApp(ImportApp.ticktick);
    for (final MapEntry(key: path, value: list) in lists.entries) {
      notes.add(list.note(path, moment));
    }
    return ImportRead(
      app: app,
      notes: notes,
      skipped: skipped,
      inputNames: [for (final input in inputs) input.name],
    );
  }
}

class _Row {
  const _Row({
    required this.id,
    required this.parent,
    required this.checklist,
    required this.title,
    required this.content,
    required this.done,
    required this.due,
    required this.dueMinute,
    required this.repeat,
    required this.remind,
    required this.tags,
    required this.created,
    required this.updated,
  });

  final String id;
  final String parent;
  final bool checklist;
  final String title;
  final String content;
  final bool done;
  final DateTime? due;
  final int? dueMinute;
  final String repeat;
  final bool? remind;
  final List<String> tags;
  final DateTime? created;
  final DateTime? updated;
}

/// The task rows of one TickTick list, in the order they came.
class _List {
  _List(this.folder);

  final List<String> folder;
  final rows = <_Row>[];

  ImportedNote note(String path, DateTime now) {
    final ids = {for (final r in rows) r.id};
    final children = <String, List<_Row>>{};
    final roots = <_Row>[];
    for (final row in rows) {
      if (row.parent.isEmpty ||
          row.parent == row.id ||
          !ids.contains(row.parent)) {
        roots.add(row);
      } else {
        children.putIfAbsent(row.parent, () => []).add(row);
      }
    }

    final tasks = <ImportedTask>[];
    final placed = <_Row>{};
    void place(_Row row, int depth) {
      if (!placed.add(row)) return;
      final details = <String>[];
      final subtasks = <ImportedTask>[];
      for (final line in row.content.split('\n')) {
        final text = line.trim();
        if (text.isEmpty) continue;
        final mark = row.checklist ? text[0] : '';
        if (mark == '▪' || mark == '▫') {
          final item = text.substring(1).trim();
          if (item.isNotEmpty) {
            subtasks.add(
              ImportedTask(text: item, done: mark == '▪', depth: depth + 1),
            );
          }
        } else {
          details.add(text);
        }
      }
      tasks.add(
        ImportedTask(
          text: row.title,
          done: row.done,
          depth: depth,
          due: row.due,
          dueMinute: row.dueMinute,
          rule: row.due == null || row.repeat.isEmpty
              ? null
              : repeatOfRrule(row.repeat, row.due!),
          repeat: row.repeat.isEmpty ? null : row.repeat,
          remind: row.remind,
          details: details,
        ),
      );
      tasks.addAll(subtasks);
      for (final child in children[row.id] ?? const <_Row>[]) {
        place(child, depth + 1);
      }
    }

    for (final row in roots) {
      place(row, 0);
    }
    for (final row in rows) {
      place(row, 0);
    }

    final tags = <String>[];
    for (final tag in rows.expand((r) => r.tags)) {
      if (!tags.any((t) => t.toLowerCase() == tag.toLowerCase())) tags.add(tag);
    }
    final times = [
      for (final r in rows) ...[?r.created, ?r.updated],
    ]..sort();
    return taskListNote(
      key: 'ticktick:list:$path',
      list: folder.last,
      folder: folder,
      tasks: tasks,
      createdAt: times.firstOrNull ?? now,
      updatedAt: times.lastOrNull ?? now,
      now: now,
      tags: tags,
    );
  }
}
