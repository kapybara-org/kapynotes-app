export 'task_composer.dart' show moveTaskToNote;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/rendering.dart'
    show BoxHitTestEntry, BoxHitTestResult, RenderProxyBox;
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/haptics.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../../data/blob_store.dart';
import '../../data/layout_prefs.dart';
import '../../data/note.dart';
import '../../data/note_days.dart';
import '../../data/task_board.dart';
import '../../data/task_index.dart' show TaskTime;
import '../../data/stamped.dart';
import '../../data/task_lines.dart';
import '../../data/task_repeat.dart';
import '../back_forward.dart';
import '../checklist_pie.dart';
import '../context_menu.dart';
import '../editor/editor_context_menu.dart';
import '../editor/note_editor.dart' show NoteEditorState;
import '../focus_ring.dart';
import '../kapy_ai/kapy_ai_panel.dart' show KapyAiDock;
import '../kapy_ai/kapy_ask_bar.dart' show KapyBarRoom;
import '../phone_bar_edge.dart';
import '../sidebar.dart' show FadingFoot;
import '../note_day_scope.dart';
import '../notes_list.dart' show PhoneFilteredChip;
import '../notes_grouping.dart' show dayShown;
import '../calendar/calendar_details.dart' show CalendarDetails;
import '../page_taken.dart' show PageTaken, onePage;
import '../page_toolbar.dart'
    show ActionsRoom, ToolbarActionsRoom, ToolbarCrumb;
import '../reminders/when_picker.dart' show WhenFor;
import '../reminders/when_route.dart';
import '../side_panel.dart';
import '../split_view.dart' show PageStart, PastPane;
import '../sidebar_timestamp.dart';
import 'task_choice.dart';
import 'task_composer.dart';
import 'task_choice_cards.dart';
import 'task_menu.dart';
import 'task_place.dart';
import 'task_sheet.dart';
import 'task_marks.dart';
import 'task_note_panel.dart';
import 'tasks_controller.dart';
import 'repeat_actions.dart';
import 'tasks_sidebar.dart'
    show TaskFilterChoice, taskFilterChoices, taskFilterMark;

/// The day a task is for: its own, with or without an hour, else its note's.
DateTime? taskDay(TaskItem item, NoteDayStore? days) =>
    item.entry.placedDay ?? days?.dayOf(item.note.id);

/// Whether a task waits for a later day, its time's or its note's, by the
/// clock the app shows times by ([displayTime], the device's own when null).
/// Today's list and every count of it leave such a task out.
bool Function(TaskItem item) taskWaitsToday(
  BuildContext context,
  TasksController tasks,
  DateTime Function(DateTime)? displayTime,
) {
  final days = NoteDayScope.maybeOf(context);
  final today = dayShown(tasks.now(), displayTime ?? (time) => time.toLocal());
  return (item) => taskDay(item, days)?.isAfter(today) ?? false;
}

/// The chord that finishes Do now, as its button prints it.
String? get doneShortcutLabel => !AppPlatform.hasPointer
    ? null
    : AppPlatform.isMacOS
    ? '⌘↵'
    : 'Ctrl+↵';

/// Tasks' page: Today, the one list worked with Mark Forster's Final Version
/// Perfected in plain words, or the Done view.
///
/// Today is the row that adds a task to the end of the list, then the pair
/// that chooses what to work on next, Do now, or the evening's close; then
/// Up next and the rest of the list in the order tasks were added. There are
/// no dates to plan by and no sort: the method needs the one fixed order.
/// The parts of Today a row can be held in for a visit.
enum _Part { upNext, rest, done, justAdded, found, foundLater, foundDone }

class TasksScreen extends StatefulWidget {
  const TasksScreen({
    super.key,
    required this.controller,
    required this.filter,
    required this.addFocus,
    this.words,
    required this.labelOf,
    required this.onOpenNote,
    this.onOpenTask,
    this.onShowInCalendar,
    required this.onOpenDone,
    this.images,
    this.displayTime,
    this.newTaskShortcut,
    this.phone = false,
    this.sheet = false,
    this.scrollController,
    this.onFilter,
    this.toolbar,
    this.notePanel,
    this.noteEditor,
    this.onNoteShown,
    this.onNoteMenu,
    required this.prefs,
  });

  /// Where this device keeps when old tasks were last gone through.
  final LayoutPrefs prefs;

  /// A window's note beside the list: Show note in the bar, the note's name
  /// there, and a task's mark open it, at the task. Null leaves it out, and
  /// a task's mark opens the note as [onOpenNote] does.
  final TaskNotePanelController? notePanel;

  /// The note itself, edited in the panel as on its own page, under [key].
  final Widget Function(Note note, GlobalKey<NoteEditorState> key)? noteEditor;

  /// The note took the window's right edge: whatever else held it, Kapy AI,
  /// gives it up.
  final VoidCallback? onNoteShown;

  /// A note's own menu, from a long press on a phone's title for it.
  final void Function(BuildContext context, Note note, Offset at)? onNoteMenu;

  /// A window's page bar over the list. A task's details stand beside the
  /// two, the full height of the page, as D09 has them.
  final Widget? toolbar;

  /// Narrows a phone's Tasks to Today, Done or one note, from the filter
  /// beside its search. Null leaves the filter out.
  final ValueChanged<TaskFilter>? onFilter;

  /// A phone's Tasks: stacked cards you tap, no keys, and rows that check
  /// off in place and stay until the screen is left.
  final bool phone;

  /// The phone's Tasks inside the sheet over a note (M15): the same body
  /// under the sheet's own title, without the add row.
  final bool sheet;

  /// The sheet's scroll, so dragging the list drags the sheet.
  final ScrollController? scrollController;

  final TasksController controller;
  final TaskFilter filter;
  final FocusNode addFocus;

  /// The add row's words, kept by whoever outlives this page so a half-typed
  /// task is still there when it opens again.
  final TextEditingController? words;

  /// A note's name as a task's mark shows it.
  final String Function(Note note) labelOf;
  final ValueChanged<String> onOpenNote;

  /// Opens a task's note at the task's line: from a phone's Task sheet, and
  /// from a window's Open in Notes for a task. Without it the page opens the
  /// note as [onOpenNote] does.
  final ValueChanged<TaskItem>? onOpenTask;

  /// Opens the Calendar at a day: Show in Calendar in a timed task's
  /// Details. Null in a build without a calendar.
  final ValueChanged<DateTime>? onShowInCalendar;

  /// Opens the Done view, from the evening's "N finished today".
  final VoidCallback onOpenDone;

  /// Where a task's picture is stored, so Do now and the sheet can show it.
  /// Null in a test that does not draw pictures.
  final BlobStore? images;

  /// The clock the app shows times by, so a note's day comes when the list
  /// says it does; the device's own when left out.
  final DateTime Function(DateTime)? displayTime;

  /// Printed on the add row at rest.
  final String? newTaskShortcut;

  @override
  State<TasksScreen> createState() => TasksScreenState();
}

class TasksScreenState extends State<TasksScreen> with WidgetsBindingObserver {
  late final _words = widget.words ?? TextEditingController();

  /// A phone's search over the page: the rows, the pair and Do now keep
  /// only the tasks whose words or note name hold every word typed.

  /// Rows ticked or unticked on this visit, by the part of the list they sat
  /// in and their place there, so nothing moves under the pointer until the
  /// visit ends.
  final Map<String, (_Part, int)> _held = {};

  /// The day this visit opened on. Today shows that day's done tasks until
  /// the visit ends, even past midnight.
  late DateTime _visitDay = _dayOf(_tasks.now());

  /// The note the add row writes into, once chosen in its picker; until then
  /// the sidebar's filter decides.
  String? _target;
  bool _targetChosen = false;

  String? _washId;
  String? _sheetId;

  /// Whether the rest of the list shows under Up next, opened from its line.
  bool _restOpen = false;

  /// Going through old tasks, one at a time, while the round lasts.
  _Review? _review;
  final _reviewKey = GlobalKey();
  int _sheetIndex = 0;

  /// The row whose words are being changed in place, on a window.
  String? _editingId;

  /// Whether a task's Details, open, take the whole page over it.
  bool _detailsFill = false;

  /// Whether the page is one column ([onePage]), where a task's pane takes
  /// the page under the bar with its way back, as Calendar's does (KAP-1076).
  bool _onePage = false;

  /// Whether, as last laid out, an open task takes the page.
  bool _taken = false;

  /// The list's width when Details have pushed its right end in, its left
  /// edge unmoved. Null while the list keeps its centred column.
  double? _listBeside;

  /// Running from the click on a row that opened its task's Details, as
  /// long as a second click would make it a double-click. Over the page,
  /// one that lands on the Details as they slide in edits the row's words.
  /// In the column that has pushed the list's right end in, only one on
  /// the strip of that row the panel has just covered does, and it is
  /// [_openedRect], where the row stood as it was clicked.
  Timer? _opening;
  String? _openedBy;
  Rect? _openedRect;

  /// The composer's description and time, kept until the task is added.
  final _description = TextEditingController();
  final _descriptionFocus = FocusNode(debugLabel: 'New task description');
  TaskTime? _addTime;
  TaskRepeat? _addRepeat;

  /// While When or the note picker is open over a phone's composer, which
  /// stays up for it though its fields have let the keyboard go.
  bool _picking = false;

  bool get _composing =>
      widget.addFocus.hasFocus || _descriptionFocus.hasFocus || _picking;
  final _listFocus = NoRingFocusNode(debugLabel: 'tasks-list');

  /// The keys' holder while a task takes the page, as the list is beside
  /// it: the arrows move to the task before or after, Esc goes back.
  final _pageFocus = NoRingFocusNode(debugLabel: 'task-page');

  /// Whether the list holds the keys and a key brought them there, so the
  /// open task's row shows that the arrows move from it.
  bool _keysOnList = false;
  final _washKey = GlobalKey();

  /// The bar and the list, kept as they are while the note comes and goes
  /// beside them or over them.
  final _mainKey = GlobalKey();
  final _composerKey = GlobalKey();

  /// A phone's add field rose with the keyboard, so the keyboard going away
  /// puts the field away too.
  bool _composerRose = false;

  /// Find a task: whether its field shows, and what it holds. While it holds
  /// words, the page shows only the tasks they find.
  bool _finding = false;
  final _find = TextEditingController();
  final _findFocus = FocusNode(debugLabel: 'Find a task');

