import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../ai/kapy_ai.dart';
import '../../ai/task_note.dart';
import '../../core/theme.dart';
import '../sidebar_timestamp.dart';
import 'kapy_ai_parts.dart';

/// The card under an answer that changed a note, or suggests a change: what
/// it did in a line, Undo or Apply, the pages a search read, and Show
/// changes with each line it took out and put in.
class KapyAiChange extends StatefulWidget {
  const KapyAiChange({
    super.key,
    required this.kapyAi,
    required this.message,
    required this.noteOf,
    required this.onOpenNote,
    this.launch = _openOutside,
  });

  final KapyAi kapyAi;
  final KapyMessage message;
  final ({String title, bool archived})? Function(String noteId) noteOf;
  final ValueChanged<String> onOpenNote;
  final Future<void> Function(Uri uri) launch;

  static Future<void> _openOutside(Uri uri) async {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  /// What [act] did, in a line: "Turned 4 lines into tasks", "Changed 5
  /// lines, removed 2", "Added a section".
  static String summary(KapyAct act) {
    String lines(int count) => count == 1 ? '1 line' : '$count lines';
    final tasks = act.tasks;
    if (tasks > 0) {
      final made = act.added == 0 && act.changed >= tasks
          ? 'Turned ${lines(tasks)} into tasks'
          : tasks == 1
          ? 'Added a task'
          : 'Added $tasks tasks';
      return act.removed > 0 ? '$made, removed ${act.removed}' : made;
    }
    if (act.changed > 0) {
      return act.removed > 0
          ? 'Changed ${lines(act.changed)}, removed ${act.removed}'
          : act.added > 0
          ? 'Changed ${lines(act.changed)}, added ${act.added}'
          : 'Changed ${lines(act.changed)}';
    }
    if (act.removed > 0) return 'Removed ${lines(act.removed)}';
    if (act.added > 0) {
      return act.sources.isNotEmpty
          ? 'Added a section'
          : act.added == 1
          ? 'Added a line'
          : 'Added ${act.added} lines';
    }
    return 'Changed the note';
  }

  /// What the card says about [task]'s date: that a day that has passed
  /// this year is next year's, that a date that had passed was left out,
  /// and when the reminder comes.
  static List<String> taskLines(KapyTaskMade? task) {
    if (task == null) return const [];
    final when = task.when;
    return [
      if (when != null && when.nextYear)
        '${when.day.day} ${SidebarTimestamp.shortMonth(when.day)} has '
            'passed this year, so the task is for ${when.label}.',
      if (task.dateDropped)
        'The date you gave has passed, so the task has no date.',
      if (when != null && task.timePassed)
        '${when.label} had already gone, so the task has no reminder.'
      else if (when != null && !task.reminds)
        task.text.endsWith(when.label)
            ? 'Kapy Notes can’t remind you yet, so the date is in the task.'
            : 'Kapy AI couldn’t set the task’s time, ${when.label}. Open the '
                  'task to set it.',
    ];
  }

  /// The task as its row names it: its words, then its day and time and
  /// that it has a reminder, when it reminds.
  static String taskLabel(KapyTaskMade task) {
    final when = task.when;
    return when == null || !task.reminds
        ? task.text
        : '${task.text} · ${when.label} · with a reminder';
  }

  @override
  State<KapyAiChange> createState() => _KapyAiChangeState();
}

class _KapyAiChangeState extends State<KapyAiChange> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final kapyAi = widget.kapyAi;
    final message = widget.message;
    final act = message.act!;
    final quiet = kapyText(12, 16, palette.textTertiary);
    final undoLabel =
        (act.noteId == null ? 0 : 1) +
                (act.newNoteId == null ? 0 : 1) +
                (act.taskNoteId == null ? 0 : 1) +
                act.done.length >
            1
        ? 'Undo all'
        : 'Undo';

