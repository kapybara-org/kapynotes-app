import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../data/layout_prefs.dart';
import '../../data/note.dart';
import '../../data/task_board.dart';
import '../editor/note_editor.dart';
import '../kapy_ai/kapy_ai_parts.dart' show KapyAiIconButton;
import '../side_panel.dart';
import 'task_choice_cards.dart' show TaskButton, TaskInk, taskText;
import 'task_marks.dart' show TaskFilter;

/// A list's note beside Tasks: whether it shows, how wide, which note, and
/// the line a task's mark last pointed at in it.
///
/// Showing and the width are kept in [prefs], so the note comes back as it
/// was left. Picking a note in From notes shows that note; Today and Done
/// mix notes, so there it is the note last shown, or the one a task's mark
/// was clicked on.
class TaskNotePanelController extends ChangeNotifier {
  TaskNotePanelController(this.prefs);

  final LayoutPrefs prefs;
  String? _noteId;
  ({String noteId, TextRange range, bool edit})? _pending;
  ({String noteId, GlobalKey<NoteEditorState> key})? _editor;

  /// Whether the note is asked for. It shows while there is a note to show.
  bool get shown => prefs.taskNoteShown;
  double get width => prefs.taskNoteWidth;

  set width(double value) {
    prefs.taskNoteWidth = value;
    notifyListeners();
  }

  /// The note shown under [filter]: the filter's note, unless it is the note
  /// tasks with no note go into, or the note last shown.
  String? noteIn(TaskFilter filter, TaskBoard board) {
    final id = filter.noteId;
    if (id != null) return id == board.home?.id ? null : id;
    return _noteId;
  }

  void show({String? noteId}) {
    if (noteId != null) _noteId = noteId;
    prefs.taskNoteShown = true;
    notifyListeners();
  }

  void hide() {
    _pending = null;
    prefs.taskNoteShown = false;
    notifyListeners();
  }

  /// Remembers [noteId] as the note last shown, as a pick in From notes does,
  /// without showing it. Nothing on screen changes for it, so nothing is
  /// told.
  void follow(String noteId) => _noteId = noteId;

  /// Shows [item]'s note and points at the task's words in it, once the
  /// note is on screen; with [edit] the words are selected to change.
  void pointAt(TaskItem item, {bool edit = false}) {
    _pending = (
      noteId: item.note.id,
      range: TextRange(start: item.line.textStart, end: item.line.end),
      edit: edit,
    );
    show(noteId: item.note.id);
    _deliver(3);
  }

  void _deliver(int attempts) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final pending = _pending;
        if (pending == null) return;
        final editor = _editor;
        final state = editor?.noteId == pending.noteId
            ? editor!.key.currentState
            : null;
        if (state == null) {
          if (attempts > 1) _deliver(attempts - 1);
          return;
        }
        _pending = null;
        state.point(pending.range, select: pending.edit);
      });

  /// The key of the editor showing [noteId], one per note, so one note's
  /// editing never carries into the next.
  GlobalKey<NoteEditorState> editorKey(String noteId) {
    final editor = _editor;
    if (editor != null && editor.noteId == noteId) return editor.key;
    final key = GlobalKey<NoteEditorState>(debugLabel: 'task-note');
    _editor = (noteId: noteId, key: key);
    return key;
  }
}

/// The note in its panel: its name, Open in Notes and Close over the note
/// itself, edited here as on its own page.
class TaskNotePanel extends StatelessWidget {
  const TaskNotePanel({
    super.key,
    required this.note,
    required this.title,
    required this.editor,
    required this.onOpenInNotes,
    required this.onClose,
  });

  final Note note;
  final String title;
  final Widget editor;
  final VoidCallback onOpenInNotes;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    const button = SidePanelHeader.button;
    final palette = context.palette;
    // On the page's own paper, beside the list or over it, so the note reads
    // as it does on its page.
    return Material(
      key: const ValueKey('task-note-panel'),
      color: palette.isGlass ? Colors.transparent : palette.paperColor,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SidePanelHeader(
            title: title,
            actions: [
              KapyAiIconButton(
                key: const ValueKey('task-note-open-in-notes'),
                icon: KapyIcons.openExternalRounded,
                tooltip: 'Open in Notes',
                extent: button.extent,
                radius: button.radius,
                onPressed: onOpenInNotes,
              ),
              KapyAiIconButton(
                key: const ValueKey('task-note-close'),
                icon: KapyIcons.closeRounded,
                tooltip: 'Close',
                extent: button.extent,
                radius: button.radius,
                onPressed: onClose,
              ),
            ],
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: editor,
            ),
          ),
        ],
      ),
    );
  }
}

/// What Tasks' bar knows of the note beside the list: whether there is one
/// to show, whether it shows, and how to show it or put it away.
class TaskNoteScope extends InheritedWidget {
  const TaskNoteScope({
    super.key,
    required this.available,
    required this.shown,
    required this.onShow,
    required this.onToggle,
    required super.child,
  });

  final bool available;
  final bool shown;
  final VoidCallback onShow;
  final VoidCallback onToggle;

  static TaskNoteScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<TaskNoteScope>();

  @override
  bool updateShouldNotify(TaskNoteScope oldWidget) =>
      available != oldWidget.available || shown != oldWidget.shown;
}

/// Show note, or Hide note while it shows, at the right of Tasks' bar,
/// wherever the list has a note to show.
class TaskNoteToggle extends StatelessWidget {
  const TaskNoteToggle({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = TaskNoteScope.maybeOf(context);
    if (scope == null || !scope.available) return const SizedBox.shrink();
    final ink = TaskInk.of(context);
    final label = scope.shown ? 'Hide note' : 'Show note';
    return Padding(
      padding: const EdgeInsets.only(left: 6),
      child: TaskButton(
        key: const ValueKey('task-note-toggle'),
        semantics: label,
        onPressed: scope.onToggle,
        height: 28,
        padding: 8,
        children: [
          KapyIcon(
            KapyIcons.sidebarRightOutlined,
            size: 14,
            color: ink.secondary,
          ),
          const SizedBox(width: 6),
          Text(label, style: taskText(13, 18, ink.secondary)),
        ],
      ),
    );
  }
}