  /// Where the page was scrolled when Find a task opened, to go back to.
  double? _findFrom;
  final _findPage = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.addFocus.addListener(_focusChanged);
    _descriptionFocus.addListener(_focusChanged);
    widget.controller.sheetRequest.addListener(_takeSheetRequest);
    widget.controller.findRequest.addListener(_takeFindRequest);
    _find.addListener(_focusChanged);
    FocusManager.instance.addListener(_typingChanged);
    _listFocus.addListener(_listFocusChanged);
    _followFilter();
    // An ask made before this screen existed — a menu bar click while the app
    // was showing Notes — is waiting for its first listener.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _typingChanged();
      _takeSheetRequest();
      _takeFindRequest();
      // Once the frame's own focus moves have landed (the page it replaced
      // letting go, New task's add row), the pair's keys work at once.
      if (!widget.phone) scheduleMicrotask(_takeKeys);
    });
  }

  /// Takes the keyboard for the page, unless a field is being typed in.
  void _takeKeys() {
    if (!mounted) return;
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused?.findAncestorWidgetOfExactType<EditableText>() != null) {
      return;
    }
    _listFocus.requestFocus();
  }

  void _takeSheetRequest() {
    final request = widget.controller.sheetRequest.value;
    if (request == null || !mounted) return;
    widget.controller.sheetRequest.value = null;
    if (_inSheet) {
      final item = _tasks.read().byId(request.id);
      if (item != null) unawaited(_openTaskSheet(item));
      return;
    }
    setState(() => _sheetId = request.id);
  }

  @override
  void didUpdateWidget(TasksScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.addFocus != widget.addFocus) {
      oldWidget.addFocus.removeListener(_focusChanged);
      widget.addFocus.addListener(_focusChanged);
    }
    if (oldWidget.filter != widget.filter) {
      _tasks.forgetPair();
      _targetChosen = false;
      _review = null;
      _restOpen = false;
      _endVisit();
      _followFilter();
    }
  }

  /// A note picked in From notes is the note Today and Done go on showing.
  void _followFilter() {
    final id = widget.filter.noteId;
    if (id != null && id != _tasks.read().home?.id) {
      widget.notePanel?.follow(id);
    }
  }

  /// The note beside the list, in a window that has one.
  Note? _panelNote(TaskBoard board) {
    final panel = widget.notePanel;
    if (panel == null || widget.noteEditor == null || widget.phone) {
      return null;
    }
    final id = panel.noteIn(widget.filter, board);
    final note = id == null ? null : _tasks.notes.byId(id);
    return note == null || note.isTrashed || note.isHidden || note.isArchived
        ? null
        : note;
  }

  /// Shows the list's note beside it, as Show note in a note's menu asks.
  void showNote() => _showNote();

  /// Shows the note beside the list, taking the right edge from a task's
  /// Details or Kapy AI.
  void _showNote({String? noteId}) {
    setState(() => _sheetId = null);
    widget.onNoteShown?.call();
    widget.notePanel?.show(noteId: noteId);
  }

  void _hideNote() {
    widget.notePanel?.hide();
    _listFocus.requestFocus();
  }

  /// A window's Open in Notes for a task: its note, at the task's line.
  void _openInNotes(TaskItem item) {
    final open = widget.onOpenTask;
    open == null ? widget.onOpenNote(item.note.id) : open(item);
  }

  /// A task's mark: its note beside the list, at the task, the words
  /// washed for a moment. Without the panel, the note opens on its own page.
  void _openNoteAt(TaskItem item) {
    final panel = widget.notePanel;
    if (panel == null || widget.noteEditor == null || widget.phone) {
      final open = widget.onOpenTask;
      open == null ? widget.onOpenNote(item.note.id) : open(item);
      return;
    }
    setState(() => _sheetId = null);
    widget.onNoteShown?.call();
    panel.pointAt(item);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden) setState(_endVisit);
  }

  /// The Scaffold keeps the keyboard out of this page's insets, so a phone's
  /// add field reads them from the view, and rebuilds as they change.
  @override
  void didChangeMetrics() {
    if (widget.phone && _composing) setState(() {});
  }

  /// A visit ends when the app goes to the background or Today leaves for
  /// another view: the rows held in place settle, and the day starts over.
  void _endVisit() {
    _held.clear();
    _visitDay = _dayOf(_tasks.now());
  }

  static DateTime _dayOf(DateTime at) => DateTime(at.year, at.month, at.day);

  @override
  void dispose() {
    _opening?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_typingChanged);
    widget.controller.sheetRequest.removeListener(_takeSheetRequest);
    widget.controller.findRequest.removeListener(_takeFindRequest);
    _find.dispose();
    _findFocus.dispose();
    _listFocus.dispose();
    _pageFocus.dispose();
    widget.addFocus.removeListener(_focusChanged);
    if (widget.words == null) _words.dispose();
    _descriptionFocus.removeListener(_focusChanged);
    _descriptionFocus.dispose();
    _description.dispose();
    super.dispose();
  }

  void _focusChanged() => setState(() {});

  /// Whether a text field has the keys, where ← → and ↵ are the field's own
  /// and the pair's hints would promise what they do not do.
  bool _typing = false;

  static bool _typingNow() {
    final focused = FocusManager.instance.primaryFocus?.context;
    return focused != null &&
        (focused.widget is EditableText ||
            focused.findAncestorWidgetOfExactType<EditableText>() != null);
  }

  void _listFocusChanged() {
    final keyed = _listFocus.hasFocus && FocusRing.byKey;
    if (keyed != _keysOnList && mounted) setState(() => _keysOnList = keyed);
  }

  void _typingChanged() {
    final typing = _typingNow();
    if (typing != _typing && mounted) setState(() => _typing = typing);
  }

  TasksController get _tasks => widget.controller;
  String? get _noteId => widget.filter.noteId;

  List<TaskItem> _open(TaskBoard board) => _tasks.openIn(_noteId);

  /// The tasks whose note waits for a later day, which Later counts.
  List<TaskItem> _waiting(TaskBoard board) {
    final today = {for (final item in _open(board)) item.id};
    return [
      for (final item in board.openIn(_noteId))
        if (!today.contains(item.id)) item,
    ];
  }

  /// A phone's filter, from Filter in the ask bar's box or the Filtered
  /// chip (KAP-1000): Today, Done and each note, in a menu at the top of the
  /// page, with the one showing ticked.
  void openFilters() {
    if (!mounted || widget.onFilter == null) return;
    unawaited(_openFilters(_tasks.read()));
  }

  Future<void> _openFilters(TaskBoard board) async {
    final onFilter = widget.onFilter;
    final box = context.findRenderObject()! as RenderBox;
    final choices = taskFilterChoices(
      board: board,
      today: _tasks.openIn(null),
      labelOf: widget.labelOf,
    );
    final picked = await showKapyContextMenu<TaskFilter>(
      context: context,
      useRootNavigator: true,
      globalPosition: box.localToGlobal(const Offset(20, 8)),
      requestFocus: false,
      items: [
        for (final (index, choice) in choices.indexed) ...[
          if (index == 2) const PopupMenuDivider(height: 9),
          PopupMenuItem(
            key: ValueKey('tasks-filter-menu-${choice.key}'),
            value: choice.filter,
            height: 44,
            child: _FilterMenuRow(
              choice: choice,
              selected: choice.filter == widget.filter,
            ),
          ),
        ],
      ],
    );
    if (picked != null) onFilter?.call(picked);
  }

  TaskChoice get _choice => _tasks.choiceIn(_noteId);

  /// Choose again: every choice cleared, from the first pair.
  void chooseAgain() => _tasks.chooseAgain(noteId: _noteId);

  /// Done on Do now, from its button or ⌘↵.
  void completeDoNow() {
    if (widget.filter.done) return;
    if (_choice.stage case DoNowStage(
      :final item,
    ) when _tasks.canEdit(item.note)) {
      unawaited(_tasks.finish(item, noteId: _noteId));
    }
  }

  PairStage? get _pair => widget.filter.done
      ? null
      : switch (_choice.stage) {
          final PairStage pair => pair,
          _ => null,
        };

  /// ←: your choice so far stays, or the old task on show is kept. False
  /// when neither is showing.
  bool keepChoice() {
    if (_reviewing) {
      _keepOld();
      return true;
    }
    final pair = _pair;
    if (pair == null) return false;
    _tasks.keepChoice(pair);
    return true;
  }

  /// →: the next task becomes your choice so far, or the old task on show
  /// is removed.
  bool takeNext() {
    if (_reviewing) {
      unawaited(_removeOld());
      return true;
    }
    final pair = _pair;
    if (pair == null) return false;
    _tasks.takeNext(pair);
    return true;
  }

  /// esc: closes Find a task, or stops going through old tasks, which
  /// changes no task. False when neither is showing.
  bool stopReview() {
    if (_finding) {
      closeFind();
      return true;
    }
    if (!_reviewing) return false;
    _stopReview();
    return true;
  }

  /// ↵: stop choosing and start your pick so far, while Stop choosing shows;
  /// or stop going through old tasks.
  bool startEarly() {
    if (_reviewing) {
      _stopReview();
      return true;
    }
    final pair = _pair;
    if (pair == null) return false;
    _tasks.startWith(pair.left);
    return true;
  }

  String? get _addInto => _targetChosen ? _target : _noteId;

  Note? get _addTarget {
    final id = _addInto;
    return id == null ? null : _tasks.notes.byId(id);
  }

  void _takeFindRequest() {
    final request = widget.controller.findRequest.value;
    if (request == null || !mounted || widget.sheet) return;
    widget.controller.findRequest.value = null;
    openFind(request.text);
  }

  ScrollPosition? get _scroll {
    final page = _findPage.currentContext;
    return page == null ? null : Scrollable.maybeOf(page)?.position;
  }

  /// Find a task, from the bar's button, ⌘F, or Search's "Show all N in
  /// Tasks" with [text] in it.
  void openFind([String? text]) {
    if (!mounted || widget.sheet) return;
    if (!_finding) _findFrom = _scroll?.pixels;
    setState(() => _finding = true);
    _find.value = text == null
        ? _find.value.copyWith(
            selection: TextSelection(
              baseOffset: 0,
              extentOffset: _find.text.length,
            ),
          )
        : TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: text.length),
          );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _finding) _findFocus.requestFocus();
    });
  }

  /// Esc or ×: the page as it was before Find a task opened, or with [top]
  /// at its top, where Do now shows.
  void closeFind({bool top = false}) {
    if (!_finding) return;
    final back = top ? 0.0 : _findFrom;
    _find.clear();
    setState(() {
      _finding = false;
      _findFrom = null;
      _held.removeWhere((_, held) => held.$1.index >= _Part.found.index);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final scroll = _scroll;
      if (!mounted || back == null || scroll == null || !scroll.hasPixels) {
        return;
      }
      scroll.jumpTo(back.clamp(scroll.minScrollExtent, scroll.maxScrollExtent));
    });
    if (widget.phone) {
      _findFocus.unfocus();
    } else {
      _listFocus.requestFocus();
    }
  }

  /// Do now for [item], out of turn: whatever was on show waits for it.
  /// From Find a task, the page goes back to its top, where it shows.
  void _startNow(TaskItem item) {
    _tasks.makeDoNow(item);
    if (_finding) {
      closeFind(top: true);
      return;
    }
    _toTop();
  }

  /// The page back to its top, where the cards are.
  void _toTop() {
    final scroll = _scroll;
    if (scroll != null && scroll.hasPixels && scroll.pixels > 0) {
      unawaited(
        scroll.animateTo(
          0,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        ),
      );
    }
  }

  /// Adds what the composer holds: the words, with the description, time
  /// and note given, and keeps the note for the next one. With [now] it is
  /// Do now at once; otherwise it heads Just added, brought into view.
  Future<void> _add({bool now = false}) async {
    final words = _words.text;
    if (words.trim().isEmpty) return;
    final description = _description.text;
    final time = _addTime;
    final repeat = _addRepeat;
    _words.clear();
    _description.clear();
    setState(() {
      _addTime = null;
      _addRepeat = null;
    });
    if (_descriptionFocus.hasFocus) widget.addFocus.requestFocus();
    final id = await _tasks.add(
      words,
      noteId: _addInto,
      time: time,
      repeat: repeat,
      description: description,
    );
    if (!mounted) return;
    final item = id == null ? null : _tasks.read().byId(id);
    if (now && item != null) {
      setState(() => _washId = null);
      _startNow(item);
      return;
    }
    if (id != null) _tasks.noteAdded(id);
    setState(() => _washId = id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (id != null && _onCard(id)) {
        _toTop();
        return;
      }
      final row = _washKey.currentContext;
      if (row != null && _inSight(row)) return;
      if (row != null) {
        unawaited(
          Scrollable.ensureVisible(
            row,
            alignment: 0.2,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
          ),
        );
        return;
      }
      // Added where this page doesn't show it, as a note another filter
      // or a later day holds.
      Toast.show(context, 'Added to the end of the list');
    });
  }

  /// Whether the card on show holds [id]: a first task is Do now, a second
  /// one of the pair.
  bool _onCard(String id) =>
      !widget.filter.done &&
      switch (_choice.stage) {
        DoNowStage(:final item) => item.id == id,
        PairStage(:final left, :final right) => left.id == id || right.id == id,
        _ => false,
      };

  /// Whether a row shows whole on screen, above the keyboard and a phone's
  /// add field, so its wash alone says where a new task went.
  bool _inSight(BuildContext row) {
    final box = row.findRenderObject() as RenderBox?;
    final view = Scrollable.maybeOf(row)?.context.findRenderObject();
    if (box == null || view is! RenderBox) return true;
    final screen = MediaQueryData.fromView(View.of(row));
    final top = box.localToGlobal(Offset.zero).dy;
    final viewTop = view.localToGlobal(Offset.zero).dy;
    final fold = math.min(
      viewTop + view.size.height,
      screen.size.height - screen.viewInsets.bottom,
    );
    final cover = _composerKey.currentContext?.size?.height ?? 0;
    return top >= viewTop && top + box.size.height <= fold - cover;
  }

  /// Move: the note picker under [anchor], then the task goes to the note
  /// chosen. Returns its id there.
  Future<String?> _move(BuildContext anchor, TaskItem item) =>
      moveTaskToNote(anchor, _tasks, item, labelOf: widget.labelOf);

  /// What a task's sheet or panel offers beyond its own fields. [follow]
  /// keeps it on the task once a move or new words give it a new id.
  TaskActions _actionsFor(
    TaskItem item, {
    required VoidCallback close,
    required ValueChanged<String> follow,
  }) {
    final mine = _tasks.canEdit(item.note);
    final open = !item.line.done;
    return TaskActions(
      onDone: close,
      onOpenNote: () {
        close();
        // A window opens the note in Notes, as Open in Notes does; a phone
        // opens it at the task's line.
        widget.phone ? _openNoteAt(item) : _openInNotes(item);
      },
      onRemove: () {
        close();
        unawaited(deleteTask(context, _tasks, item));
      },
      onMove: _tasks.canMove(item)
          ? (anchor) => unawaited(
              _move(anchor, item).then((id) {
                if (id != null) follow(id);
              }),
            )
          : null,
      onDoNow: open && !item.doNow
          ? () {
              close();
              _tasks.makeDoNow(item);
            }
          : null,
      onMoveToEnd: mine && open
          ? () {
              close();
              _tasks.moveToEnd(item);
            }
          : null,
      onShowInCalendar: widget.onShowInCalendar,
      onMenu: (button) => unawaited(
        showTaskMenu(
          context,
          _under(button),
          item,
          _menuFor(
            _tasks.read(),
            item,
            upNext: null,
            onTick: mine ? () => _tick(item, null, 0) : null,
          ),
          phone: widget.phone,
        ),
      ),
    );
  }

  /// What a row's menu, its ⋮, a right-click or a long press, offers: the
  /// one task menu (KAP-1031), as the Calendar has it. [onTick] marks it
  /// done or not, as its box does. Do now's card leaves out the task's place
  /// in the list, which its own Not finished already sets ([doingNow]), and
  /// a card offers no Edit.
  List<List<TaskMenuChoice>> _menuFor(
    TaskBoard board,
    TaskItem item, {
    required bool? upNext,
    required VoidCallback? onTick,
    bool doingNow = false,
    bool card = false,
  }) => taskMenu(
    context,
    tasks: _tasks,
    item: item,
    place: TaskMenuPlace(
      phone: widget.phone,
      onTick: onTick,
      openTask: widget.phone || item.line.done ? null : () => _openSheet(item),
      showNote: () => _openNoteAt(item),
      openInNotes: () =>
          widget.phone ? widget.onOpenNote(item.note.id) : _openInNotes(item),
      edit: card ? null : () => setState(() => _editingId = item.id),
      upNext: upNext,
      doingNow: doingNow,
    ),
  );

  /// Where a menu opens under [button]: its bottom left.
  static Offset _under(BuildContext button) {
    final box = button.findRenderObject() as RenderBox?;
    return box?.localToGlobal(box.size.bottomLeft(Offset.zero)) ?? Offset.zero;
  }

  /// A card's task menu at [at], from a right-click, the menu key or a long
  /// press on Do now or on a side of Which is more important?, with what a
  /// row's menu offers for it.
  void _cardMenu(
    TaskBoard board,
    TaskItem item,
    Offset at, {
    required VoidCallback? onTick,
    bool doingNow = false,
  }) => unawaited(
    showTaskMenu(
      context,
      at,
      item,
      _menuFor(
        board,
        item,
        upNext: false,
        onTick: onTick,
        doingNow: doingNow,
        card: true,
      ),
      phone: widget.phone,
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.controller, widget.notePanel]),
    builder: (context, _) {
      _tasks.waits = taskWaitsToday(context, _tasks, widget.displayTime);
      final board = _tasks.read();
      final onFilter = widget.onFilter;
      // While a filter narrows a phone's list, a chip over it says so,
      // opens the filters, and clears them.
      final filtered =
          !widget.phone ||
              widget.sheet ||
              onFilter == null ||
              widget.filter == const TaskFilter.all()
          ? null
          : Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: PhoneFilteredChip(
                  list: 'tasks',
                  label: _filterLabel(board),
                  onOpen: () => unawaited(_openFilters(board)),
                  onClear: () => onFilter(const TaskFilter.all()),
                ),
              ),
            );
      final page = LayoutBuilder(
        builder: (context, constraints) {
          final phone = widget.phone;
          // Details push only the right end in. The left edge stays where
          // the centred column's was, so nothing under the pointer moves
          // sideways.
          final column = _columnIn(constraints.maxWidth);
          final pushed = phone ? null : _listBeside;
          final room = widget.sheet ? 0.0 : PhoneBarRoom.of(context);
          final width = phone
              ? math.max(0.0, constraints.maxWidth - 42)
              : pushed ?? column;
          final list = SingleChildScrollView(
            controller: widget.scrollController,
            padding: EdgeInsets.only(
              top: phone ? 0 : 20,
              bottom: room > 0
                  ? room + 16
                  : phone
                  ? 120
                  : math.max(48, KapyBarRoom.of(context)),
            ),
            child: Column(
              key: _findPage,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!_finding) ?filtered,
                Align(
                  alignment: Alignment.topLeft,
                  child: Padding(
                    padding: EdgeInsets.only(
                      left:
                          (constraints.maxWidth -
                              (pushed == null ? width : column)) /
                          2,
                    ),
                    child: SizedBox(
                      key: const ValueKey('task-list'),
                      width: width,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_finding)
                            _FindRow(
                              phone: phone,
                              controller: _find,
                              focus: _findFocus,
                              onClose: closeFind,
                            ),
                          BackForwardSlide(
                            child: _find.text.trim().isNotEmpty
                                ? Focus(
                                    focusNode: _listFocus,
                                    onKeyEvent: _listKey,
                                    child: _results(board),
                                  )
                                : widget.filter.done
                                ? _done(board)
                                : Focus(
                                    focusNode: _listFocus,
                                    onKeyEvent: _listKey,
                                    child: _today(board),
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
          final scroll = phone && !widget.sheet
              ? SafeArea(
                  top: false,
                  bottom: room == 0,
                  left: false,
                  right: false,
                  child: FadingFoot(child: list),
                )
              : list;
          if (!_blank(board)) return scroll;
          return Stack(
            fit: StackFit.expand,
            children: [
              scroll,
              Positioned.fill(
                child: IgnorePointer(
                  child: Padding(
                    padding: EdgeInsets.only(bottom: 40 + room),
                    child: const Center(
                      child: _NoTasks('No tasks yet', blank: true),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      );
      final details = _detailsOf(board);
      final addable = switch (_addTarget) {
        final target? => _tasks.canEdit(target),
        null => true,
      };
      if (widget.phone && widget.sheet && addable) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: page),
            _composer(context, board),
          ],
        );
      }
      if (widget.phone && !widget.sheet && !widget.filter.done && addable) {
        return Stack(
          fit: StackFit.passthrough,
          children: [
            page,
            Positioned(
              left: 0,
              right: 0,
              // Over the keyboard while it is up; without one, as with a
              // hardware keyboard, clear of the floating bar and its +.
              bottom:
                  MediaQueryData.fromView(View.of(context)).viewInsets.bottom >
                      0
                  ? 0
                  : MediaQuery.paddingOf(context).bottom,
              child: _composer(context, board),
            ),
          ],
        );
      }
      if (widget.phone) return NoteDotCounts(board: board, child: page);
      final panel = widget.notePanel;
      final note = _panelNote(board);
      return NoteDotCounts(
        board: board,
        child: LayoutBuilder(
          builder: (context, box) {
            // Under a Mac's row across the window, the body starts under the
            // list's pane too, and the page past it ([PageStart]).
            final start = PageStart.of(context);
            final room = box.maxWidth - start;
            // By the page's width once the list has settled, so the task
            // keeps its place while the list slides.
            _onePage = onePage(
              context,
              box.maxWidth - PageStart.settledOf(context),
              was: _onePage,
            );
            final noteAsked =
                panel != null &&
                note != null &&
                panel.shown &&
                !KapyAiDock.isOpenBeside(context);
            final noteBeside =
                panel != null &&
                noteAsked &&
                room - panel.width >= _listBesideNote;
            // The list's centred column. Where Details push it, only its
            // right end comes in, 24 clear of the panel, and its left edge
            // stays. That holds while it keeps at least 420 at normal text,
            // more at larger text by the same measure a page uses for one
            // column. Narrower, the details take the page. Where the panel
            // already stands clear of the column, and with a note open
            // beside the list, the list stays as it is. No panel lies over
            // the list.
            final listColumn = _columnIn(room);
            final pushed = room - _detailsWidth - 24 - (room - listColumn) / 2;
            final clear =
                details != null && _pageRoomBeside(room, _detailsWidth);
            final noteHolds = details != null && noteBeside;
            final canKeep =
                details != null &&
                !noteHolds &&
                !clear &&
                pushed >= _listLeast(context);
            final taken =
                box.hasBoundedHeight &&
                (_onePage ||
                    (details != null && !noteHolds && !clear && !canKeep));
            // Under a taken page the list stays at its centred width, so
            // the way back finds it where it was.
            _listBeside = !taken && canKeep ? pushed : null;
            final keysTaken = taken && details != null;
            if (keysTaken != _taken) {
              _taken = keysTaken;
              // The keys go over with the task, and back with it.
              if (_listFocus.hasFocus || _pageFocus.hasFocus) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  (keysTaken ? _pageFocus : _listFocus).requestFocus();
                });
              }
            }
            // One panel holds the right edge at a time. A task's Details or Kapy
            // AI, opened over the note, take it while they are open, and the
            // note comes back as they close.
            final noteShown = noteAsked && details == null;
            // A task's Details stand in a column at the right edge: in the
            // note's place, clear of the list's column, or having pushed the
            // list's right end in. Narrower than the list can keep, they
            // take the page.
            final inNotesPlace = !taken && details != null && noteBeside;
            final column =
                !taken && details != null && (inNotesPlace || clear || canKeep);
            final columnWidth = panel != null && inNotesPlace
                ? panel.width
                : _detailsWidth;
            final toolbar = widget.toolbar;
            // In a page of one column the task takes the page under the bar,
            // the list kept as it was under it for the way back. The page
            // stands in the same place either side of the line, so a window
            // dragged across it keeps the list where it was.
            final shown = !box.hasBoundedHeight
                ? page
                : _takesSecondClick(
                    PageTaken(
                      paneKey: const ValueKey('task-page-pane'),
                      pane: taken && details != null
                          ? _pagePane(details)
                          : null,
                      under: page,
                    ),
                    over: taken,
                  )!;
            final main = KeyedSubtree(
              key: _mainKey,
              child: TaskNoteScope(
                available: note != null,
                shown: noteShown,
                onShow: () => _showNote(),
                onToggle: noteShown ? _hideNote : () => _showNote(),
                child: toolbar == null
                    ? PastPane(child: shown)
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: EdgeInsets.only(
                              right: column && !inNotesPlace ? columnWidth : 0,
                            ),
                            child: toolbar,
                          ),
                          Expanded(child: PastPane(child: shown)),
                        ],
                      ),
              ),
            );
            // The page is read first and the task after it, wherever its
            // panel stands.
            final editor = details == null || taken
                ? null
                : Semantics(
                    container: true,
                    sortKey: const OrdinalSortKey(1),
                    child: TaskEditor(
                      key: ValueKey(details.id),
                      item: details,
                      tasks: _tasks,
                      images: widget.images,
                      onRenamed: (id) => setState(() => _sheetId = id),
                      actions: _actionsFor(
                        details,
                        close: () => setState(() => _sheetId = null),
                        follow: (id) => setState(() => _sheetId = id),
                      ),
                    ),
                  );
            final listed = panel != null && note != null && noteShown
                ? SidePanelDock(
                    beside: noteBeside,
                    width: panel.width,
                    minWidth: LayoutPrefs.minTaskNoteWidth,
                    maxWidth: LayoutPrefs.maxTaskNoteWidth,
                    onWidthChanged: (width) => panel.width = width,
                    resizeLabel: 'Resize note',
                    onDismiss: _hideNote,
                    overlayKey: const ValueKey('task-note-overlay'),
                    panel: TaskNotePanel(
                      note: note,
                      editor: widget.noteEditor!(
                        note,
                        panel.editorKey(note.id),
                      ),
                      onOpenInNotes: () => widget.onOpenNote(note.id),
                      onClose: _hideNote,
                    ),
                    child: main,
                  )
                : main;
            // A click on a task still in view opens that one, and a second
            // click on it changes its words, including one that lands on the
            // panel as it takes the row's right end. Given all the height it
            // asks for, as inside a scroll view, the page has no edge to
            // hold a panel at, and stands alone.
            if (!box.hasBoundedHeight) {
              _detailsFill = false;
              _listBeside = null;
              return listed;
            }
            _detailsFill = details != null && taken;
            final body = Stack(
              fit: StackFit.expand,
              children: [
                Semantics(
                  container: true,
                  sortKey: const OrdinalSortKey(0),
                  child: !column
                      ? listed
                      : inNotesPlace
                      ? Padding(
                          padding: EdgeInsets.only(right: columnWidth),
                          child: listed,
                        )
                      : clear
                      ? ClipRect(clipper: RightCut(columnWidth), child: listed)
                      : listed,
                ),
                if (column && editor != null)
                  Positioned(
                    top: 0,
                    right: 0,
                    bottom: 0,
                    width: columnWidth,
                    child: canKeep ? _coveredStrip(editor) : editor,
                  ),
              ],
            );
            // Escape anywhere in the page or the note puts the note away, once
            // whatever had the key first, a menu or Details, has let it go.
            return Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: (node, event) {
                if (!noteShown ||
                    event is! KeyDownEvent ||
                    event.logicalKey != LogicalKeyboardKey.escape) {
                  return KeyEventResult.ignored;
                }
                _hideNote();
                return KeyEventResult.handled;
              },
              child: body,
            );
          },
        ),
      );
    },
  );

  void _openSheet(TaskItem item) {
    if (_inSheet) {
      unawaited(_openTaskSheet(item));
      return;
    }
    setState(() {
      _sheetId = item.id;
      _sheetIndex = _open(_tasks.read()).indexWhere((row) => row.id == item.id);
      _keysOnList = FocusRing.byKey;
    });
    // The keys go with the task where it takes the page.
    (_onePage ? _pageFocus : _listFocus).requestFocus();
  }

  /// [item]'s pane over the page in a page of one column: the editor
  /// Calendar's pane shows a task in, under the same way back, which Esc
  /// takes too, back to the list where it was.
  Widget _pagePane(TaskItem item) {
    void back() {
      setState(() => _sheetId = null);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _listFocus.requestFocus();
      });
    }

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): back},
      child: Focus(
        focusNode: _pageFocus,
        onKeyEvent: _pageKey,
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: CalendarDetails.width),
            child: TaskEditor(
              key: ValueKey(item.id),
              item: item,
              tasks: _tasks,
              images: widget.images,
              back: (label: 'Tasks', onBack: back),
              onRenamed: (id) => setState(() => _sheetId = id),
              actions: _actionsFor(
                item,
                close: back,
                follow: (id) => setState(() => _sheetId = id),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Whether a task opens in its sheet rather than the panel: on a phone,
  /// and on a touch screen laid out as a window, an iPad or a phone on its
  /// side, which has no panel beside the list.
  bool get _inSheet => widget.phone || !EditorMetrics.page;

  /// A phone's Task sheet (Phone 1), over the list and its bar. It follows
  /// the task as it is changed, here or in its note, and closes once the
  /// task has gone.
  Future<void> _openTaskSheet(TaskItem item) => showTaskSheet(
    context,
    tasks: _tasks,
    item: item,
    images: widget.images,
    actionsFor: (current, {required close, required follow}) {
      final actions = _actionsFor(current, close: close, follow: follow);
      return TaskActions(
        onDone: actions.onDone,
        onOpenNote: actions.onOpenNote,
        onRemove: actions.onRemove,
        onMove: actions.onMove,
        onDoNow: actions.onDoNow,
        onMoveToEnd: actions.onMoveToEnd,
        onMenu: actions.onMenu,
        onShowInCalendar: switch (widget.onShowInCalendar) {
          final show? => (day) {
            close();
            show(day);
          },
          null => null,
        },
      );
    },
  );

  /// The end of changing a row's words in place: [words] written, or with
  /// null left as they were. The open task follows a new id.
  void _endEdit(TaskItem item, String? words) {
    setState(() => _editingId = null);
    _listFocus.requestFocus();
    if (words == null) return;
    unawaited(
      _tasks.setWords(item, words).then((id) {
        if (id != null && mounted && _sheetId == item.id) {
          setState(() => _sheetId = id);
        }
      }),
    );
  }

  /// The arrows and Space on the task that takes the page, as on the list
  /// beside it; Esc goes back through the pane's way back.
  KeyEventResult _pageKey(FocusNode node, KeyEvent event) {
    if (!node.hasPrimaryFocus ||
        event is! KeyDownEvent ||
        event.logicalKey == LogicalKeyboardKey.escape ||
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      return KeyEventResult.ignored;
    }
    return _taskKey(event);
  }

  KeyEventResult _listKey(FocusNode node, KeyEvent event) {
    if (!_reviewing && TaskUndo.isUndoKey(event) && TaskUndo.undo()) {
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent &&
        _reviewing &&
        event.logicalKey == LogicalKeyboardKey.keyZ &&
        (AppPlatform.isMacOS
            ? HardwareKeyboard.instance.isMetaPressed
            : HardwareKeyboard.instance.isControlPressed) &&
        !HardwareKeyboard.instance.isShiftPressed) {
      if (_review!.past.isNotEmpty) unawaited(_undoOld());
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent || _sheetId == null) {
      return KeyEventResult.ignored;
    }
    if (!_listFocus.hasFocus) return KeyEventResult.ignored;
    return _taskKey(event);
  }

  /// A key for the open task from the list or the task taking the page.
  KeyEventResult _taskKey(KeyEvent event) {
    final open = _open(_tasks.read());
    if (open.isEmpty) return KeyEventResult.ignored;
    // Where the sheet's task sits now: after Space marks it done it leaves the
    // open list, and the arrows go on from where it was.
    final shown = open.indexWhere((row) => row.id == _sheetId);
    final index = shown >= 0 ? shown : _sheetIndex.clamp(0, open.length - 1);
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      setState(() => _sheetId = null);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown ||
        event.logicalKey == LogicalKeyboardKey.arrowUp) {
      final next = event.logicalKey == LogicalKeyboardKey.arrowDown
          ? (index + 1).clamp(0, open.length - 1)
          : (index - 1).clamp(0, open.length - 1);
      setState(() {
        _sheetIndex = next;
        _sheetId = open[next].id;
        _keysOnList = true;
      });
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      if (_tasks.canEdit(open[index].note)) {
        setState(() => _editingId = open[index].id);
      }
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.space) {
      if (!_tasks.canEdit(open[index].note)) return KeyEventResult.handled;
      unawaited(
        tickTask(context, _tasks, open[index], done: !open[index].line.done),
      );
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// The task whose details are open beside the list, while it is still on
  /// the board.
  TaskItem? _detailsOf(TaskBoard board) {
    final id = _sheetId;
    if (id == null || !EditorMetrics.page) return null;
    for (final candidate in [...board.open, ...board.done]) {
      if (candidate.id == id) return candidate;
    }
    return null;
  }

  String? _labelOf(TaskBoard board, TaskItem item) =>
      board.isHome(item) ? null : widget.labelOf(item.note);

  /// A row's note name, left off in a note's own view where every row is
  /// that note's.
  String? _rowLabelOf(TaskBoard board, TaskItem item) =>
      item.note.id == _noteId ? null : _labelOf(board, item);

  /// A task's row. A row in [part] of Today holds its place once ticked or
  /// unticked, so nothing moves under the pointer; an evening card's rows
  /// pass no part. A pick's dot shows only with [marks], where picks and
  /// the rest are in view together.
  Widget _row(
    TaskBoard board,
    TaskItem item, {
    _Part? part,
    int index = 0,
    bool marks = true,
    bool doNowShown = false,
    String? day,
  }) {
    final done = item.line.done;
    final onTick = _tasks.canEdit(item.note)
        ? () => _tick(item, part, index)
        : null;
    // Out of turn: Do now for any open task of today's list.
    final onDoNow = done || item.doNow || (_tasks.waits?.call(item) ?? false)
        ? null
        : () => _startNow(item);
    final menu = _menuFor(
      board,
      item,
      upNext: part == _Part.upNext,
      onTick: onTick,
    );
    final key = item.id == _washId ? _washKey : ValueKey(item.id);
    final picked = marks && part == _Part.upNext && !done;
    if (widget.phone) {
      return _PhoneTaskRow(
        key: key,
        item: item,
        done: done,
        now: _tasks.now(),
        picked: picked,
        label: _labelOf(board, item),
        ownNote: item.note.id == _noteId,
        wash: item.id == _washId,
        menu: menu,
        onTick: onTick,
        onDoNow: doNowShown ? onDoNow : null,
        day: day,
        onOpen: () => _openSheet(item),
      );
    }
    return _TaskRow(
      key: key,
      item: item,
      done: done,
      picked: picked,
      now: _tasks.now(),
      label: _rowLabelOf(board, item),
      wash: item.id == _washId,
      chosen: _keysOnList && _listFocus.hasFocus && item.id == _sheetId,
      menu: menu,
      onTick: onTick,
      onDoNow: onDoNow,
      doNowShown: doNowShown,
      day: day,
      editing: item.id == _editingId,
      // Over the whole page, the Details a double-click's first click
      // opened put themselves away, so the words change in view.
      onEdit: onTick == null ? null : () => _editInPlace(item.id),
      onEdited: (words) => _endEdit(item, words),
      onOpen: (rect) {
        _openSheet(item);
        if (onTick == null) return;
        _openedRect = rect;
        _openedBy = item.id;
        _opening?.cancel();
        _opening = Timer(kDoubleTapTimeout, () {
          if (mounted) setState(() {});
        });
      },
    );
  }

  /// Changes a row's words where they are. Over the whole page, the Details
  /// a double-click's first click opened put themselves away, so the words
  /// change in view.
  void _editInPlace(String id) {
    _opening?.cancel();
    setState(() {
      _editingId = id;
      if (_detailsFill && _sheetId == id) _sheetId = null;
    });
  }

  /// [editor] in the column that has pushed the list's right end in. A
  /// second click on the strip of the opened row the panel has just covered
  /// edits that row; everywhere else on the panel a click works at once.
  /// The strip stays wrapped after that window, so the timer's rebuild does
  /// not throw away a menu the panel has open. Where the panel stood clear
  /// or in the note's place, nothing is swallowed.
  Widget _coveredStrip(Widget editor) {
    final id = _openedBy;
    final row = _openedRect;
    if (id == null || row == null) return editor;
    final live = _opening?.isActive ?? false;
    return _CoveredRowStrip(
      row: row,
      onSecond: live ? () => _editInPlace(id) : null,
      child: editor,
    );
  }

  /// [editor] over the page, where a click that lands on it as it opens is a
  /// double-click's second on the row that opened it. Unless it is [over]
  /// the page, clicks reach what's under as ever.
  Widget? _takesSecondClick(Widget? editor, {bool over = true}) {
    if (editor == null) return null;
    final opening = over && (_opening?.isActive ?? false);
    final id = _openedBy;
    return Listener(
      onPointerDown: opening && id != null ? (_) => _editInPlace(id) : null,
      child: AbsorbPointer(absorbing: opening, child: editor),
    );
  }

  bool get _reviewing => _review != null && !widget.filter.done;

  /// The old tasks in the list, oldest question first: the ones untouched
  /// for two weeks, in list order. Do now never asks.
  List<TaskItem> _old(List<TaskItem> open) => [
    for (final item in open)
      if (taskIsStale(item, _tasks.now())) item,
  ];

  /// Whether the line offering to go through old tasks keeps quiet, for a
  /// while after the last round was stopped or finished on this device.
  bool get _oldQuiet {
    final asked = widget.prefs.oldTasksAsked;
    return asked != null && _tasks.now().difference(asked) < _oldTasksQuiet;
  }

  void _startReview(List<TaskItem> old) {
    setState(() => _review = _Review(old));
    if (!widget.phone) _listFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final card = _reviewKey.currentContext;
      if (!mounted || card == null) return;
      unawaited(
        Scrollable.ensureVisible(
          card,
          duration: const Duration(milliseconds: 200),
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        ),
      );
    });
  }

  /// The old task the round shows now, and its place in the round: the
  /// next one still open, past any finished or removed elsewhere meanwhile.
  (int, TaskItem)? _reviewItem(TaskBoard board) {
    final review = _review;
    if (review == null) return null;
    for (var at = review.at; at < review.items.length; at++) {
      final asked = review.items[at];
      // An edit above a task's line can give it a new id; its note and
      // anchor still find it.
      final item =
          board.byId(asked.id) ??
          board.open
              .where(
                (open) =>
                    open.note.id == asked.note.id &&
                    open.entry.anchor == asked.entry.anchor,
              )
              .firstOrNull;
      if (item != null && !item.line.done) return (at, item);
    }
    return null;
  }

  void _keepOld() {
    final shown = _reviewItem(_tasks.read());
    if (shown == null) return _finishReview();
    final (at, item) = shown;
    _tasks.keep(item);
    _answered(_Answer(item.id, at, removed: false));
  }

  Future<void> _removeOld() async {
    final shown = _reviewItem(_tasks.read());
    if (shown == null) return _finishReview();
    final (at, item) = shown;
    final answer = _Answer(item.id, at, removed: true)
      ..noteId = item.note.id
      ..words = item.words;
    // Undo is there at once, even before the line has gone.
    final removing = _tasks.remove(item);
    answer.undo = () async => (await removing)?.call();
    _answered(answer);
    await removing;
  }

  void _answered(_Answer answer) {
    final review = _review!;
    setState(() {
      review.past.add(answer);
      review.at = answer.at + 1;
    });
    if (_reviewItem(_tasks.read()) == null) _finishReview();
  }

  /// Back one answer: a removed task's line goes back where it was, and the
  /// card shows that task again. A kept task stays kept, since its keeping
  /// has already reached the other devices, and can be answered again.
  Future<void> _undoOld() async {
    final review = _review;
    if (review == null || review.past.isEmpty) return;
    final answer = review.past.removeLast();
    setState(() => review.at = answer.at);
    final undo = answer.undo;
    if (undo == null) return;
    await undo();
    // The line put back is a task with a new id; the round asks about it in
    // the old one's place.
    for (final back in _tasks.read().open) {
      if (back.note.id == answer.noteId && back.words == answer.words) {
        if (mounted) setState(() => review.items[answer.at] = back);
        return;
      }
    }
  }

  void _stopReview() {
    widget.prefs.oldTasksAsked = _tasks.now();
    setState(() => _review = null);
  }

  void _finishReview() {
    final review = _review;
    if (review == null) return;
    final removed = review.past.where((answer) => answer.removed).length;
    final kept = review.past.length - removed;
    // The card goes with the last answer, so the toast takes its Undo.
    final last = review.past.lastOrNull;
    final undo = last != null && last.removed ? last.undo : null;
    widget.prefs.oldTasksAsked = _tasks.now();
    setState(() => _review = null);
    Toast.show(
      context,
      switch ((kept, removed)) {
        (0, 0) => 'That’s all of them',
        (_, 0) => 'That’s all of them. You kept $kept.',
        (0, _) => 'That’s all of them. You removed $removed.',
        _ => 'That’s all of them. You kept $kept and removed $removed.',
      },
      action: undo == null ? null : 'Undo',
      onAction: undo == null ? null : () => unawaited(undo()),
    );
  }

  /// A phone's Tasks page with nothing on it: no Today line, only "No tasks
  /// yet" in the middle of the page (2O5P-0).
  bool _blank(TaskBoard board) =>
      widget.phone &&
      !widget.sheet &&
      !_finding &&
      !widget.filter.done &&
      _open(board).isEmpty &&
      _waiting(board).isEmpty &&
      !board.done.any(
        (item) =>
            (_noteId == null || item.note.id == _noteId) &&
            !item.doneAt!.isBefore(_visitDay),
      );

  Widget _today(TaskBoard board) {
    if (_blank(board)) return const SizedBox.shrink();
    final ink = TaskInk.of(context);
    final phone = widget.phone;
    final now = _tasks.now();
    final open = _open(board);
    // A phone narrowed to a note names it over the list, the way into it.
    final titleNote = phone && !widget.sheet && _noteId != board.home?.id
        ? _tasks.notes.byId(_noteId)
        : null;
    final finished = [
      for (final item in board.done)
        if ((_noteId == null || item.note.id == _noteId) &&
            !item.doneAt!.isBefore(_visitDay))
          item,
      for (final item in _repeatTicks(board))
        if (!open.any((live) => live.id == item.id)) item,
    ]..sort((a, b) => a.doneAt!.compareTo(b.doneAt!));
    final choice = _choice;
    final stage = choice.stage;
    String? labelOf(TaskItem item) => _labelOf(board, item);
    // The cards' own tasks; the evening's rows give way to Just added.
    final carded = <String>{
      ...switch (stage) {
        PairStage(:final left, :final right) => [left.id, right.id],
        DoNowStage(:final item) => [item.id],
        _ => const <String>[],
      },
    };
    final onStage = <String>{
      ...carded,
      if (stage case EveningStage(:final left)) ...[
        for (final item in left) item.id,
      ],
    };
    List<(int, TaskItem)> shown(
      Iterable<TaskItem> live,
      _Part part, [
      Set<String>? staged,
    ]) => [
      for (final (index, item) in _place(
        board,
        live,
        part,
        staged ?? onStage,
      ).indexed)
        (index, item),
    ];
    // Just added, newest first, apart from the list so none shows twice.
    final justAdded = widget.sheet
        ? const <(int, TaskItem)>[]
        : shown(
            _tasks.justAddedIn(_noteId).where((i) => !carded.contains(i.id)),
            _Part.justAdded,
            carded,
          );
    final apart = {for (final (_, item) in justAdded) item.id};
    bool listed(TaskItem item) => !apart.contains(item.id);
    final upNext = shown(choice.upNext.where(listed), _Part.upNext);
    final rest = shown(choice.rest.where(listed), _Part.rest);
    final done = shown(finished.where(listed), _Part.done);
    final waiting = _waiting(board);
    // Up next is what comes next: the picks, then the list, then what was
    // ticked today. The first few show; the rest fold under one line.
    final coming = [
      for (final (index, item) in upNext) (_Part.upNext, index, item),
      for (final (index, item) in rest) (_Part.rest, index, item),
      for (final (index, item) in done) (_Part.done, index, item),
    ];
    final shownRows = _upNextShown;
    final inView = _restOpen ? coming : coming.take(shownRows);
    final marks =
        inView.any((row) => row.$1 == _Part.upNext) &&
        inView.any((row) => row.$1 == _Part.rest);
    final old = _old(open);
    final reviewed = _reviewing ? _reviewItem(board) : null;
    final offer = old.isNotEmpty && _review == null && !_oldQuiet;
    // "Up next" heads what is still to do; over only today's done tasks the
    // offer stands alone, and with neither the list keeps its gap.
    final toDo = coming.any((row) => row.$1 != _Part.done);
    final headed = toDo || offer;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (phone)
          _PhoneTodayTitle(
            now: now,
            done: finished.length,
            total: finished.length + open.length,
            sheet: widget.sheet,
            note: titleNote == null ? null : widget.labelOf(titleNote),
            onOpenNote: titleNote == null
                ? null
                : () => widget.onOpenNote(titleNote.id),
            onNoteMenu: titleNote == null || widget.onNoteMenu == null
                ? null
                : (at) => widget.onNoteMenu!(context, titleNote, at),
          ),
        if (!widget.sheet) ...[
          if (_addTarget case final target? when !_tasks.canEdit(target))
            Padding(
              key: const ValueKey('tasks-add-view-only'),
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
              child: Text(
                'You can view this note, not change it.',
                style: TextRole.body.inColor(ink.quiet, touch: false),
              ),
            )
          else if (!phone && !_finding)
            _addRow(board),
        ],
        const SizedBox(height: 12),
        switch (stage) {
          EmptyStage() => Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
            child: _NoTasks(
              done.isNotEmpty ? 'Nothing left to do today.' : 'No tasks yet',
              phone: phone,
              detail: done.isNotEmpty || phone
                  ? null
                  : 'Type one above, or add a checklist to any note.',
            ),
          ),
          PairStage() => TaskPairCard(
            pair: stage,
            now: now,
            labelOf: labelOf,
            justDone: _tasks.justDone,
            phone: phone,
            keysWork: !_typing,
            onKeep: () => _tasks.keepChoice(stage),
            onTake: () => _tasks.takeNext(stage),
            onStart: () => _tasks.startWith(stage.left),
            onMenu: (item, at) => _cardMenu(
              board,
              item,
              at,
              onTick: _tasks.canEdit(item.note)
                  ? () => _tick(item, null, 0)
                  : null,
            ),
          ),
          DoNowStage(:final item) => TaskDoNowCard(
            item: item,
            label: labelOf(item),
            images: widget.images,
            phone: phone,
            now: now,
            doneShortcut: doneShortcutLabel,
            onOpen: () => _openSheet(item),
            onNotFinished: () => _tasks.notFinished(item, noteId: _noteId),
            onDone: _tasks.canEdit(item.note)
                ? () => unawaited(_tasks.finish(item, noteId: _noteId))
                : null,
            onMenu: (at) => _cardMenu(
              board,
              item,
              at,
              doingNow: true,
              onTick: _tasks.canEdit(item.note)
                  ? () => unawaited(_tasks.finish(item, noteId: _noteId))
                  : null,
            ),
          ),
          EveningStage(:final left) => TaskEveningCard(
            finished: finished.length,
            phone: phone,
            onKeepGoing: _tasks.keepGoing,
            left: [
              for (final item in left)
                if (listed(item)) _row(board, item),
            ],
          ),
        },
        if (stage is EveningStage && finished.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TaskFinishedLine(
              count: finished.length,
              onPressed: widget.onOpenDone,
            ),
          ),
        if (justAdded.isNotEmpty) ...[
          _Heading('Just added', phone: phone, start: 14),
          _PhoneRows(
            key: const ValueKey('tasks-just-added'),
            phone: phone,
            rows: [
              for (final (index, item) in justAdded)
                _row(
                  board,
                  item,
                  part: _Part.justAdded,
                  index: index,
                  doNowShown: true,
                ),
            ],
          ),
        ],
        if (coming.isNotEmpty || reviewed != null) ...[
          if (headed)
            _UpNextHeading(
              phone: phone,
              titled: toDo,
              old: offer ? old.length : 0,
              onGoThrough: () => _startReview(old),
            )
          else
            const SizedBox(height: 12),
          if (reviewed case (final at, final item))
            Padding(
              key: _reviewKey,
              padding: EdgeInsets.only(top: phone ? 4 : 2, bottom: 8),
              child: TaskReviewCard(
                item: item,
                label: labelOf(item),
                now: now,
                place: at + 1,
                total: _review!.items.length,
                canChange: _tasks.canEdit(item.note),
                phone: phone,
                keysWork: !_typing,
                onKeep: _keepOld,
                onRemove: () => unawaited(_removeOld()),
                onUndo: _review!.past.isEmpty
                    ? null
                    : () => unawaited(_undoOld()),
                onStop: _stopReview,
              ),
            ),
          _PhoneRows(
            phone: phone,
            rows: [
              for (final (part, index, item) in coming.take(shownRows))
                _row(board, item, part: part, index: index, marks: marks),
            ],
          ),
          if (coming.length > shownRows) ...[
            _MoreLine(
              count: coming.length - shownRows,
              open: _restOpen,
              phone: phone,
              onToggle: () => setState(() => _restOpen = !_restOpen),
            ),
            if (_restOpen)
              _PhoneRows(
                phone: phone,
                rows: [
                  for (final (part, index, item) in coming.skip(shownRows))
                    _row(board, item, part: part, index: index, marks: marks),
                ],
              ),
          ],
        ],
        if (waiting.isNotEmpty) ...[
          _Heading('Later', phone: phone),
          _LaterRow(
            waiting: waiting,
            phone: phone,
            onOpenNote: widget.onOpenNote,
          ),
        ],
      ],
    );
  }

  /// [live]'s rows for [part] of Today, with the rows held on this visit back
  /// in the places they held, as they are now. A held task that the pair or
  /// Do now shows stays there instead.
  List<TaskItem> _place(
    TaskBoard board,
    Iterable<TaskItem> live,
    _Part part,
    Set<String> staged,
  ) {
    // Find a task holds its rows apart from Today's.
    bool finding(_Part at) => at.index >= _Part.found.index;
    final rows = [
      for (final item in live)
        if (_held[item.id] case final held
            when held == null || finding(held.$1) != finding(part))
          item,
    ];
    final held = [
      for (final MapEntry(key: id, value: (at, index)) in _held.entries)
        if (at == part) (index, id),
    ]..sort((a, b) => a.$1 - b.$1);
    for (final (index, id) in held) {
      final item = board.byId(id);
      if (item == null || staged.contains(id)) continue;
      rows.insert(math.min(index, rows.length), item);
    }
    return rows;
  }

  /// The repeating tasks ticked on this visit's day, each struck in Today
  /// as a task ticked today is until the day ends, while the task itself
  /// waits for its next date.
  List<TaskItem> _repeatTicks(TaskBoard board) => [
    for (final item in board.openIn(_noteId))
      if (item.entry.repeating != null)
        if (_latestTick(item.entry.ticks) case (
          _,
          final at,
        ) when !DateTime.fromMillisecondsSinceEpoch(at).isBefore(_visitDay))
          TaskItem(
            entry: item.entry.copyWith(doneAt: Stamped(at, at)),
            note: item.note,
            words: item.words,
            line: TaskLine(
              start: item.line.start,
              end: item.line.end,
              textStart: item.line.textStart,
              done: true,
            ),
            details: item.details,
          ),
  ];

  /// The day and moment of the latest tick in [ticks] that stands.
  static (DateTime, int)? _latestTick(Map<String, int> ticks) {
    final days = takenDays(ticks);
    if (days.isEmpty) return null;
    return (days.last, ticks[dayKey(days.last)]!);
  }

  void _tick(TaskItem item, _Part? part, int index) {
    item.line.done ? Haptics.unticked() : Haptics.ticked();
    if (item.line.done &&
        item.entry.repeating != null &&
        !(_tasks.read().byId(item.id)?.line.done ?? true)) {
      if (_latestTick(item.entry.ticks) case (final day, _)) {
        _tasks.untickLatest(item, day);
      }
      return;
    }
    if (item.entry.repeating != null && !item.line.done) {
      unawaited(tickTask(context, _tasks, item, done: true));
      return;
    }
    if (part != null) {
      setState(() => _held.putIfAbsent(item.id, () => (part, index)));
    }
    unawaited(tickTask(context, _tasks, item, done: !item.line.done));
  }

  Widget _addRow(TaskBoard board) {
    final now = _tasks.now();
    return TaskComposer(
      phone: widget.phone,
      controller: _words,
      focus: widget.addFocus,
      description: _description,
      descriptionFocus: _descriptionFocus,
      open: _composing || _description.text.isNotEmpty || _addTime != null,
      time: _addTime,
      repeat: _addRepeat,
      today: DateTime(now.year, now.month, now.day),
      shortcut: widget.newTaskShortcut,
      target: _addTarget,
      labelOf: widget.labelOf,
      choices: taskPickerNotes(board, canEdit: _tasks.canEdit),
      onChoose: (noteId) => setState(() {
        _target = noteId;
        _targetChosen = true;
      }),
      onWhen: _pickAddTime,
      onPicking: (picking) => setState(() => _picking = picking),
      onSubmit: () => unawaited(_add()),
      onDoNow: () => unawaited(_add(now: true)),
      onLeave: _listFocus.requestFocus,
    );
  }

  /// Find a task's results: today's open tasks in list order, then those
  /// waiting for a later day with their day, then the done ones, newest
  /// first, every one in view. Each can be ticked, opened and started.
  Widget _results(TaskBoard board) {
    final ink = TaskInk.of(context);
    final phone = widget.phone;
    final query = _find.text.trim();
    final terms = noteSearchTerms(query);
    bool found(TaskItem item) => board.finds(item, terms);
    List<(int, TaskItem)> shown(Iterable<TaskItem> live, _Part part) => [
      for (final (index, item) in _place(
        board,
        live.where(found),
        part,
        const {},
      ).indexed)
        (index, item),
    ];
    final today = _tasks.openIn(null);
    final todayIds = {for (final item in today) item.id};
    final open = shown(today, _Part.found);
    final later = shown(
      board.open.where((item) => !todayIds.contains(item.id)),
      _Part.foundLater,
    );
    final done = shown(
      [...board.done]..sort((a, b) => b.doneAt!.compareTo(a.doneAt!)),
      _Part.foundDone,
    );
    if (open.isEmpty && later.isEmpty && done.isEmpty) {
      final canAdd = switch (_addTarget) {
        final target? => _tasks.canEdit(target),
        null => true,
      };
      return Padding(
        key: const ValueKey('tasks-find-none'),
        padding: EdgeInsets.fromLTRB(phone ? 0 : 10, 20, phone ? 0 : 10, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'No tasks match “$query”',
              style: TextRole.body.inColor(ink.secondary, touch: phone),
            ),
            if (canAdd) ...[
              const SizedBox(height: 10),
              TaskButton(
                key: const ValueKey('tasks-find-add'),
                semantics: 'Add “$query” as a task',
                onPressed: () => _addFound(query),
                height: phone ? 44 : 28,
                innerHeight: phone ? 34 : 28,
                padding: 10,
                fill: ink.fill,
                children: [
                  KapyIcon(KapyIcons.addRounded, size: 14, color: ink.text),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Add “$query” as a task',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextRole.body.inColor(ink.text, touch: phone),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      );
    }
    final days = NoteDayScope.maybeOf(context);
    String? dayOf(TaskItem item) => switch (taskDay(item, days)) {
      final day? => SidebarTimestamp.dayAndDate(day),
      null => null,
    };
    return Column(
      key: const ValueKey('tasks-find-results'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: phone ? 4 : 12),
        if (open.isNotEmpty)
          _PhoneRows(
            phone: phone,
            rows: [
              for (final (index, item) in open)
                _row(board, item, part: _Part.found, index: index),
            ],
          ),
        if (later.isNotEmpty) ...[
          _Heading('Later', phone: phone),
          _PhoneRows(
            phone: phone,
            rows: [
              for (final (index, item) in later)
                _row(
                  board,
                  item,
                  part: _Part.foundLater,
                  index: index,
                  day: dayOf(item),
                ),
            ],
          ),
        ],
        if (done.isNotEmpty) ...[
          _Heading('Done', phone: phone),
          _PhoneRows(
            phone: phone,
            rows: [
              for (final (index, item) in done)
                _row(board, item, part: _Part.foundDone, index: index),
            ],
          ),
        ],
      ],
    );
  }

  /// "Add … as a task", when Find a task finds none: the words typed join
  /// the list as any new task does.
  void _addFound(String words) {
    closeFind();
    _words.text = words;
    unawaited(_add());
  }

  /// When, for the task being written: a day, a time and Remind me, kept
  /// on the composer's chip until the task is added.
  Future<void> _pickAddTime(BuildContext chip) async {
    final time = _addTime;
    final back = _descriptionFocus.hasFocus
        ? _descriptionFocus
        : widget.addFocus;
    setState(() => _picking = true);
    await showWhen(
      chip,
      kind: WhenFor.task,
      now: _tasks.now,
      current: time == null
          ? null
          : (day: time.day, minute: time.minute, alert: time.alert),
      repeat: _addRepeat,
      onSave: (choice) => setState(() {
        _addTime = TaskTime(choice.day, choice.minute!, alert: choice.alert);
        _addRepeat = choice.repeat;
      }),
      onRemove: time == null
          ? null
          : () => setState(() {
              _addTime = null;
              _addRepeat = null;
            }),
    );
    if (!mounted) return;
    setState(() => _picking = false);
    back.requestFocus();
  }

  /// A phone's add field: docked over the keyboard while a task is being
  /// written, so the list never moves for it. It stays built, out of sight,
  /// so the + can focus it. Under a note's Tasks sheet it rests as one
  /// quiet line, as there is no + there.
  Widget _composer(BuildContext context, TaskBoard board) {
    final focused = _composing;
    final keyboard = MediaQueryData.fromView(
      View.of(context),
    ).viewInsets.bottom;
    if (focused && keyboard > 0) _composerRose = true;
    if (focused && !_picking && _composerRose && keyboard == 0) {
      _composerRose = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.addFocus.unfocus();
        _descriptionFocus.unfocus();
      });
    }
    if (!focused || _picking) _composerRose = false;
    return Offstage(
      offstage: !focused && !widget.sheet,
      child: Container(
        key: _composerKey,
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
        decoration: BoxDecoration(
          color: TaskInk.of(context).card,
          border: Border(
            top: BorderSide(
              color: TaskInk.of(context).hairline,
              width: AppHairline.of(context),
            ),
          ),
        ),
        child: TapRegion(
          onTapOutside: (_) {
            if (_picking) return;
            widget.addFocus.unfocus();
            _descriptionFocus.unfocus();
          },
          child: _addRow(board),
        ),
      ),
    );
  }

  /// What the Filtered chip names: the filter as its menu does.
  String _filterLabel(TaskBoard board) {
    for (final choice in taskFilterChoices(
      board: board,
      today: _tasks.openIn(null),
      labelOf: widget.labelOf,
    )) {
      if (choice.filter == widget.filter) return choice.label;
    }
    return widget.filter.done ? 'Done' : 'Today';
  }

  Widget _done(TaskBoard board) {
    final palette = context.palette;
    final now = _tasks.now();
    final days = <DateTime, List<TaskItem>>{};
    for (final item in board.done) {
      final at = item.doneAt!;
      (days[DateTime(at.year, at.month, at.day)] ??= []).add(item);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              LayoutBuilder(
                builder: (context, constraints) {
                  final titleStyle = uiStyle(
                    32,
                    40,
                    FontWeight.w600,
                    palette.textPrimary,
                  );
                  final countStyle = TextRole.body.inColor(
                    palette.textTertiary,
                    line: 16,
                    touch: false,
                  );
                  final countText = '${board.done.length} completed';
                  final title = Text('Done', style: titleStyle);
                  final count = Text(countText, style: countStyle);
                  if (!_fitsOnOneLine(
                    context,
                    constraints.maxWidth,
                    ('Done', titleStyle),
                    (countText, countStyle),
                    10,
                  )) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [title, count],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [title, const SizedBox(width: 10), count],
                  );
                },
              ),
              const SizedBox(height: 6),
              Text(
                'Newest first, by the day each was finished. Unticking one '
                'puts it back at the end of the list.',
                style: TextRole.body.inColor(
                  palette.textSecondary,
                  touch: false,
                ),
              ),
            ],
          ),
        ),
        if (board.done.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 18, 10, 0),
            child: _NoTasks(
              'Nothing done yet',
              phone: widget.phone,
              detail: 'Tasks you tick off show up here.',
            ),
          ),
        for (final MapEntry(key: day, value: items) in days.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 18, 10, 4),
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    SidebarTimestamp.doneDay(day, now: now),
                    style: TextRole.title.inColor(
                      palette.textSubheading,
                      line: 22,
                      touch: false,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${items.length}',
                  style: TextRole.meta.inColor(
                    palette.textTertiary,
                    touch: false,
                  ),
                ),
              ],
            ),
          ),
          for (final item in items)
            _DoneRow(
              key: ValueKey(item.id),
              item: item,
              label: board.isHome(item) ? null : widget.labelOf(item.note),
              phone: widget.phone,
              onUntick: _tasks.canEdit(item.note)
                  ? () {
                      Haptics.unticked();
                      unawaited(_tasks.setDone(item, done: false));
                    }
                  : null,
              onOpenNote: () => _openNoteAt(item),
            ),
        ],
      ],
    );
  }
}