    Widget row(KapyIconData icon, Color color, String text, {Widget? end}) =>
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 2, 4, 2),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 28),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Row(
                crossAxisAlignment: end == null
                    ? CrossAxisAlignment.start
                    : CrossAxisAlignment.center,
                children: [
                  Padding(
                    padding: EdgeInsets.only(top: end == null ? 2 : 0),
                    child: KapyIcon(icon, size: 14, color: color),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      text,
                      style: kapyText(13, 18, palette.textPrimary),
                    ),
                  ),
                  ?end,
                ],
              ),
            ),
          ),
        );

    final children = switch (act.status) {
      KapyActStatus.undone => [
        row(
          KapyIcons.undoRounded,
          palette.textTertiary,
          act.done.isEmpty
              ? 'Undone. The note is back as it was.'
              : 'Undone. Your notes and settings are back as they were.',
        ),
      ],
      KapyActStatus.dismissed => [
        row(
          KapyIcons.sparklesOutlined,
          palette.textTertiary,
          'Not applied. Nothing has changed.',
        ),
      ],
      KapyActStatus.applied => [
        if (act.noteId != null)
          row(
            KapyIcons.checkCircleRounded,
            palette.accent,
            KapyAiChange.summary(act),
            end: kapyAi.canUndo(message)
                ? KapyAiButton(
                    undoLabel,
                    key: const ValueKey('kapy-ai-undo'),
                    onPressed: () => kapyAi.undo(message),
                  )
                : null,
          ),
        if (act.newNoteId case final id?)
          _madeNote(
            id,
            undoLabel: undoLabel,
            undo: act.noteId == null && kapyAi.canUndo(message)
                ? () => kapyAi.undo(message)
                : null,
          ),
        if (act.taskNoteId case final id?) ...[
          _madeNote(
            id,
            undoLabel: undoLabel,
            undo:
                act.noteId == null &&
                    act.newNoteId == null &&
                    kapyAi.canUndo(message)
                ? () => kapyAi.undo(message)
                : null,
          ),
          if (act.task case final task?) _madeTask(id, task),
        ],
        for (final (index, line) in act.done.indexed)
          row(
            KapyIcons.checkCircleRounded,
            palette.accent,
            line,
            end:
                index == 0 &&
                    act.noteId == null &&
                    act.newNoteId == null &&
                    act.taskNoteId == null &&
                    kapyAi.canUndo(message)
                ? KapyAiButton(
                    undoLabel,
                    key: const ValueKey('kapy-ai-undo'),
                    onPressed: () => kapyAi.undo(message),
                  )
                : null,
          ),
        for (final (index, step) in act.steps.indexed)
          row(
            KapyIcons.lockRounded,
            palette.textSecondary,
            step.label,
            end: KapyAiButton(
              step.button,
              key: ValueKey('kapy-ai-step-$index'),
              onPressed: () => kapyAi.takeStep(step),
            ),
          ),
        for (final line in act.refused)
          row(KapyIcons.infoOutlined, palette.textTertiary, line),
      ],
      KapyActStatus.suggested => [
        row(
          KapyIcons.sparklesOutlined,
          palette.textSecondary,
          act.removesMost
              ? 'This would remove most of the note. Nothing has changed yet.'
              : act.noteId == null
              ? 'Kapy AI suggests a new note. Nothing has changed yet.'
              : 'Kapy AI suggests a change to this note. Nothing has changed '
                    'yet.',
        ),
        if (kapyAi.canApply(message))
          Padding(
            padding: const EdgeInsets.fromLTRB(30, 6, 4, 2),
            child: Row(
              children: [
                KapyAiButton(
                  'Apply',
                  key: const ValueKey('kapy-ai-apply'),
                  filled: true,
                  onPressed: () => kapyAi.applySuggestion(message),
                ),
                const SizedBox(width: 6),
                KapyAiButton(
                  'Dismiss',
                  key: const ValueKey('kapy-ai-dismiss'),
                  onPressed: () => kapyAi.dismissSuggestion(message),
                ),
              ],
            ),
          ),
      ],
    };
    final live =
        act.status == KapyActStatus.applied ||
        act.status == KapyActStatus.suggested;
    return DecoratedBox(
      key: const ValueKey('kapy-ai-change'),
      decoration: kapyCard(palette),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ...children,
            if (act.status == KapyActStatus.applied)
              for (final line in KapyAiChange.taskLines(act.task))
                Padding(
                  padding: const EdgeInsets.fromLTRB(30, 2, 8, 2),
                  child: Text(line, style: quiet),
                ),
            for (final line in message.leftOut)
              Padding(
                padding: const EdgeInsets.fromLTRB(30, 2, 8, 2),
                child: Text(line, style: quiet),
              ),
            if (live && act.sources.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 8, 8, 2),
                child: Text('Sources', style: quiet),
              ),
              for (final source in act.sources) _source(source),
            ],
            if (live && act.lines.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: InkWell(
                    key: const ValueKey('kapy-ai-show-changes'),
                    borderRadius: BorderRadius.circular(AppRadii.control),
                    onTap: () => setState(() => _open = !_open),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _open ? 'Hide changes' : 'Show changes',
                            style: quiet,
                          ),
                          const SizedBox(width: 4),
                          KapyIcon(
                            _open
                                ? KapyIcons.chevronUpRounded
                                : KapyIcons.chevronDownRounded,
                            size: 12,
                            color: palette.textTertiary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (_open)
                for (final line in act.lines) _line(line),
            ],
          ],
        ),
      ),
    );
  }

  /// "Made a new note: Kyoto packing", the title opening it.
  Widget _madeNote(String id, {String undoLabel = 'Undo', VoidCallback? undo}) {
    final palette = context.palette;
    final title = widget.noteOf(id)?.title;
    final style = kapyText(13, 18, palette.textPrimary);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 4, 2),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 28),
        child: Row(
          children: [
            KapyIcon(
              KapyIcons.checkCircleRounded,
              size: 14,
              color: palette.accent,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: InkWell(
                key: ValueKey('kapy-ai-new-note-$id'),
                onTap: title == null ? null : () => widget.onOpenNote(id),
                child: Text.rich(
                  title == null
                      ? const TextSpan(
                          text: 'Made a new note, which isn’t here any more',
                        )
                      : TextSpan(
                          text: 'Made a new note: ',
                          children: [
                            TextSpan(
                              text: title,
                              style: const TextStyle(
                                decoration: TextDecoration.underline,
                              ),
                            ),
                          ],
                        ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: style,
                ),
              ),
            ),
            if (undo != null)
              KapyAiButton(
                undoLabel,
                key: const ValueKey('kapy-ai-undo'),
                onPressed: undo,
              ),
          ],
        ),
      ),
    );
  }

  /// The task a note was made with, opening the note with it marked.
  Widget _madeTask(String noteId, KapyTaskMade task) {
    final palette = context.palette;
    final live = widget.noteOf(noteId) != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 4, 2),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 28),
        child: Row(
          children: [
            KapyIcon(
              KapyIcons.circleOutlined,
              size: 14,
              color: palette.textSecondary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: InkWell(
                key: ValueKey('kapy-ai-new-task-$noteId'),
                onTap: live
                    ? () {
                        widget.kapyAi.markTask(widget.message);
                        widget.onOpenNote(noteId);
                      }
                    : null,
                child: Text.rich(
                  TextSpan(
                    text: 'Task: ',
                    children: [
                      TextSpan(
                        text: KapyAiChange.taskLabel(task),
                        style: live
                            ? const TextStyle(
                                decoration: TextDecoration.underline,
                              )
                            : null,
                      ),
                    ],
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: kapyText(13, 18, palette.textPrimary),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// A page the search read, by its site, opening it in the browser.
  Widget _source(String address) {
    final palette = context.palette;
    final uri = Uri.tryParse(address);
    final site = uri == null || uri.host.isEmpty
        ? address
        : uri.host.replaceFirst(RegExp(r'^www\.'), '');
    return Material(
      type: MaterialType.transparency,
      borderRadius: BorderRadius.circular(AppRadii.control),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        hoverColor: palette.kapyMenu,
        onTap: uri == null || !uri.isScheme('https')
            ? null
            : () => unawaited(widget.launch(uri)),
        child: SizedBox(
          height: 28,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                KapyIcon(
                  KapyIcons.linkRounded,
                  size: 14,
                  color: palette.textSecondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    site,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: kapyText(13, 16, palette.textSubheading),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// A line Show changes lists: struck through when it goes, in the wash
  /// the note shows when it comes.
  Widget _line(({bool added, String text}) line) {
    final palette = context.palette;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 0),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: line.added
              ? palette.accent.withValues(alpha: dark ? 0.13 : 0.11)
              : null,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          child: Text(
            line.text,
            style: line.added
                ? kapyText(12, 16, palette.textPrimary)
                : kapyText(
                    12,
                    16,
                    palette.textMuted,
                  ).copyWith(decoration: TextDecoration.lineThrough),
          ),
        ),
      ),
    );
  }
}
