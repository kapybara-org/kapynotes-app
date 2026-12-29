import 'package:material_ui/material_ui.dart';

import '../core/add_link.dart';
import '../core/platform.dart';
import '../core/theme.dart';
import '../import/task_lists.dart' show importDayLabel;
import '../paste/paste_writers.dart' show markdownOfPlainLine;
import 'sharing_sheet.dart';

/// Asks before the to-dos a shared page's link handed over become the
/// person's own (KAP-1080): what they are, with their days, and that they
/// came from a link. Nothing is added without Add. True for Add.
Future<bool> askToAddTodos(
  BuildContext context,
  AddTodos todos, {
  DateTime? now,
}) async {
  final count = todos.items.length;
  final ok = await askFirst(
    context,
    title: count == 1
        ? 'Add this to your to-dos?'
        : 'Add these to your to-dos?',
    body: 'From a link: ${addLinkHeading(todos.from)}',
    details: _TodoList(todos.items, now: now ?? DateTime.now()),
    action: count == 1 ? 'Add 1 to-do' : 'Add $count to-dos',
    main: true,
  );
  return ok == true;
}

/// Checklist marks at the start of a line, any number of them, which would
/// make a note's title a task in either way of writing.
final _leadingBoxes = RegExp(r'^(?:(?:[☐☑]|[-*+] \[[ xX]\])\s*)+');

/// The note Add writes: named after what the to-dos came from, then a
/// checklist line for each, in markdown when new notes are ([markdown]) or
/// with the app's own boxes. The words stay plain words either way, and the
/// title is never a task.
String addTodosNoteBody(AddTodos todos, {required bool markdown}) {
  final title = switch (todos.from.replaceFirst(_leadingBoxes, '').trim()) {
    '' => 'Your to-dos from Kapy Notes',
    final rest => rest,
  };
  return [
    markdown ? markdownOfPlainLine(title) : title,
    for (final item in todos.items)
      markdown ? '- [ ] ${markdownOfPlainLine(item.text)}' : '☐ ${item.text}',
  ].join('\n');
}

/// The to-dos as the ask shows them: each one's words, and its day under
/// them when it has one.
class _TodoList extends StatelessWidget {
  const _TodoList(this.items, {required this.now});

  final List<AddTodo> items;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final touch = AppPlatform.isMobile;
    final words = chromeStyle(
      size: touch ? 15 : AppTypeScale.control,
      line: touch ? 22 : AppTypeScale.control * 1.4,
      weight: AppWeight.regular,
      color: palette.textPrimary,
    );
    final day = words.copyWith(color: palette.textSecondary);
    return Column(
      key: const ValueKey('add-todos'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, item) in items.indexed)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
            child: Column(
              key: ValueKey('add-todo-$i'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.text, style: words),
                if (item.due case final due?)
                  Text(importDayLabel(due, now), style: day),
              ],
            ),
          ),
      ],
    );
  }
}