/// "Up next" over the chosen tasks.
/// A part of the list's name, "Up next" or "Later": semibold, in ink.
TextStyle _headingStyle(TaskInk ink, {required bool phone}) => phone
    ? TextRole.body.inColor(ink.text, weight: AppWeight.semibold, touch: false)
    : taskText(15, 20, ink.text, AppWeight.semibold);

class _Heading extends StatelessWidget {
  const _Heading(this.text, {required this.phone, this.start = 10});

  final String text;
  final bool phone;

  /// Its inset on a computer: Up next's own, where it stands over that.
  final double start;

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    return Semantics(
      header: true,
      child: Padding(
        padding: phone
            ? const EdgeInsets.only(top: 16, bottom: 2)
            : EdgeInsets.only(left: start, top: 24, bottom: 6),
        child: Text(text, style: _headingStyle(ink, phone: phone)),
      ),
    );
  }
}

/// "Up next" over the tasks that come next, with the offer to go through
/// the old ones beside it, or under it where the line is too narrow.
class _UpNextHeading extends StatelessWidget {
  const _UpNextHeading({
    required this.phone,
    required this.titled,
    required this.old,
    required this.onGoThrough,
  });

  final bool phone;

  /// Something under it is still to do; without, only the offer shows.
  final bool titled;

