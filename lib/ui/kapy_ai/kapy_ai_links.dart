import 'package:material_ui/material_ui.dart';

import '../../ai/meeting_brief.dart';
import '../../core/theme.dart';

/// Where a meeting answer's links lead, wired by the window: a meeting to
/// its Details, a note to Notes, a task to Tasks; and the meeting's note.
class KapyLinkScope extends InheritedWidget {
  const KapyLinkScope({
    super.key,
    required this.open,
    required this.meetingNote,
    required this.hasMeetingNote,
    required super.child,
  });

  final ValueChanged<KapyLink> open;

  /// Makes the meeting's note, or opens the one made already.
  final ValueChanged<KapyLink> meetingNote;

  /// Whether the meeting has its note already: the button then reads Open
  /// note.
  final bool Function(KapyLink meeting) hasMeetingNote;

  static KapyLinkScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<KapyLinkScope>();

  @override
  bool updateShouldNotify(KapyLinkScope oldWidget) =>
      open != oldWidget.open ||
      meetingNote != oldWidget.meetingNote ||
      hasMeetingNote != oldWidget.hasMeetingNote;
}

/// "Read your calendar, 2 notes and 1 task": what a meeting answer read,
/// under it in place of the notes box (V10).
String meetingReadLine({required int notes, required int tasks}) {
  String count(int n, String one) => n == 1 ? '1 $one' : '$n ${one}s';
  final rest = [
    if (notes > 0) count(notes, 'note'),
    if (tasks > 0) count(tasks, 'task'),
  ];
  return switch (rest) {
    [] => 'Read your calendar',
    [final one] => 'Read your calendar and $one',
    [final a, final b] => 'Read your calendar, $a and $b',
    _ => 'Read your calendar',
  };
}

/// Under a meeting answer: what it read, then Meeting note, or Open note
/// once the meeting has one.
class KapyMeetingFooter extends StatelessWidget {
  const KapyMeetingFooter({
    super.key,
    required this.links,
    required this.notesRead,
  });

  final List<KapyLink> links;
  final int notesRead;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scope = KapyLinkScope.maybeOf(context);
    final meeting = links
        .where((link) => link.kind == KapyLinkKind.meeting)
        .firstOrNull;
    final tasks = links.where((link) => link.kind == KapyLinkKind.task).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        Text(
          meetingReadLine(notes: notesRead, tasks: tasks),
          key: const ValueKey('kapy-ai-meeting-read'),
          style: TextRole.meta.inColor(palette.textTertiary, touch: false),
        ),
        if (scope != null && meeting != null)
          OutlinedButton.icon(
            key: const ValueKey('kapy-ai-meeting-note'),
            onPressed: () => scope.meetingNote(meeting),
            icon: KapyIcon(
              KapyIcons.noteOutlined,
              size: 14,
              color: palette.textPrimary,
            ),
            label: Text(
              scope.hasMeetingNote(meeting) ? 'Open note' : 'Meeting note',
              style: TextRole.body.inColor(palette.textPrimary, touch: false),
            ),
          ),
      ],
    );
  }
}