  /// How many tasks are old enough to ask about; none leaves the offer out.
  final int old;
  final VoidCallback onGoThrough;

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final style = phone
        ? TextRole.body.inColor(ink.quiet, touch: false)
        : TextRole.secondary.inColor(ink.quiet, touch: false);
    final heading = Semantics(
      header: true,
      child: Text('Up next', style: _headingStyle(ink, phone: phone)),
    );
    final padding = phone
        ? const EdgeInsets.only(top: 16, bottom: 2)
        : const EdgeInsets.only(left: 14, top: 24, bottom: 4);
    if (old == 0) return Padding(padding: padding, child: heading);
    // "weeks old" stays together where the line wraps.
    final words = old == 1
        ? '1 task is more than two\u00A0weeks\u00A0old'
        : '$old tasks are more than two\u00A0weeks\u00A0old';
    final action = old == 1 ? 'Look at it' : 'Go through them';
    final actionStyle = phone
        ? TextRole.body.inColor(
            ink.secondary,
            weight: AppWeight.medium,
            touch: false,
          )
        : TextRole.secondary.inColor(
            ink.secondary,
            weight: AppWeight.medium,
            touch: false,
          );
    Widget button({bool flush = false}) => TaskButton(
      key: const ValueKey('tasks-old-offer'),
      semantics: '$action, $words',
      onPressed: onGoThrough,
      height: phone ? 44 : 24,
      padding: 6,
      start: flush ? 0 : null,
      radius: 4,
      children: [Flexible(child: Text(action, style: actionStyle))],
    );
    // Under the words, the action's own words line up with theirs.
    final offer = LayoutBuilder(
      builder: (context, constraints) =>
          _fitsOnOneLine(
            context,
            constraints.maxWidth,
            (words, style),
            (action, actionStyle),
            4 + 12,
          )
          ? Row(
              children: [
                Flexible(child: Text(words, style: style)),
                const SizedBox(width: 4),
                button(),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(words, style: style),
                button(flush: true),
              ],
            ),
    );
    return Padding(
      padding: phone ? padding.copyWith(bottom: 0) : padding,
      child: !titled
          ? offer
          : LayoutBuilder(
              builder: (context, constraints) {
                if (_fitsOnOneLine(
                  context,
                  constraints.maxWidth,
                  ('Up next', style),
                  ('$words  $action', style),
                  40,
                )) {
                  return Row(
                    children: [
                      heading,
                      const Spacer(),
                      Text(words, style: style),
                      const SizedBox(width: 4),
                      button(),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [heading, offer],
                );
              },
            ),
    );
  }
}

/// The line the rest of the list folds under, with how many tasks it holds.
/// It stays where it is, and the rows open under it.
class _MoreLine extends StatefulWidget {
  const _MoreLine({
    required this.count,
    required this.open,
    required this.phone,
    required this.onToggle,
  });

  final int count;
  final bool open;
  final bool phone;
  final VoidCallback onToggle;

  @override
  State<_MoreLine> createState() => _MoreLineState();
}

class _MoreLineState extends State<_MoreLine> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final phone = widget.phone;
    final touch = phone || !AppPlatform.hasPointer;
    final words = widget.count == 1
        ? '1 more task'
        : '${widget.count} more tasks';
    return Semantics(
      button: true,
      expanded: widget.open,
      label: words,
      excludeSemantics: true,
      onTap: widget.onToggle,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          key: const ValueKey('tasks-more'),
          behavior: HitTestBehavior.opaque,
          onTap: widget.onToggle,
          child: Container(
            constraints: BoxConstraints(minHeight: touch ? 44 : 36),
            margin: EdgeInsets.only(top: phone ? 4 : 2),
            padding: EdgeInsets.only(left: phone ? 2 : 0),
            decoration: BoxDecoration(
              color: _hovered && !touch ? ink.rowHover : null,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: touch ? 44 : 36,
                  child: Padding(
                    padding: EdgeInsets.only(left: touch ? 0 : 8),
                    child: Center(
                      child: KapyIcon(
                        widget.open
                            ? KapyIcons.chevronDownRounded
                            : KapyIcons.chevronRightRounded,
                        size: 14,
                        color: ink.quiet,
                      ),
                    ),
                  ),
                ),
                SizedBox(width: touch ? 0 : 6),
                Text(
                  words,
                  style: phone
                      ? TextRole.body.inColor(ink.secondary, touch: true)
                      : TextRole.body.inColor(ink.secondary, touch: false),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A round of going through old tasks: the tasks it asks about, in the
/// order it asks, where it has got to, and the answers so far, newest last.
class _Review {
  _Review(this.items);

  final List<TaskItem> items;
  int at = 0;
  final List<_Answer> past = [];
}

/// One answer in a round: Keep, or Remove with what puts the line back.
class _Answer {
  _Answer(this.id, this.at, {required this.removed});

  final String id;
  final int at;
  final bool removed;

  /// Where a removed task was and what it said, to find it once put back.
  String? noteId;
  String? words;
  Future<void> Function()? undo;
}

/// What Today says with nothing on it: "No tasks yet" or "Nothing left to do
/// today.". A phone's blank page centres it with how to add one (2O5P-0).
class _NoTasks extends StatelessWidget {
  const _NoTasks(
    this.text, {
    this.phone = true,
    this.blank = false,
    this.detail,
  });

  final String text;
  final bool phone;

  /// What belongs here, in a quieter line under [text].
  final String? detail;

  /// Centred on a phone's blank page, with "Tap + to add a task." under it.
  final bool blank;

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: blank
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text(
          text,
          key: const ValueKey('tasks-empty'),
          style: phone
              ? TextRole.title.inColor(ink.text, touch: true)
              : TextRole.title.inColor(ink.text, touch: false),
        ),
        if (blank)
          Text(
            'Tap + to add a task.',
            style: TextRole.body.inColor(ink.secondary, touch: true),
          )
        else if (detail case final detail?)
          Text(
            detail,
            style: TextRole.body.inColor(ink.secondary, touch: true),
          ),
      ],
    );
  }
}

/// The list's rows on the page; on a phone a hairline parts each row from
/// the next, from where the words start, as the phone's Tasks board draws
/// Up next.
class _PhoneRows extends StatelessWidget {
  const _PhoneRows({super.key, required this.phone, required this.rows});

  final bool phone;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final line = Padding(
      padding: const EdgeInsetsDirectional.only(start: 44),
      child: Container(
        height: AppHairline.of(context),
        color: TaskInk.of(context).hairline,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, row) in rows.indexed) ...[
          if (phone && index > 0) line,
          row,
        ],
      ],
    );
  }
}

/// Later: how many tasks wait for their day, and the soonest of
/// those days. A tap opens the note that comes first.
class _LaterRow extends StatelessWidget {
  const _LaterRow({
    required this.waiting,
    required this.phone,
    required this.onOpenNote,
  });

  final List<TaskItem> waiting;
  final bool phone;
  final ValueChanged<String> onOpenNote;

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final days = NoteDayScope.maybeOf(context);
    (DateTime, TaskItem)? soonest;
    for (final item in waiting) {
      final day = taskDay(item, days);
      if (day == null) continue;
      if (soonest == null || day.isBefore(soonest.$1)) soonest = (day, item);
    }
    final words = waiting.length == 1
        ? '1 task waits for its day'
        : '${waiting.length} tasks wait for their day';
    final day = soonest == null
        ? null
        : SidebarTimestamp.dayAndDate(soonest.$1);
    final first = soonest?.$2;
    final row = ConstrainedBox(
      constraints: BoxConstraints(minHeight: phone ? 44 : 36),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: phone ? 0 : 10),
        child: Row(
          children: [
            SizedBox(
              width: phone ? 44 : 30,
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: 20,
                  child: KapyIcon(
                    KapyIcons.calendarOutlined,
                    size: phone ? 18 : 16,
                    color: ink.quiet,
                  ),
                ),
              ),
            ),
            Expanded(
              child: Text(
                words,
                style: phone
                    ? TextRole.body.inColor(ink.secondary, touch: true)
                    : TextRole.body.inColor(ink.secondary, touch: false),
              ),
            ),
            if (day != null) ...[
              const SizedBox(width: 10),
              Text(
                day,
                style: phone
                    ? TextRole.body.inColor(ink.quiet, touch: false)
                    : TextRole.secondary.inColor(ink.quiet, touch: false),
              ),
              const SizedBox(width: 16),
              KapyIcon(
                KapyIcons.chevronRightRounded,
                size: 12,
                color: ink.quiet,
              ),
            ],
          ],
        ),
      ),
    );
    if (first == null) {
      return Semantics(
        key: const ValueKey('tasks-later'),
        container: true,
        child: row,
      );
    }
    return Semantics(
      button: true,
      label: '$words, the first on $day',
      onTapHint: 'Open ${first.note.name}',
      excludeSemantics: true,
      onTap: () => onOpenNote(first.note.id),
      child: InkWell(
        key: const ValueKey('tasks-later'),
        onTap: () => onOpenNote(first.note.id),
        borderRadius: BorderRadius.circular(6),
        child: row,
      ),
    );
  }
}

/// A choice in a phone's filter: its mark, its name, how many, and a tick
/// on the one showing.
class _FilterMenuRow extends StatelessWidget {
  const _FilterMenuRow({required this.choice, required this.selected});

  final TaskFilterChoice choice;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      selected: selected,
      child: Row(
        spacing: 12,
        children: [
          SizedBox.square(
            dimension: 18,
            child: Center(
              child: taskFilterMark(choice, palette.textSecondary, size: 18),
            ),
          ),
          Expanded(
            child: Text(
              choice.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text(
            '${choice.count}',
            style: TextRole.body.inColor(
              palette.textTertiary,
              tabular: true,
              touch: true,
            ),
          ),
          SizedBox.square(
            dimension: 18,
            child: selected
                ? KapyIcon(
                    KapyIcons.checkRounded,
                    size: 18,
                    color: palette.textSecondary,
                  )
                : null,
          ),
        ],
      ),
    );
  }
}

/// One task in the list: its circle, which finishes it, and its words, with
/// its time, repeat, ↺ and details mark after them and its note quietly at
/// the end. A click anywhere else on the row opens the task, and a
/// double-click changes its words where they are. Hovered, it says when it
/// was added and shows its ⋮; its menu opens from the ⋮, a right-click, or
/// a long press on a touch screen. A picked task has a small dot before
/// its circle.
class _TaskRow extends StatefulWidget {
  const _TaskRow({
    super.key,
    required this.item,
    required this.done,
    required this.picked,
    required this.now,
    required this.label,
    required this.wash,
    required this.chosen,
    required this.menu,
    required this.onTick,
    required this.editing,
    required this.onEdit,
    required this.onEdited,
    required this.onOpen,
    this.onDoNow,
    this.doNowShown = false,
    this.day,
  });

  final TaskItem item;

  /// Do now, out of turn: a quiet button on hover and while the keys are
  /// on the row, or always with [doNowShown], as Just added has it. Null
  /// for a task that can't start today.
  final VoidCallback? onDoNow;
  final bool doNowShown;

  /// The day it waits for, where its note's day puts it in Later.
  final String? day;

  /// Its words are a field: Return writes them, esc leaves them as they
  /// were (Desktop 3).
  final bool editing;

  /// A double-click on the words, to change them; null where the note is
  /// shared to view only.
  final VoidCallback? onEdit;

  /// The words as written, or null to leave them.
  final ValueChanged<String?> onEdited;

  /// Ticked today: checked, in the quiet ink, with nothing to do but untick.
  final bool done;

  /// Picked, waiting in Up next.
  final bool picked;

  /// The open task while the list holds the keys: the row the arrows move
  /// from, edged in the focus colour as a ring would round a button.
  final bool chosen;
  final DateTime now;

  /// The note's name; null for a task with no note.
  final String? label;

  /// Just added: a sage wash that fades.
  final bool wash;
  final List<List<TaskMenuChoice>> menu;

  /// Null on a note shared to view only: the circle is faint and takes no
  /// click.
  final VoidCallback? onTick;

  /// The row was clicked, with the rect it stood in, so a second click on
  /// the strip of it a panel has just covered can still edit its words.
  final ValueChanged<Rect?> onOpen;

  @override
  State<_TaskRow> createState() => _TaskRowState();
}

class _TaskRowState extends State<_TaskRow> {
  bool _hovered = false;
  final _more = GlobalKey();
  TextEditingController? _words;
  final _wordsFocus = FocusNode(debugLabel: 'Task words');

  /// Running from a click on the row: a second click inside it is a
  /// double-click, which edits the words where they are. The first opens
  /// the task at once, so a single click never waits.
  Timer? _clicked;

  void _click() {
    if (_clicked?.isActive ?? false) {
      _clicked!.cancel();
      widget.onEdit?.call();
      return;
    }
    _clicked = Timer(kDoubleTapTimeout, () {});
    final box = context.findRenderObject();
    widget.onOpen(
      box is RenderBox && box.hasSize
          ? box.localToGlobal(Offset.zero) & box.size
          : null,
    );
  }

  @override
  void didUpdateWidget(_TaskRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.editing && _words != null) {
      _words!.dispose();
      _words = null;
    }
  }

  @override
  void dispose() {
    _words?.dispose();
    _wordsFocus.dispose();
    _clicked?.cancel();
    super.dispose();
  }

  bool _ended = false;

  void _finish(String? words) {
    if (_ended) return;
    _ended = true;
    widget.onEdited(words);
  }

  Widget _field(TextStyle style, TextStyle quiet) {
    if (_words == null) {
      _words = TextEditingController(text: widget.item.words)
        ..selection = TextSelection(
          baseOffset: 0,
          extentOffset: widget.item.words.length,
        );
      _ended = false;
      // After the frame, so a menu that asked for this hands focus back
      // first and the field keeps it.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _words != null) _wordsFocus.requestFocus();
      });
    }
    final words = _words!;
    return Row(
      children: [
        Expanded(
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  _finish(null),
            },
            child: TextField(
              key: const ValueKey('task-row-field'),
              contextMenuBuilder: kapyTextFieldMenu,
              controller: words,
              focusNode: _wordsFocus,
              style: style,
              cursorColor: TaskInk.of(context).sage,
              textInputAction: TextInputAction.done,
              onSubmitted: (text) => _finish(text.trim().isEmpty ? null : text),
              onTapOutside: (_) =>
                  _finish(words.text.trim().isEmpty ? null : words.text),
              decoration: const InputDecoration(
                isCollapsed: true,
                filled: false,
                border: InputBorder.none,
                contentPadding: EdgeInsets.zero,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        ExcludeSemantics(child: Text('↵ save · esc', style: quiet)),
      ],
    );
  }

  void _openMenu(Offset at) => unawaited(
    showTaskMenu(context, at, widget.item, widget.menu, phone: false),
  );

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final item = widget.item;
    final label = widget.label;
    final done = widget.done;
    final touch = !AppPlatform.hasPointer;
    final editing = widget.editing;
    final hovered = _hovered && !done && !editing;
    final quiet = TextRole.secondary.inColor(ink.quiet, touch: false);
    final scaler = MediaQuery.textScalerOf(context);
    final time = done ? null : widget.day ?? taskListTime(item, widget.now);
    final onDoNow = widget.onDoNow;
    final doNowShows =
        onDoNow != null &&
        !done &&
        !editing &&
        (widget.doNowShown || hovered || widget.chosen);
    final words = editing
        ? _field(
            TextRole.row.inColor(
              ink.text,
              weight: AppWeight.regular,
              line: 20,
              touch: false,
            ),
            quiet,
          )
        : Text(
            item.hasGroup
                ? '${item.words}  ${item.groupDone} of ${item.groupTotal}'
                : item.words,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextRole.row.inColor(
              done ? ink.quiet : ink.text,
              weight: AppWeight.regular,
              line: 20,
              touch: false,
            ),
          );
    // Its time, and how it repeats: after the words, or after the note
    // where the note goes under them.
    List<Widget> timing({required bool underNote}) => [
      if (time != null && !editing) ...[
        const SizedBox(width: 8),
        Text(
          underNote ? '·  $time' : time,
          key: const ValueKey('task-time'),
          style: taskOverdue(item, widget.now)
              ? quiet.copyWith(color: context.palette.desk.overdue)
              : quiet,
        ),
        if (item.entry.repeating case final rule?) ...[
          const SizedBox(width: 4),
          RepeatMark(rule: rule, color: ink.quiet),
        ],
      ],
    ];
    final marks = [
      if (item.entry.enteredAt != 0 && !done && !editing)
        Tooltip(
          message: 'Not finished, moved to the end',
          child: Padding(
            padding: const EdgeInsets.only(left: 8),
            child: KapyIcon(KapyIcons.undoRounded, size: 14, color: ink.quiet),
          ),
        ),
      if (!editing) TaskDetailsIcon(item: item),
    ];
    final added = hovered
        ? 'Added ${SidebarTimestamp.shortDay(DateTime.fromMillisecondsSinceEpoch(item.entry.addedAt), now: widget.now)}'
        : null;
    final more = SizedBox.square(
      dimension: 28,
      child: hovered
          ? Tooltip(
              message: 'More',
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(6),
                child: InkWell(
                  key: _more,
                  onTap: () {
                    final box =
                        _more.currentContext!.findRenderObject()! as RenderBox;
                    _openMenu(
                      box.localToGlobal(Offset(0, box.size.height + 4)),
                    );
                  },
                  borderRadius: BorderRadius.circular(6),
                  child: Center(
                    child: KapyIcon(
                      KapyIcons.moreVerticalRounded,
                      size: 16,
                      color: ink.secondary,
                    ),
                  ),
                ),
              ),
            )
          : null,
    );
    final row = ConstrainedBox(
      constraints: BoxConstraints(minHeight: touch ? 44 : 40),
      child: Padding(
        padding: EdgeInsets.only(right: touch ? 10 : 4),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final under =
                label != null &&
                constraints.maxWidth < _noteBesideWidth * scaler.scale(14) / 14;
            final note = label == null
                ? null
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      NoteDot(note: item.note),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: quiet,
                        ),
                      ),
                      if (under) ...timing(underNote: true),
                    ],
                  );
            return Row(
              children: [
                _RowBox(
                  onPressed: widget.onTick,
                  label: item.words,
                  checked: done,
                  picked: widget.picked,
                ),
                if (!touch) const SizedBox(width: 6),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            if (editing)
                              Expanded(child: words)
                            else
                              Flexible(child: words),
                            if (!under) ...timing(underNote: false),
                            ...marks,
                          ],
                        ),
                        if (under) ?note,
                      ],
                    ),
                  ),
                ),
                if (added != null &&
                    constraints.maxWidth >=
                        _addedBesideWidth * scaler.scale(14) / 14) ...[
                  const SizedBox(width: 12),
                  Text(added, style: quiet),
                ],
                if (!under && note != null) ...[
                  const SizedBox(width: 16),
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: math.min(
                        180,
                        taskMarkWidth(constraints.maxWidth),
                      ),
                    ),
                    child: note,
                  ),
                ],
                // On hover it gives way where the words would lose room;
                // Just added's, always there, keeps its mark alone.
                if (doNowShows &&
                    (widget.doNowShown ||
                        constraints.maxWidth >=
                            _doNowBesideWidth * scaler.scale(14) / 14)) ...[
                  const SizedBox(width: 8),
                  _RowDoNow(
                    item: item,
                    phone: false,
                    compact:
                        constraints.maxWidth <
                        _doNowBesideWidth * scaler.scale(14) / 14,
                    onPressed: onDoNow,
                  ),
                ],
                if (!touch || hovered) ...[const SizedBox(width: 4), more],
              ],
            );
          },
        ),
      ),
    );
    return Semantics(
      customSemanticsActions: taskMenuSemantics(widget.menu),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: editing ? null : _click,
          onSecondaryTapUp: (details) => _openMenu(details.globalPosition),
          onLongPressStart: touch
              ? (details) {
                  Haptics.held();
                  _openMenu(details.globalPosition);
                }
              : null,
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: widget.wash ? 1 : 0, end: 0),
            duration: const Duration(seconds: 2),
            curve: Curves.easeIn,
            builder: (context, wash, child) => DecoratedBox(
              decoration: BoxDecoration(
                color: wash > 0
                    ? Color.lerp(
                        ink.rowHover,
                        context.palette.tonalBackground,
                        wash,
                      )
                    : hovered
                    ? ink.rowHover
                    : null,
                borderRadius: BorderRadius.circular(6),
                border: widget.chosen
                    ? Border.all(color: context.palette.focusRing, width: 2)
                    : null,
              ),
              child: child,
            ),
            child: row,
          ),
        ),
      ),
    );
  }
}

/// A task's circle in a row, open or done: 28 pt to click with a pointer,
/// 44 pt to tap on a touch screen. A picked task has a small dot before it.
class _RowBox extends StatelessWidget {
  const _RowBox({
    required this.onPressed,
    required this.label,
    this.checked = false,
    this.picked = false,
    this.phone = false,
    this.boxKey,
  });

  /// On the part that takes the tap.
  final Key? boxKey;
  final VoidCallback? onPressed;
  final String label;
  final bool checked;
  final bool picked;
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final finger = phone || !AppPlatform.hasPointer;
    final size = finger ? 44.0 : 28.0;
    return Semantics(
      checked: checked,
      label: label,
      hint: picked ? 'Picked' : null,
      button: true,
      enabled: onPressed != null,
      excludeSemantics: true,
      onTap: onPressed,
      child: MouseRegion(
        cursor: onPressed == null
            ? MouseCursor.defer
            : SystemMouseCursors.click,
        child: GestureDetector(
          key: boxKey,
          behavior: HitTestBehavior.opaque,
          onTap: onPressed,
          child: SizedBox(
            width: size + (finger ? 0 : 8),
            height: size,
            child: Stack(
              alignment: phone
                  ? AlignmentDirectional.centerStart
                  : Alignment.center,
              children: [
                if (picked)
                  PositionedDirectional(
                    start: phone
                        ? 29
                        : finger
                        ? 5
                        : 0,
                    child: Tooltip(
                      message: 'Picked',
                      child: Container(
                        key: const ValueKey('task-row-picked'),
                        width: 5,
                        height: 5,
                        decoration: BoxDecoration(
                          color: TaskInk.of(context).sage,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                  ),
                Padding(
                  padding: EdgeInsets.only(left: finger ? 0 : 8),
                  child: Opacity(
                    opacity: onPressed == null ? lockedBoxOpacity : 1,
                    child: TaskTick(done: checked, size: phone ? 20 : 16),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DoneRow extends StatelessWidget {
  const _DoneRow({
    super.key,
    required this.item,
    required this.label,
    required this.phone,
    required this.onUntick,
    required this.onOpenNote,
  });

  final TaskItem item;
  final String? label;
  final bool phone;
  final VoidCallback? onUntick;
  final VoidCallback onOpenNote;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final label = this.label;
    final finger = phone || !AppPlatform.hasPointer;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 38),
      child: Padding(
        padding: EdgeInsets.only(
          left: phone
              ? 0
              : finger
              ? 2
              : 10,
          right: 10,
        ),
        child: Row(
          children: [
            _RowBox(
              checked: true,
              onPressed: onUntick,
              label: item.words,
              phone: phone,
            ),
            SizedBox(width: finger ? 0 : 12),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final words = Row(
                    children: [
                      Flexible(
                        child: Text(
                          item.words,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextRole.row.inColor(
                            palette.textMuted,
                            weight: AppWeight.regular,
                            line: 28,
                            touch: true,
                          ),
                        ),
                      ),
                    ],
                  );
                  if (label == null) return words;
                  final mark = NoteMark(
                    note: item.note,
                    label: label,
                    onPressed: onOpenNote,
                  );
                  if (constraints.maxWidth <
                      200 * MediaQuery.textScalerOf(context).scale(16) / 16) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [words, mark],
                    );
                  }
                  return Row(
                    children: [
                      Flexible(child: words),
                      const SizedBox(width: 12),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: taskMarkWidth(constraints.maxWidth),
                        ),
                        child: mark,
                      ),
                    ],
                  );
                },
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 44),
              child: Text(
                SidebarTimestamp.clock(item.doneAt!),
                textAlign: TextAlign.right,
                maxLines: 1,
                softWrap: false,
                style: TextRole.meta.inColor(palette.textTertiary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A phone's line over Today: "Today" with the date, and how many of
/// today's are done at the far end.
class _PhoneTodayTitle extends StatelessWidget {
  const _PhoneTodayTitle({
    required this.now,
    required this.done,
    required this.total,
    required this.sheet,
    this.note,
    this.onOpenNote,
    this.onNoteMenu,
  });

  final DateTime now;
  final int done;
  final int total;

  /// The name of the note the list is narrowed to, in place of Today. A tap
  /// on it opens the note, and a long press its menu.
  final String? note;
  final VoidCallback? onOpenNote;
  final ValueChanged<Offset>? onNoteMenu;

  /// Under the sheet's own title, with nothing between it and the body.
  final bool sheet;

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final titleStyle = TextRole.title.inColor(ink.secondary, touch: true);
    final quiet = TextRole.body.inColor(ink.quiet, line: 15, touch: false);
    final dayText = SidebarTimestamp.dayAndDate(now);
    final countText = '$done of $total done';
    final name = note ?? 'Today';
    final onOpenNote = this.onOpenNote;
    final onNoteMenu = this.onNoteMenu;
    final heading = Semantics(
      header: true,
      child: Text(
        name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: titleStyle,
      ),
    );
    final title = onOpenNote == null
        ? heading
        : Flexible(
            child: Semantics(
              button: true,
              hint: 'Opens the note',
              child: GestureDetector(
                key: const ValueKey('tasks-phone-note-title'),
                behavior: HitTestBehavior.opaque,
                onTap: onOpenNote,
                onLongPressStart: onNoteMenu == null
                    ? null
                    : (details) {
                        Haptics.held();
                        onNoteMenu(details.globalPosition);
                      },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: heading),
                    KapyIcon(
                      KapyIcons.chevronRightRounded,
                      size: 16,
                      color: ink.quiet,
                    ),
                  ],
                ),
              ),
            ),
          );
    final day = Expanded(
      child: Text(
        dayText,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: quiet,
      ),
    );
    final count = Text(
      countText,
      key: const ValueKey('tasks-done-count'),
      style: quiet.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
    );
    return Padding(
      padding: EdgeInsets.only(top: sheet ? 0 : 22, bottom: sheet ? 0 : 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final oneLine =
              total > 0 &&
              _fitsOnOneLine(
                context,
                constraints.maxWidth,
                (name, titleStyle),
                ('$dayText  $countText', quiet),
                8,
              );
          final heading = Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              title,
              const SizedBox(width: 8),
              day,
              if (oneLine) count,
            ],
          );
          if (oneLine || total == 0) return heading;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [heading, count],
          );
        },
      ),
    );
  }
}

/// A phone's task row: the circle, then the task with its note under it. A
/// tap on the circle checks it off in place, a tap anywhere else opens the
/// task, and a long press opens the row menu.
class _PhoneTaskRow extends StatelessWidget {
  const _PhoneTaskRow({
    super.key,
    required this.item,
    required this.done,
    required this.now,
    required this.picked,
    required this.label,
    required this.ownNote,
    required this.wash,
    required this.menu,
    required this.onTick,
    required this.onOpen,
    this.onDoNow,
    this.day,
  });

  final TaskItem item;
  final bool done;
  final DateTime now;

  /// Do now, as a button that always shows: Just added's rows. Elsewhere a
  /// phone has it in the long-press menu and the task's sheet.
  final VoidCallback? onDoNow;

  /// The day it waits for, where its note's day puts it in Later.
  final String? day;

  /// Picked, waiting in Up next.
  final bool picked;
  final String? label;

  /// On its note's own list, where the note's name would say nothing.
  final bool ownNote;

  /// Just added: a sage wash that fades.
  final bool wash;
  final List<List<TaskMenuChoice>> menu;

  /// Null on a note shared to view only: the circle is faint and takes no
  /// tap.
  final VoidCallback? onTick;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final meta = TextRole.body.inColor(ink.quiet, touch: false);
    final notFinished = item.entry.enteredAt != 0 && !done;
    final time = done ? null : day ?? taskListTime(item, now);
    final onDoNow = this.onDoNow;
    return Semantics(
      customSemanticsActions: taskMenuSemantics(menu),
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: wash ? 1 : 0, end: 0),
        duration: const Duration(seconds: 2),
        curve: Curves.easeIn,
        builder: (context, wash, child) => DecoratedBox(
          decoration: BoxDecoration(
            color: wash > 0
                ? context.palette.tonalBackground.withValues(alpha: wash)
                : null,
            borderRadius: BorderRadius.circular(AppRadii.control),
          ),
          child: child,
        ),
        child: InkWell(
          key: ValueKey('phone-task-${item.id}'),
          onTap: onOpen,
          child: GestureDetector(
            onLongPressStart: (details) {
              Haptics.held();
              unawaited(
                showTaskMenu(
                  context,
                  details.globalPosition,
                  item,
                  menu,
                  phone: true,
                ),
              );
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  _RowBox(
                    boxKey: ValueKey('phone-task-box-${item.id}'),
                    onPressed: onTick,
                    label: item.words,
                    checked: done,
                    picked: picked,
                    phone: true,
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            item.hasGroup
                                ? '${item.words}  ${item.groupDone} of ${item.groupTotal}'
                                : item.words,
                            style: taskText(
                              16,
                              22,
                              done ? ink.quiet : ink.text,
                              done ? 400 : 500,
                            ),
                          ),
                          if (!ownNote || notFinished || time != null)
                            Row(
                              spacing: 6,
                              children: [
                                if (!ownNote) ...[
                                  NoteDot(
                                    note: label == null ? null : item.note,
                                  ),
                                  Flexible(
                                    child: Text(
                                      label ?? 'No note',
                                      key: ValueKey(
                                        'phone-task-note-${item.id}',
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: meta,
                                    ),
                                  ),
                                ],
                                if (time != null) ...[
                                  Text(
                                    ownNote ? time : '·  $time',
                                    key: const ValueKey('task-time'),
                                    style: taskOverdue(item, now)
                                        ? meta.copyWith(
                                            color: context.palette.desk.overdue,
                                          )
                                        : meta,
                                  ),
                                  if (item.entry.repeating case final rule?)
                                    RepeatMark(rule: rule, color: ink.quiet),
                                ],
                                if (notFinished)
                                  Tooltip(
                                    message: 'Not finished, moved to the end',
                                    child: KapyIcon(
                                      KapyIcons.undoRounded,
                                      size: 14,
                                      color: ink.quiet,
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                  TaskDetailsIcon(item: item),
                  if (onDoNow != null && !done) ...[
                    const SizedBox(width: 6),
                    _RowDoNow(item: item, phone: true, onPressed: onDoNow),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Do now on a row: quiet, as the row's other controls are.
class _RowDoNow extends StatelessWidget {
  const _RowDoNow({
    required this.item,
    required this.phone,
    required this.onPressed,
    this.compact = false,
  });

  final TaskItem item;
  final bool phone;
  final VoidCallback onPressed;

  /// Its mark alone, named by its tooltip, on a narrow row.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final mark = KapyIcon(
      KapyIcons.playRounded,
      size: 12,
      color: ink.secondary,
    );
    if (compact) {
      return Tooltip(
        message: 'Do now',
        child: TaskButton(
          key: ValueKey('task-do-now-${item.id}'),
          semantics: 'Do now, ${item.words}',
          onPressed: onPressed,
          height: 28,
          innerHeight: 24,
          padding: 6,
          fill: ink.fill,
          children: [mark],
        ),
      );
    }
    return TaskButton(
      key: ValueKey('task-do-now-${item.id}'),
      semantics: 'Do now, ${item.words}',
      onPressed: onPressed,
      height: phone ? 44 : 28,
      innerHeight: phone ? 30 : 24,
      padding: 8,
      fill: ink.fill,
      children: [
        mark,
        const SizedBox(width: 5),
        Text(
          'Do now',
          style: TextRole.secondary.inColor(
            ink.secondary,
            weight: AppWeight.medium,
            touch: false,
          ),
        ),
      ],
    );
  }
}

/// Find a task's field, where the add row was: what is typed narrows the
/// page to the tasks it finds; esc or × puts it away.
class _FindRow extends StatelessWidget {
  const _FindRow({
    required this.phone,
    required this.controller,
    required this.focus,
    required this.onClose,
  });

  final bool phone;
  final TextEditingController controller;
  final FocusNode focus;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final words = phone
        ? TextRole.body.inColor(ink.text, touch: true)
        : TextRole.body.inColor(ink.text, touch: false);
    return Container(
      key: const ValueKey('tasks-find-row'),
      constraints: BoxConstraints(minHeight: phone ? 44 : 42),
      margin: EdgeInsets.only(bottom: phone ? 4 : 0),
      padding: EdgeInsets.only(left: phone ? 12 : 12, right: 4),
      decoration: BoxDecoration(
        color: ink.card,
        borderRadius: BorderRadius.circular(AppRadii.control),
        border: Border.all(
          color: context.palette.accent.withValues(alpha: 0.4),
          width: AppHairline.of(context),
        ),
      ),
      child: Row(
        children: [
          KapyIcon(KapyIcons.searchRounded, size: 16, color: ink.quiet),
          const SizedBox(width: 10),
          Expanded(
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape): onClose,
              },
              child: TextField(
                key: const ValueKey('tasks-find-field'),
                contextMenuBuilder: kapyTextFieldMenu,
                controller: controller,
                focusNode: focus,
                textInputAction: TextInputAction.search,
                cursorColor: ink.sage,
                style: words,
                decoration: InputDecoration(
                  isDense: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  hintText: 'Find a task…',
                  hintStyle: words.copyWith(color: ink.quiet),
                  contentPadding: const EdgeInsets.symmetric(vertical: 11),
                ),
              ),
            ),
          ),
          Tooltip(
            message: 'Close',
            child: TaskButton(
              key: const ValueKey('tasks-find-close'),
              semantics: 'Close Find a task',
              onPressed: onClose,
              height: phone ? 44 : 28,
              innerHeight: 28,
              padding: 6,
              children: [
                KapyIcon(
                  KapyIcons.closeRounded,
                  size: 14,
                  color: ink.secondary,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The band over Today on a window: "Today" or the note's name, then the
/// date, at the page name's size wherever both fit whole in the room the
/// row's right end leaves, as Calendar's title. With less, both step down to
/// the bar's size, and the date stays whole while a note's name shortens, as
/// far as "Today" is wide. With less room than that, the date gives way:
/// "Today" says the day already (rc-log741 add.8).
class TasksTodayCrumb extends StatelessWidget implements ToolbarCrumb {
  const TasksTodayCrumb({
    super.key,
    required this.title,
    required this.now,
    this.ofNote = false,
  });

  final String title;
  final DateTime now;

  /// [title] names a note, and a click on it shows that note beside the
  /// list.
  final bool ofNote;

  static const double _gap = 9;

  /// "Today", or as much of a note's name as "Today" takes, then the date,
  /// at the bar's size.
  @override
  double leastWidth(BuildContext context) =>
      (_shortest(context) +
              _gap +
              _width(context, SidebarTimestamp.dayAndDate(now), _date(false)))
          .ceilToDouble();

  /// "Today", or as much of a note's name as "Today" takes, at the bar's
  /// size.
  @override
  double shortestWidth(BuildContext context) =>
      _shortest(context).ceilToDouble();

  double _shortest(BuildContext context) => math.min(
    _width(context, title, _name(false)),
    _width(context, 'Today', _name(false)),
  );

  /// The whole name and the date at the page name's size.
  @override
  double largeWidth(BuildContext context) =>
      (_width(context, title, _name(true)) +
              _gap +
              _width(context, SidebarTimestamp.dayAndDate(now), _date(true)))
          .ceilToDouble();

  static TextStyle _name(bool large, [Color color = const Color(0xFF000000)]) =>
      large
      ? TextRole.headline.inColor(color, touch: false)
      : TextRole.body.inColor(color, weight: AppWeight.semibold, touch: false);

  static TextStyle _date(bool large, [Color color = const Color(0xFF000000)]) =>
      large
      ? TextRole.headline.inColor(
          color,
          weight: AppWeight.regular,
          touch: false,
        )
      : TextRole.body.inColor(color, touch: false);

  double _width(BuildContext context, String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final ink = TaskInk.of(context);
    final scope = ofNote ? TaskNoteScope.maybeOf(context) : null;
    return LayoutBuilder(
      builder: (context, box) {
        final large = box.maxWidth >= largeWidth(context);
        final dated = large || box.maxWidth >= leastWidth(context);
        final name = Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: _name(large, ink.text),
        );
        return Row(
          key: const ValueKey('tasks-band-title'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.baseline,
          textBaseline: TextBaseline.alphabetic,
          children: [
            Flexible(
              child: Semantics(
                header: true,
                child: scope == null || !scope.available
                    ? name
                    : Tooltip(
                        message: 'Show note',
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            key: const ValueKey('tasks-band-note'),
                            behavior: HitTestBehavior.opaque,
                            onTap: scope.onShow,
                            child: name,
                          ),
                        ),
                      ),
              ),
            ),
            if (dated) ...[
              const SizedBox(width: _gap),
              Text(
                SidebarTimestamp.dayAndDate(now),
                maxLines: 1,
                style: _date(large, ink.quiet),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// The band's right side over Today: how much of today is done, and Choose
/// again while anything is chosen. As the toolbar runs out of room the
/// count says "0 of 6 done", then "0 of 6" beside Choose again as its icon
/// alone, then goes.
class TasksBandActions extends StatelessWidget {
  const TasksBandActions({
    super.key,
    required this.controller,
    required this.filter,
    required this.onChooseAgain,
    this.onFind,
  });

  final TasksController controller;
  final TaskFilter filter;
  final VoidCallback onChooseAgain;

  /// Find a task, beside the count, at every width. Null leaves it out.
  final VoidCallback? onFind;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final ink = TaskInk.of(context);
      final board = controller.read();
      final now = controller.now();
      final done = board.doneSince(
        DateTime(now.year, now.month, now.day),
        noteId: filter.noteId,
      );
      final total = done + controller.openIn(filter.noteId).length;
      final chosen = controller.choiceIn(filter.noteId).chosen;
      final room = ToolbarActionsRoom.of(context);
      final least = room == ActionsRoom.least;
      final iconOnly = least || room == ActionsRoom.shorter;
      // Under a pane lying over the page's right, the count steps down
      // first, so it stands whole under the pane rather than across its edge.
      final covered = SidePanelDock.coveredOf(context) > 0;
      String said(int done) => switch (covered ? ActionsRoom.shorter : room) {
        ActionsRoom.whole => '$done of $total done today',
        ActionsRoom.short => '$done of $total done',
        _ => '$done of $total',
      };
      final countStyle = TextRole.secondary
          .inColor(ink.quiet, touch: false)
          .copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (total > 0 && !least) ...[
            // Short of room, the pie gives way to Find a task before the
            // count does.
            if (onFind == null || !iconOnly) ...[
              ChecklistPie(
                done: done,
                total: total,
                fill: context.palette.accentFill,
                check: context.palette.onAccent,
                track: context.palette.brightness == Brightness.dark
                    ? ink.quiet
                    : context.palette.textSecondary,
              ),
              const SizedBox(width: 6),
            ],
            ExcludeSemantics(
              // As wide as its widest count, so ticking a task never moves
              // what stands beside it or sets the page's name a size down.
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: _countWidth(context, said(total), countStyle),
                ),
                child: Text(
                  said(done),
                  key: const ValueKey('tasks-done-today'),
                  style: countStyle,
                ),
              ),
            ),
          ],
          if (onFind case final onFind?) ...[
            if (total > 0 && !least) SizedBox(width: iconOnly ? 4 : 10),
            Tooltip(
              message: 'Find a task',
              child: TaskButton(
                key: const ValueKey('tasks-find'),
                semantics: 'Find a task',
                onPressed: onFind,
                height: 28,
                padding: iconOnly ? 5 : 7,
                children: [
                  KapyIcon(
                    KapyIcons.searchRounded,
                    size: 14,
                    color: ink.secondary,
                  ),
                ],
              ),
            ),
          ],
          if (chosen) ...[
            if (!least) SizedBox(width: iconOnly && onFind != null ? 4 : 14),
            Tooltip(
              message: iconOnly ? 'Choose again' : '',
              child: TaskButton(
                key: const ValueKey('tasks-choose-again'),
                semantics: 'Choose again',
                onPressed: onChooseAgain,
                height: 28,
                padding: 8,
                children: [
                  KapyIcon(
                    KapyIcons.refreshRounded,
                    size: 14,
                    color: ink.secondary,
                  ),
                  if (!iconOnly) ...[
                    const SizedBox(width: 6),
                    Text(
                      'Choose again',
                      style: TextRole.body.inColor(ink.secondary, touch: false),
                    ),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(width: 8),
        ],
      );
    },
  );
}

double _countWidth(BuildContext context, String text, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: DefaultTextStyle.of(context).style.merge(style),
    ),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// The least of the page the list keeps beside the note; narrower, the
/// note lies over the list instead of squeezing it.
const double _listBesideNote = 560;

/// The panel, taking a second click only where it has just covered the
/// opened row: that strip edits the row, and every other click reaches the
/// panel at once.
class _CoveredRowStrip extends SingleChildRenderObjectWidget {
  const _CoveredRowStrip({
    required this.row,
    required this.onSecond,
    required super.child,
  });

  /// Where the opened row stood, in global coordinates, as it was clicked.
  final Rect row;

  /// Set while a second click on the strip could still be the double-click
  /// that opened the panel. Null after that, and the strip passes every click.
  final VoidCallback? onSecond;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderCoveredRowStrip(row, onSecond);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderCoveredRowStrip renderObject,
  ) {
    renderObject
      ..row = row
      ..onSecond = onSecond;
  }
}

class _RenderCoveredRowStrip extends RenderProxyBox {
  _RenderCoveredRowStrip(this.row, this.onSecond);

  Rect row;
  VoidCallback? onSecond;

  bool _onStrip(Offset position) {
    final panel = localToGlobal(Offset.zero) & size;
    final strip = row.intersect(panel);
    if (strip.isEmpty) return false;
    return strip.contains(localToGlobal(position));
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (onSecond == null || !_onStrip(position)) {
      return super.hitTest(result, position: position);
    }
    result.add(BoxHitTestEntry(this, position));
    return true;
  }

  @override
  void handleEvent(PointerEvent event, BoxHitTestEntry entry) {
    // A child that is hit adds this box to the path too. Only a down on the
    // strip itself, while the double-click window is open, edits the row.
    final second = onSecond;
    if (event is PointerDownEvent &&
        second != null &&
        _onStrip(entry.localPosition)) {
      second();
    }
  }
}

/// How wide a task's Details are at the window's right edge.
const double _detailsWidth = 300;

/// The least the list keeps when Details push its right end in: 420 at
/// normal text, more at larger text by the same measure a page uses to
/// become one column.
double _listLeast(BuildContext context) =>
    420 * math.max(1, MediaQuery.textScalerOf(context).scale(13) / 13);

/// The width of a computer's page column, centred in a page [width] wide.
double _columnIn(double width) => math.max(0.0, math.min(680.0, width - 48));

/// Whether a panel [panelWidth] wide stands at the right of a page [width]
/// wide clear of its column, with the page's margin between them.
bool _pageRoomBeside(double width, double panelWidth) =>
    (width + _columnIn(width)) / 2 + 24 <= width - panelWidth;

/// How wide a row must be at 1× for a task's note to sit beside its words;
/// a narrower one puts the note under them.
const double _noteBesideWidth = 360;

/// How wide a row must be at 1× to say when its task was added, on hover,
/// without taking room from the words.
const double _addedBesideWidth = 600;

/// How wide a row must be at 1× for its Do now to say its name; a
/// narrower one shows its mark alone.
const double _doNowBesideWidth = 480;

/// How many tasks Up next shows before the rest folds under its line.
const int _upNextShown = 5;

/// How long the offer to go through old tasks keeps quiet after a round is
/// stopped or finished.
const Duration _oldTasksQuiet = Duration(days: 7);

/// Whether [title] and [count], [gap] apart, fit on one line of [maxWidth] at
/// the current text size.
bool _fitsOnOneLine(
  BuildContext context,
  double maxWidth,
  (String, TextStyle) title,
  (String, TextStyle) count,
  double gap,
) {
  final scaler = MediaQuery.textScalerOf(context);
  double width((String, TextStyle) part) {
    final painter = TextPainter(
      text: TextSpan(text: part.$1, style: part.$2),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  return width(title) + gap + width(count) <= maxWidth;
}
