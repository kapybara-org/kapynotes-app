import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../calendar/calendar_model.dart';
import '../core/haptics.dart';
import '../core/phone_keyboard.dart';
import '../core/platform.dart';
import '../core/region_time.dart';
import '../core/toast.dart';
import '../core/popup_keyboard.dart';
import '../core/theme.dart';
import '../data/folders.dart' show Folder, FolderTree, namesNotebooks;
import '../data/note.dart';
import '../data/notes_store.dart';
import '../data/shortcut_prefs.dart';
import '../data/tags.dart';
import '../data/task_board.dart';
import '../meetings/meeting_recorder.dart';
import 'clear_of_window_buttons.dart';
import 'compact_icon_button.dart';
import 'editor/editor_context_menu.dart';
import 'floating_glass.dart';
import 'keycap.dart';
import 'kapy_ai/kapy_ask_bar.dart' show KapyAskMatches, KapyPageBar;
import 'notes_list.dart' show NoteGlance, NotesShow;
import 'settings_dialog.dart' show SettingsIndex, SettingsSection;
import 'settings_search.dart';
import 'sidebar.dart' show archiveIcon, hiddenIcon, trashIcon;
import 'sidebar_timestamp.dart';
import 'regular_width.dart';
import 'reminders/reminder_notices.dart' show ReminderIcons;
import 'spaces_rail.dart';
import 'tag_colours.dart';
import 'tag_ui.dart';
import 'touch_sheet.dart';

/// What a row of the ⌘K menu asks for. [showCommandMenu] returns it and the
/// home page carries it out.
sealed class CommandChoice {
  const CommandChoice();
}

/// Open a note or a drawing where it lives, at [at] in its text where the
/// words searched for are there.
class OpenNoteChoice extends CommandChoice {
  const OpenNoteChoice(this.note, {this.at});
  final Note note;
  final int? at;
}

/// Show a folder in the tab in front.
class OpenFolderChoice extends CommandChoice {
  const OpenFolderChoice(this.folderId);
  final String folderId;
}

/// File [note] where the folder list, opened in the menu's place, picks.
class MoveToFolderChoice extends CommandChoice {
  const MoveToFolderChoice(this.note);
  final Note note;
}

/// Open When for [note]: Remind me…, Change reminder… or Change time….
class NoteTimeChoice extends CommandChoice {
  const NoteTimeChoice(this.note);
  final Note note;
}

/// How far down the window the ⌘K menu sits, and a list that follows it,
/// such as Move to folder…'s.
double commandMenuTop(Size window) => (window.height * 0.1).clamp(16.0, 88.0);

/// Open a meeting's day on the Calendar, with its Details.
class OpenMeetingChoice extends CommandChoice {
  const OpenMeetingChoice(this.event);
  final CalendarEvent event;
}

/// A meeting Quick find can find, with its calendar's colour.
typedef FoundMeeting = ({CalendarEvent event, Color color});

/// Show a task in Tasks, among its note's.
class OpenTaskChoice extends CommandChoice {
  const OpenTaskChoice(this.task);
  final TaskItem task;
}

/// Open Tasks with Find a task holding [text]: every task the words find.
class FindTasksChoice extends CommandChoice {
  const FindTasksChoice(this.text);
  final String text;
}

/// Start a note, holding [text] when it came from the field.
class NewNoteChoice extends CommandChoice {
  const NewNoteChoice([this.text = '']);
  final String text;
}

/// Add a task: [text] straight onto the list, or else an empty add row.
class NewTaskChoice extends CommandChoice {
  const NewTaskChoice([this.text = '']);
  final String text;
}

/// Make a notebook named [name] with the create Move already uses, then
/// open it. Offered only when no note matches and the name can be made.
class NewNotebookChoice extends CommandChoice {
  const NewNotebookChoice(this.name);
  final String name;
}

class NewDrawingChoice extends CommandChoice {
  const NewDrawingChoice();
}

class GoToChoice extends CommandChoice {
  const GoToChoice(this.space);
  final LibrarySpace space;
}

/// My notes with the filter on Hidden or Archive.
class ShowNotesChoice extends CommandChoice {
  const ShowNotesChoice(this.show);
  final NotesShow show;
}

/// Narrow the Notes filter to a tag, as ticking it does.
class FilterTagChoice extends CommandChoice {
  const FilterTagChoice(this.tagId);
  final String tagId;
}

/// Focus mode, turned on or off.
class FocusModeChoice extends CommandChoice {
  const FocusModeChoice();
}

class OpenSettingsChoice extends CommandChoice {
  const OpenSettingsChoice();
}

/// Record a meeting now, with or without a call, as the Mac's Note › Record
/// Meeting does.
class RecordMeetingChoice extends CommandChoice {
  const RecordMeetingChoice();
}

/// Stop the recording under way.
class StopRecordingChoice extends CommandChoice {
  const StopRecordingChoice();
}

/// Take the recording under way off the record, or back on it.
class OffTheRecordChoice extends CommandChoice {
  const OffTheRecordChoice();
}

/// Makes the widget that hands [CommandMenu] the settings search index.
typedef SettingsHost = Widget Function(ValueChanged<SettingsIndex> lend);

/// Open Settings on a setting a search found.
class RevealSettingChoice extends CommandChoice {
  const RevealSettingChoice(this.section, this.reveal, {this.page});

  final SettingsSection section;

  /// The row to scroll to and light, or null for a whole category.
  final String? reveal;

  /// The page one level into [section] that holds [reveal], if any.
  final String? page;
}

/// Open Archive with the search kept.
class SearchArchiveChoice extends CommandChoice {
  const SearchArchiveChoice(this.query);
  final String query;
}

/// Ask Kapy AI [text] as a new chat's first question.
class AskKapyAiChoice extends CommandChoice {
  const AskKapyAiChoice(this.text);
  final String text;
}

/// Opens the ⌘K menu over the window: search, create and go to.
/// [meetings] are found among only what the calendar already holds.
///
/// [space] is where it was opened from, which decides what New note's key
/// says: in Tasks and Drawings that key makes a task or a drawing instead.
/// [destinations] are the sections Go to lists, in order, before Hidden,
/// listed only with [showHidden], and Archive. Hidden notes are searched
/// only while [hiddenUnlocked], and [tasks] is null where there is no task
/// list to search or add to. [folders] are found by name where a folder can
/// open, and are null elsewhere. [canMakeNotebook] says whether a typed
/// name can become a notebook, the same check Move uses: when nothing
/// matches, the menu offers to make one. A setting that matches is a
/// match. Null offers nothing. With [tags], # lists the tags to filter by, and
/// [tagNote], the open note, can be tagged from the menu, and [timeNote]'s
/// time set or changed as its menu does. A result shows the
/// dot of the first of [marksOf]'s tags for its note: the dialog is a route
/// of its own, so the page's own marks don't reach it. [askKapyAi] is whether
/// Kapy AI is there to be asked: it adds the Ask row and Tab, and "Ask Kapy
/// AI" to the field, while the menu searches everything. With [drawings] it
/// opens on the Drawings scope, as Drawings' own search field does.
Future<CommandChoice?> showCommandMenu(
  BuildContext context, {
  required NotesStore notes,
  required ShortcutPrefs shortcuts,
  required LibrarySpace space,
  required List<LibrarySpace> destinations,
  required List<String> recentIds,
  required DateTime Function(DateTime) displayTime,
  required String Function(Note) taskLabel,
  TaskBoard? tasks,
  List<FoundMeeting>? meetings,
  FolderTree? folders,
  bool Function(String name)? canMakeNotebook,
  bool showHidden = false,
  bool hiddenUnlocked = false,
  bool askKapyAi = false,
  SettingsHost? settingsIndex,
  TagShelf? tags,
  Note? tagNote,
  Note? fileNote,
  ({Note note, String action})? timeNote,
  bool? focusMode,
  ValueListenable<MeetingRecorderState>? recording,
  List<TagMark> Function(String noteId)? marksOf,
  bool phone = false,
  bool drawings = false,
  TextEditingController? field,
  Future<void> Function(TaskItem item, {required bool done})? onSetTaskDone,
  Rect? from,
}) {
  Widget build(BuildContext context) {
    final menu = CommandMenu(
      notes: notes,
      shortcuts: shortcuts,
      space: space,
      destinations: destinations,
      recentIds: recentIds,
      displayTime: displayTime,
      taskLabel: taskLabel,
      tasks: tasks,
      meetings: meetings,
      folders: folders,
      canMakeNotebook: canMakeNotebook,
      showHidden: showHidden,
      hiddenUnlocked: hiddenUnlocked,
      askKapyAi: askKapyAi,
      settingsIndex: settingsIndex,
      tags: tags,
      tagNote: tagNote,
      fileNote: fileNote,
      timeNote: timeNote,
      focusMode: focusMode,
      recording: recording,
      phone: phone,
      drawings: drawings,
      field: field,
      onSetTaskDone: onSetTaskDone,
      from: from,
      onChosen: (choice) => Navigator.of(context).pop(choice),
    );
    return marksOf == null ? menu : TagMarks(marksOf: marksOf, child: menu);
  }

  // No notice lies over the menu's field, hints or results: one showing, or
  // one that comes while it is open, waits with its time paused and comes
  // back once the menu has gone (KAP-1049).
  Toast.hold(true);
  return _showCommandMenuRoute(
    context,
    phone: phone,
    build: (context) => _HoldsToasts(child: build(context)),
  );
}

/// Lets go of [Toast.hold] as the menu leaves the screen, not as it starts
/// to go, so a notice coming back never shows over it on its way out.
class _HoldsToasts extends StatefulWidget {
  const _HoldsToasts({required this.child});

  final Widget child;

  @override
  State<_HoldsToasts> createState() => _HoldsToastsState();
}

class _HoldsToastsState extends State<_HoldsToasts> {
  @override
  void dispose() {
    Toast.hold(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

Future<CommandChoice?> _showCommandMenuRoute(
  BuildContext context, {
  required bool phone,
  required WidgetBuilder build,
}) {
  final palette = context.palette;
  if (phone &&
      AppPlatform.isAndroid &&
      windowLayout(context) == WindowLayout.phone) {
    return Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<CommandChoice>(
        fullscreenDialog: true,
        builder: (context) => Scaffold(
          backgroundColor: palette.sidebarBackground,
          body: SafeArea(child: build(context)),
        ),
      ),
    );
  }
  if (phone) {
    return showTouchSheet<CommandChoice>(
      context,
      useRootNavigator: true,
      useSafeArea: true,
      routeSettings: const TypingPopupSettings(),
      backgroundColor: palette.sidebarBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(14)),
      ),
      builder: (context) =>
          FractionallySizedBox(heightFactor: 1, child: build(context)),
    );
  }
  // It grows out of the bar at the page's foot, over the page left in view:
  // no scrim (Liquid Glass check, item 2).
  // The whole window, as [from] is measured in it.
  return showDialog<CommandChoice>(
    context: context,
    barrierColor: Colors.transparent,
    useSafeArea: false,
    routeSettings: const TypingPopupSettings(),
    builder: (context) => ClearOfWindowButtons(child: build(context)),
  );
}

class CommandMenu extends StatefulWidget {
  const CommandMenu({
    super.key,
    required this.notes,
    required this.shortcuts,
    required this.space,
    required this.destinations,
    required this.recentIds,
    required this.displayTime,
    required this.taskLabel,
    required this.onChosen,
    this.tasks,
    this.meetings,
    this.folders,
    this.canMakeNotebook,
    this.showHidden = false,
    this.hiddenUnlocked = false,
    this.askKapyAi = false,
    this.settingsIndex,
    this.tags,
    this.tagNote,
    this.fileNote,
    this.timeNote,
    this.focusMode,
    this.recording,
    this.phone = false,
    this.drawings = false,
    this.field,
    this.onSetTaskDone,
    this.box,
    this.from,
  });

  /// Where the bar at the page's foot that it grows out of stands on screen:
  /// the field takes the bar's place, with the results rising above it. Null
  /// where the page has no bar, which leaves it at the window's foot.
  final Rect? from;

  /// Whether only the note shows, for the action that turns it on or off.
  /// Null where there is nothing around the note to put away.
  final bool? focusMode;

  /// The meeting recording, while meeting notes are on: Record meeting
  /// starts one, and Off the record and Stop recording act on the one under
  /// way. Null where meetings aren't recorded.
  final ValueListenable<MeetingRecorderState>? recording;

  /// Inside the ask bar's box (KAP-1000): the results alone, under the box's
  /// own [field], in one card that lists from the bottom, with Ask Kapy last,
  /// nearest the thumb, and a note whose title is exactly what was typed just
  /// above it. Before typing it lists only the recent notes, and those only
  /// without Kapy AI, whose suggestions take their place. The box's return
  /// opens the first row through it while Kapy AI is off.
  final KapyAskMatches? box;

  /// A phone's Quick find: full height, with Cancel (or Android's back
  /// arrow), scope pills, and tasks that check off in place.
  final bool phone;

  /// Opens on the Drawings scope rather than All.
  final bool drawings;

  /// The field's words, kept by the caller so Quick find can open again
  /// with them, as a phone's does on the way back from a note it opened.
  final TextEditingController? field;

  /// Checks a task off, or back on, without leaving Quick find.
  final Future<void> Function(TaskItem item, {required bool done})?
  onSetTaskDone;

  final NotesStore notes;
  final ShortcutPrefs shortcuts;
  final LibrarySpace space;
  final List<LibrarySpace> destinations;
  final List<String> recentIds;
  final DateTime Function(DateTime) displayTime;
  final String Function(Note) taskLabel;
  final ValueChanged<CommandChoice> onChosen;
  final TaskBoard? tasks;

  /// The meetings the calendar already holds, which typing finds by title
  /// or by who's in them. Finding reads no calendar. Null where the build
  /// has no calendar.
  final List<FoundMeeting>? meetings;

  /// The person's folders, which typing finds by name. Null where a folder
  /// can't open.
  final FolderTree? folders;

  /// Whether a typed name can become a notebook, the same check Move uses.
  /// Null offers no New notebook row.
  final bool Function(String name)? canMakeNotebook;
  final bool showHidden;
  final bool hiddenUnlocked;
  final bool askKapyAi;

  /// Builds the invisible settings that lend their search index, so Settings
  /// results come from the same index as settings search. Null leaves them
  /// out.
  final SettingsHost? settingsIndex;

  /// The person's tags, null where there are none to offer.
  final TagShelf? tags;

  /// The note Tag note... tags: the one open, or null for none.
  final Note? tagNote;

  /// The note Move to folder… files: the one open, where folders can hold
  /// it, or null.
  final Note? fileNote;

  /// The note whose time [action] sets or changes, as its menu words it:
  /// the one open, where it can take a time, or null.
  final ({Note note, String action})? timeNote;

  /// How many of each kind the menu shows.
  static const int perKind = 3;

  @override
  State<CommandMenu> createState() => _CommandMenuState();
}

/// One line of the menu: a section's heading, or a row that does something.
class _Line {
  const _Line.heading(String this.heading)
    : icon = null,
      leading = null,
      title = '',
      choice = null,
      action = null,
      detail = null,
      task = null,
      item = null,
      trailing = null,
      keycap = null,
      noteId = null,
      muted = false;

  const _Line.row({
    this.icon,
    this.leading,
    required this.title,
    this.choice,
    this.action,
    this.detail,
    this.task,
    this.item,
    this.trailing,
    this.keycap,
    this.noteId,
    this.muted = false,
  }) : heading = null;

  final String? heading;
  final KapyIconData? icon;

  /// What stands before the title in place of [icon], as a tag's dot does.
  final Widget? leading;
  final String title;
  final CommandChoice? choice;

  /// What a row does that stays in the menu instead of choosing.
  final VoidCallback? action;

  /// The line under a note's title that explains why it matched.
  final String? detail;

  /// The note a task is in, named after the task's words.
  final Note? task;

  /// The task a phone row checks off in place.
  final TaskItem? item;
  final String? trailing;
  final String? keycap;

  /// The note a result opens, whose first tag's dot sits before its date.
  final String? noteId;

  /// In the quieter ink, as the row pointing into Archive is.
  final bool muted;

  /// The same row with [detail] under its title.
  _Line under(String? detail) => _Line.row(
    icon: icon,
    leading: leading,
    title: title,
    choice: choice,
    action: action,
    detail: detail,
    task: task,
    item: item,
    trailing: trailing,
    keycap: keycap,
    noteId: noteId,
    muted: muted,
  );
}

/// What someone might type for Focus mode: its name, what it was called in
/// 1.37.0, and the words for what it does or other apps call it.
const _focusModeWords = [
  'focus mode',
  'just the note',
  'hide everything',
  'distraction free',
  'full screen',
  'zen mode',
  'show everything',
];

/// What someone might type for Record meeting.
const _recordWords = [
  'record meeting',
  'record a meeting',
  'start recording',
  'record the room',
  'record call',
];

/// What someone might type for the recording under way's two commands.
const _stopWords = ['stop recording', 'end recording', 'stop meeting'];
const _offWords = ['off the record', 'pause recording'];
const _resumeWords = ['resume recording', 'back on the record'];

class _CommandMenuState extends State<CommandMenu> {
  late final TextEditingController _field =
      widget.field ?? TextEditingController();
  final ScrollController _scroll = ScrollController();
  final Map<int, GlobalKey> _rowKeys = {};
  late List<_Line> _lines = _build(_field.text);
  late int _highlight = _rows.firstOrNull ?? 0;

  /// Where the pointer was when the rows last appeared under it, and whether
  /// it has moved since. A pointer that has not moved must not light a row
  /// the list builds under it.
  Offset? _pointerAt;
  bool _pointerMoved = false;

  SettingsIndex? _settings;

  /// What the results are narrowed to: a phone's pills change it.
  late _Scope _scope = widget.drawings ? _Scope.drawings : _Scope.all;

  /// In the box, what its field held when the results were last built.
  String _searched = '';

  @override
  void initState() {
    super.initState();
    widget.recording?.addListener(_recordingChanged);
    final box = widget.box;
    if (box == null) return;
    _searched = _field.text;
    _field.addListener(_followBox);
    box.pickFirst = () {
      if (_rows.firstOrNull case final first?) _choose(first);
    };
  }

  /// The box's field changed: its words, not only its caret.
  void _followBox() {
    if (_field.text == _searched) return;
    _searched = _field.text;
    _search(_field.text);
  }

  /// Tasks checked off here, which keep their rows until Quick find closes.
  final Set<String> _done = {};

  bool _shows(_Scope scope) => _scope == _Scope.all || _scope == scope;

  /// Kapy AI is offered only while the menu searches everything.
  bool get _asks => widget.askKapyAi && _scope == _Scope.all;

  /// The tag list for the open note, once Tag note... is chosen: it takes
  /// the place of the menu's results and of its field.
  TagPickerController? _picker;

  /// A recording that starts or ends while the menu is open changes its
  /// rows, keeping the row picked where it still is.
  void _recordingChanged() {
    if (!mounted) return;
    final picked = _lines.elementAtOrNull(_highlight)?.title;
    setState(() {
      _lines = _build(_field.text);
      _rowKeys.clear();
      _pointerAt = null;
      _pointerMoved = false;
      final again = _rows.where((row) => _lines[row].title == picked);
      _highlight = again.firstOrNull ?? _rows.firstOrNull ?? 0;
    });
  }

  /// What the menu offers for the meeting recording now: Record meeting, or
  /// for the one under way Off the record (Resume recording) and Stop
  /// recording. Empty where meetings aren't recorded.
  List<({_Line line, List<String> names})> get _recordingRows {
    final state = widget.recording?.value;
    if (state == null) return const [];
    if (state is! InProgress) {
      return const [
        (
          line: _Line.row(
            icon: KapyIcons.micRounded,
            title: 'Record meeting',
            choice: RecordMeetingChoice(),
          ),
          names: _recordWords,
        ),
      ];
    }
    final off = state is OffTheRecord;
    return [
      (
        line: _Line.row(
          icon: off ? KapyIcons.playRounded : KapyIcons.pauseRounded,
          title: off ? 'Resume recording' : 'Off the record',
          choice: const OffTheRecordChoice(),
        ),
        names: off ? _resumeWords : _offWords,
      ),
      (
        line: const _Line.row(
          icon: KapyIcons.stopRounded,
          title: 'Stop recording',
          choice: StopRecordingChoice(),
        ),
        names: _stopWords,
      ),
    ];
  }

  @override
  void dispose() {
    widget.recording?.removeListener(_recordingChanged);
    if (widget.box case final box?) {
      _field.removeListener(_followBox);
      box.pickFirst = null;
    }
    _picker?.dispose();
    if (widget.field == null) _field.dispose();
    _scroll.dispose();
    super.dispose();
  }

  List<int> get _rows => [
    for (var index = 0; index < _lines.length; index++)
      if (_lines[index].heading == null) index,
  ];

  String? _keycap(ShortcutAction action) =>
      widget.shortcuts.hintFor(action)?.keycapLabel;

  /// New note's key makes whatever the section on screen makes, so the row
  /// shows it only where that is a note.
  String? get _newNoteKey =>
      widget.space == LibrarySpace.tasks ||
          widget.space == LibrarySpace.drawings
      ? null
      : _keycap(ShortcutAction.newNote);

  /// When a result was last changed, as Paper 1V10-0 writes it: the weekday
  /// and the day within a week ("Sun 16"), then the day and the month
  /// ("29 Sep"), with the year only when it is not this one.
  String _date(Note note) {
    final shown = widget.displayTime(note.updatedAt);
    final now = widget.displayTime(widget.notes.now());
    final days = DateTime.utc(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime.utc(shown.year, shown.month, shown.day)).inDays;
    if (days.abs() < 7) return SidebarTimestamp.weekdayAndDay(shown);
    final date = '${shown.day} ${SidebarTimestamp.shortMonth(shown)}';
    return shown.year == now.year ? date : '$date ${shown.year}';
  }

  /// What typing finds a meeting by: its title and who's in it.
  static String _meetingWords(CalendarEvent event) => [
    event.title,
    for (final person in [?event.organizer, ...event.attendees])
      if (!person.self) ...[?person.name, ?person.email],
  ].join(' ').toLowerCase();

  /// A meeting as a result (V08): its calendar's dot, its title, and when:
  /// "Today · 11:00", or "Wed 9" further off.
  _Line _meetingRow(FoundMeeting meeting, DateTime now) {
    final event = meeting.event;
    final start = eventStart(event);
    final days = DateTime.utc(
      start.year,
      start.month,
      start.day,
    ).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
    final day = switch (days) {
      0 => 'Today',
      1 => 'Tomorrow',
      _ => SidebarTimestamp.weekdayAndDay(start),
    };
    return _Line.row(
      leading: Container(
        width: 7,
        height: 7,
        decoration: BoxDecoration(color: meeting.color, shape: BoxShape.circle),
      ),
      title: event.title,
      trailing: event.allDay || days.abs() > 1
          ? day
          : '$day · ${clockTime(start)}',
      choice: OpenMeetingChoice(event),
    );
  }

  /// [TaskBoard.listsAsNote] while there are tasks to show.
  bool Function(Note note) get _listsAsNote => widget.tasks == null
      ? (_) => true
      : TaskBoard.listsAsNote(widget.notes.notes);

  /// A note as a result. The note new tasks go into opens Tasks, which
  /// shows what it holds.
  _Line _noteRow(Note note, {String? detail, int? at, bool asNote = true}) =>
      _Line.row(
        icon: !asNote
            ? KapyIcons.tasksOutlined
            : note.isHidden
            ? KapyIcons.lockRounded
            : note.isDrawing
            ? KapyIcons.penRounded
            : KapyIcons.noteOutlined,
        title: note.name,
        detail: detail,
        trailing: _date(note),
        noteId: note.id,
        choice: asNote
            ? OpenNoteChoice(note, at: at)
            : const GoToChoice(LibrarySpace.tasks),
      );

  _Line _taskRow(TaskItem task) => _Line.row(
    icon: KapyIcons.tasksOutlined,
    title: task.words,
    task: task.note,
    item: widget.phone && widget.onSetTaskDone != null ? task : null,
    choice: OpenTaskChoice(task),
  );

  /// A setting as settings search shows it: its category and heading under
  /// the name, and what it is set to at the end, as a key for a shortcut.
  _Line _settingRow(SettingsSearchEntry<SettingsSection> entry) {
    final heading = entry.group;
    final target = entry.target;
    final action = target != null && target.startsWith('shortcut-row-')
        ? ShortcutAction.values.asNameMap()[target.substring(13)]
        : null;
    return _Line.row(
      icon: entry.icon,
      title: entry.title,
      detail: entry.target == null
          ? entry.description
          : heading == null ||
                heading.toLowerCase() == entry.title.toLowerCase()
          ? entry.sectionLabel
          : '${entry.sectionLabel} › $heading',
      trailing: action == null ? entry.value : null,
      keycap: action == null ? null : _keycap(action),
      choice: RevealSettingChoice(
        entry.section,
        entry.target,
        page: entry.page,
      ),
    );
  }

  List<_Line> _build(String query) {
    final text = query.trim();
    if (widget.box != null) {
      return _apart(
        text.isEmpty
            ? (widget.askKapyAi ? const [] : _recentLines())
            : _inBox(_whileTyping(text), text),
      );
    }
    return _apart(text.isEmpty ? _beforeTyping() : _whileTyping(text));
  }

  /// What typing finds, as the box lists it: meetings under Calendar, and
  /// at the end, nearest the box, a note titled exactly what was typed, then
  /// Ask Kapy, which return also does.
  List<_Line> _inBox(List<_Line> lines, String text) {
    final typed = text.toLowerCase();
    bool exact(_Line line) =>
        line.choice is OpenNoteChoice &&
        line.title.trim().toLowerCase() == typed;
    final kept = [
      for (final line in lines)
        if (line.heading == 'Meetings')
          const _Line.heading('Calendar')
        else if (line.choice is! AskKapyAiChoice && !exact(line))
          line,
    ];
    return [
      for (final (index, line) in kept.indexed)
        // A heading left with no rows under it goes with them; Nothing
        // matches stays.
        if (line.heading == null ||
            line.heading!.startsWith('No') ||
            (index + 1 < kept.length && kept[index + 1].heading == null))
          line,
      ...lines.where(exact),
      if (widget.askKapyAi)
        _Line.row(
          leading: const _AskMark(),
          title: 'Ask Kapy about “$text”',
          choice: AskKapyAiChoice(text),
        ),
    ];
  }

  /// The notes opened last, as the box lists them before typing.
  List<_Line> _recentLines() {
    final notes = widget.notes;
    final listed = _listsAsNote;
    final recent = [
      for (final id in widget.recentIds)
        if (notes.byId(id) case final note?
            when listed(note) &&
                !note.isArchived &&
                !note.isTrashed &&
                (!note.isHidden || widget.hiddenUnlocked))
          note,
    ].take(CommandMenu.perKind);
    return [
      if (recent.isNotEmpty) ...[
        const _Line.heading('Recent'),
        for (final note in recent) _noteRow(note),
      ],
    ];
  }

  /// [lines] with no two notes' rows alike (KAP-893). Notes that share a
  /// name, and whatever the row says under it and beside it, each say under
  /// it the line the notes list shows under the name, or, where that tells
  /// them no further apart, when each was last edited.
  List<_Line> _apart(List<_Line> lines) {
    String face(_Line line) =>
        '${line.title}\n${line.detail}\n${line.trailing}';
    final alike = <String, List<Note>>{};
    for (final line in lines) {
      if (widget.notes.byId(line.noteId ?? '') case final note?) {
        (alike[face(line)] ??= []).add(note);
      }
    }
    if (alike.values.every((notes) => notes.length < 2)) return lines;
    String? under(Note note) => NoteGlance.of(note, null).line;
    return [
      for (final line in lines)
        switch (alike[face(line)]) {
          final notes? when notes.length > 1 => line.under(
            notes.map(under).toSet().length == notes.length &&
                    !notes.any((note) => under(note) == null)
                ? under(widget.notes.byId(line.noteId!)!)
                : SidebarTimestamp.edited(
                    widget.notes.byId(line.noteId!)!.updatedAt,
                    now: widget.notes.now(),
                    displayTime: widget.displayTime,
                  ),
          ),
          _ => line,
        },
    ];
  }

  List<_Line> _beforeTyping() {
    final notes = widget.notes;
    final listed = _listsAsNote;
    final recent = [
      for (final id in widget.recentIds)
        if (notes.byId(id) case final note?
            when listed(note) &&
                !note.isArchived &&
                !note.isTrashed &&
                (!note.isHidden || widget.hiddenUnlocked) &&
                switch (_scope) {
                  _Scope.all => true,
                  _Scope.notes => !note.isDrawing,
                  _Scope.drawings => note.isDrawing,
                  _Scope.tasks || _Scope.meetings => false,
                })
          note,
    ].take(CommandMenu.perKind);
    if (_scope == _Scope.meetings) {
      final now = widget.notes.now();
      return [
        const _Line.heading('Meetings'),
        for (final meeting in [
          for (final meeting in widget.meetings ?? const <FoundMeeting>[])
            if (eventEnd(meeting.event).isAfter(now)) meeting,
        ].take(CommandMenu.perKind * 2))
          _meetingRow(meeting, now),
      ];
    }
    if (_scope == _Scope.tasks) {
      return [
        const _Line.heading('Tasks'),
        for (final task in (widget.tasks?.open ?? const <TaskItem>[]).take(
          CommandMenu.perKind * 2,
        ))
          _taskRow(task),
      ];
    }
    if (_scope != _Scope.all) {
      return [
        if (recent.isNotEmpty) ...[
          const _Line.heading('Recent'),
          for (final note in recent) _noteRow(note),
        ],
      ];
    }
    return [
      if (recent.isNotEmpty) ...[
        const _Line.heading('Recent'),
        for (final note in recent) _noteRow(note),
      ],
      const _Line.heading('Create'),
      _Line.row(
        icon: KapyIcons.noteOutlined,
        title: 'New note',
        keycap: _newNoteKey,
        choice: const NewNoteChoice(),
      ),
      if (widget.tasks != null)
        _Line.row(
          icon: KapyIcons.tasksOutlined,
          title: 'New task',
          keycap: _keycap(ShortcutAction.newTask),
          choice: const NewTaskChoice(),
        ),
      _Line.row(
        icon: KapyIcons.penRounded,
        title: 'New drawing',
        keycap: _keycap(ShortcutAction.newDrawing),
        choice: const NewDrawingChoice(),
      ),
      if (_recordingRows case final rows when rows.isNotEmpty) ...[
        if (widget.recording!.value is InProgress)
          const _Line.heading('Recording'),
        for (final row in rows) row.line,
      ],
      const _Line.heading('Go to'),
      for (final space in widget.destinations)
        _Line.row(
          icon: switch (space) {
            LibrarySpace.notes => KapyIcons.noteOutlined,
            LibrarySpace.tasks => KapyIcons.tasksOutlined,
            LibrarySpace.calendar => KapyIcons.calendarDateOutlined,
            LibrarySpace.drawings => KapyIcons.penRounded,
            LibrarySpace.shared => KapyIcons.groupOutlined,
          },
          title: space == LibrarySpace.notes ? 'Notes' : space.title,
          keycap: switch (space) {
            LibrarySpace.notes => _keycap(ShortcutAction.showNotes),
            LibrarySpace.tasks => _keycap(ShortcutAction.showTasks),
            LibrarySpace.calendar => _keycap(ShortcutAction.showCalendar),
            LibrarySpace.drawings => _keycap(ShortcutAction.showDrawings),
            LibrarySpace.shared => _keycap(ShortcutAction.showShared),
          },
          choice: GoToChoice(space),
        ),
      if (widget.showHidden)
        const _Line.row(
          icon: hiddenIcon,
          title: 'Hidden',
          choice: ShowNotesChoice(NotesShow.hidden),
        ),
      _Line.row(
        icon: archiveIcon,
        title: 'Archive',
        keycap: _keycap(ShortcutAction.showArchive),
        choice: const ShowNotesChoice(NotesShow.archive),
      ),
      const _Line.row(
        icon: trashIcon,
        title: 'Recently deleted',
        choice: ShowNotesChoice(NotesShow.trash),
      ),
      _Line.row(
        icon: KapyIcons.settingsGearOutlined,
        title: 'Settings',
        keycap: _keycap(ShortcutAction.openSettings),
        choice: const OpenSettingsChoice(),
      ),
    ];
  }

  /// How well [name] fits the words being typed ([lowered], whole, and
  /// [terms], each): 3 where it is those words, 2 where it starts with
  /// them, 1 where every word starts a word of it, else 0. A trailing …
  /// is not part of a name.
  static int _nameFit(String name, String lowered, List<String> terms) {
    final named = name.toLowerCase().replaceAll('…', '').trim();
    if (lowered.isEmpty) return 0;
    if (named == lowered) return 3;
    if (named.startsWith(lowered)) return 2;
    final words = named.split(RegExp(r'[^\p{L}\p{N}]+', unicode: true));
    return terms.isNotEmpty &&
            terms.every((term) => words.any((word) => word.startsWith(term)))
        ? 1
        : 0;
  }

  /// A notebook named [text], when nothing matched and the words can be a
  /// notebook name. A setting that matches counts, even in Notes. Null
  /// offers nothing, including where that check is absent.
  String? _newNotebookName(String text, {required bool nothingMatches}) {
    final offer = widget.canMakeNotebook;
    if (offer == null || !nothingMatches) return null;
    if (_scope != _Scope.all && _scope != _Scope.notes) return null;
    final name = text.trim();
    if (name.isEmpty || !offer(name)) return null;
    return name;
  }

  /// The notes list's search as it always matched: every word, in any order,
  /// quoted phrases kept together, across My notes and Shared, and Hidden
  /// while it is unlocked. Up to [CommandMenu.perKind] of each kind, then what
  /// the words can become, then how many more Archive holds.
  List<_Line> _whileTyping(String text) {
    final tags = widget.tags;
    if (tags != null && text.startsWith('#')) return _tagLines(tags, text);
    final notes = widget.notes;
    final wordStart = WordStartCheck();
    final found = [
      ...notes.search(text, wordStart: wordStart),
      if (widget.hiddenUnlocked)
        ...notes.searchHidden(text, wordStart: wordStart),
    ];
    final terms = noteSearchTerms(text);
    final lowered = text.trim().toLowerCase();
    int fit(String name) => _nameFit(name, lowered, terms);
    // A name being typed comes first, pinned still first among its like;
    // past that, the list's own order.
    List<Note> byName(Iterable<Note> notes) => [
      for (final level in const [3, 2, 1, 0])
        for (final note in notes)
          if (fit(note.name) == level) note,
    ];
    final written = byName(found.where((note) => !note.isDrawing));
    final listed = _listsAsNote;
    final drawings = byName(found.where((note) => note.isDrawing));
    // Those added today first, newest first, so a task just added is never
    // the one cut; "Show all N in Tasks" opens the rest in Find a task.
    final board = widget.tasks;
    final at = widget.notes.now();
    final dayStart = DateTime(at.year, at.month, at.day).millisecondsSinceEpoch;
    final foundTasks = [
      for (final task in board?.open ?? const <TaskItem>[])
        if (terms.every(task.words.toLowerCase().contains)) task,
    ];
    final tasks = [
      ...[
        for (final task in foundTasks)
          if (task.entry.addedAt >= dayStart) task,
      ]..sort((a, b) => b.entry.addedAt.compareTo(a.entry.addedAt)),
      for (final task in foundTasks)
        if (task.entry.addedAt < dayStart) task,
    ].take(CommandMenu.perKind).toList();
    // As many as Find a task then shows: by its own filter, done and later
    // tasks too.
    final allFound = board == null
        ? 0
        : [
            ...board.open,
            ...board.done,
          ].where((task) => board.finds(task, terms)).length;
    final now = widget.notes.now();
    final meetings =
        [
          for (final meeting in widget.meetings ?? const <FoundMeeting>[])
            if (terms.every(_meetingWords(meeting.event).contains)) meeting,
        ]..sort(
          (a, b) => a.event.start
              .difference(now)
              .abs()
              .compareTo(b.event.start.difference(now).abs()),
        );
    final tree = widget.folders;
    final folders = [
      for (final folder in tree?.folders ?? const <Folder>[])
        if (terms.every(
          (term) =>
              folder.name.toLowerCase().contains(term) || namesNotebooks(term),
        ))
          folder,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final archived = notes.searchArchived(text).length;
    // Where something of the person's has the words at the start of a word,
    // a setting that only has them inside one is left out. Tasks are in notes
    // and drawings are notes, so [found] answers for all three.
    final settings = [
      for (final entry in searchSettings<SettingsSection>(
        _settings?.call() ?? const [],
        text,
        midWord: !wordStart.found,
      ))
        if (entry.elsewhere == null) entry,
    ].take(CommandMenu.perKind);
    final tagNote = widget.tagNote;
    final fileNote = widget.fileNote;
    final timeNote = widget.timeNote;
    final named = lowered.length >= 2;
    // Each with the names it is found by, its title among them.
    final offered = <({_Line line, List<String> names})>[
      if (tags != null &&
          tagNote != null &&
          named &&
          'tag note'.startsWith(lowered))
        (
          line: _Line.row(
            icon: KapyIcons.tagRounded,
            title: 'Tag note…',
            trailing: tagNote.name,
            action: () => setState(
              () => _picker = TagPickerController(
                shelf: tags,
                noteIds: [tagNote.id],
              ),
            ),
          ),
          names: const ['tag note'],
        ),
      if (fileNote != null &&
          named &&
          ('move to notebook'.startsWith(lowered) ||
              'move to folder'.startsWith(lowered)))
        (
          line: _Line.row(
            icon: KapyIcons.folderMoveOutlined,
            title: 'Move to notebook…',
            trailing: fileNote.name,
            choice: MoveToFolderChoice(fileNote),
          ),
          names: const ['move to notebook', 'move to folder'],
        ),
      if (widget.focusMode case final on?
          when named && _focusModeWords.any((w) => w.startsWith(lowered)))
        (
          line: _Line.row(
            icon: KapyIcons.fullScreenRounded,
            title: 'Focus mode',
            trailing: on ? 'On' : null,
            keycap: _keycap(ShortcutAction.focusMode),
            choice: const FocusModeChoice(),
          ),
          names: _focusModeWords,
        ),
      for (final row in _recordingRows)
        if (named && row.names.any((name) => name.startsWith(lowered))) row,
      if (timeNote != null &&
          named &&
          timeNote.action.toLowerCase().startsWith(lowered))
        (
          line: _Line.row(
            icon: ReminderIcons.bell,
            title: timeNote.action,
            trailing: timeNote.note.name,
            choice: NoteTimeChoice(timeNote.note),
          ),
          names: [timeNote.action],
        ),
    ];
    final actions = [for (final action in offered) action.line];
    // Actions and settings lead only where their name fits the words
    // better than everything of the person's own that was found; at a tie
    // the person's own things win.
    final shown = <int>[
      if (_shows(_Scope.meetings))
        for (final meeting in meetings.take(CommandMenu.perKind))
          fit(meeting.event.title),
      if (_shows(_Scope.notes))
        for (final note in written.take(CommandMenu.perKind)) fit(note.name),
      if (tree != null)
        for (final folder in folders.take(CommandMenu.perKind))
          fit(folder.name),
      if (_shows(_Scope.tasks))
        for (final task in tasks) fit(task.words),
      if (_shows(_Scope.drawings))
        for (final note in drawings.take(CommandMenu.perKind)) fit(note.name),
    ];
    final ownFit = shown.fold(-1, math.max);
    // Part of one of an action's other names ranks after a title that has
    // the words: only the whole of one leads it there.
    final actionsFirst =
        actions.isNotEmpty &&
        [
              for (final action in offered) ...[
                fit(action.line.title),
                for (final name in action.names)
                  if (ownFit < 1 || name == lowered) fit(name),
              ],
            ].reduce(math.max) >
            ownFit;
    final settingsFirst =
        settings.isNotEmpty && fit(settings.first.title) > ownFit;
    final settingsLines = [
      if (settings.isNotEmpty) ...[
        const _Line.heading('Settings'),
        for (final entry in settings) _settingRow(entry),
      ],
    ];
    final all = _scope == _Scope.all;
    final make = widget.phone || _scope == _Scope.drawings;
    final anything =
        (all && actions.isNotEmpty) ||
        (all && settingsLines.isNotEmpty) ||
        (_shows(_Scope.notes) && (written.isNotEmpty || archived > 0)) ||
        (all && tree != null && folders.isNotEmpty) ||
        (_shows(_Scope.meetings) && meetings.isNotEmpty) ||
        (_shows(_Scope.tasks) && tasks.isNotEmpty) ||
        (_shows(_Scope.drawings) && drawings.isNotEmpty);
    final actionLines = [
      if (actions.isNotEmpty) ...[const _Line.heading('Actions'), ...actions],
    ];
    return [
      if (all && actionsFirst) ...actionLines,
      if (all && settingsFirst) ...settingsLines,
      if (_shows(_Scope.meetings) && meetings.isNotEmpty) ...[
        const _Line.heading('Meetings'),
        for (final meeting in meetings.take(CommandMenu.perKind))
          _meetingRow(meeting, now),
      ],
      if (_shows(_Scope.notes) && written.isNotEmpty) ...[
        const _Line.heading('Notes'),
        for (final note in written.take(CommandMenu.perKind))
          _noteRow(
            note,
            detail: note.matchSnippet(text),
            at: note.matchOffset(text),
            asNote: listed(note),
          ),
      ],
      if (all && tree != null && folders.isNotEmpty) ...[
        const _Line.heading('Notebooks'),
        for (final folder in folders.take(CommandMenu.perKind))
          _Line.row(
            icon: KapyIcons.folderOutlined,
            title: folder.name,
            trailing: switch (tree.pathOf(folder.id)) {
              [...final above, _] when above.isNotEmpty => [
                for (final place in above) place.name,
              ].join(' › '),
              _ => null,
            },
            choice: OpenFolderChoice(folder.id),
          ),
      ],
      if (_shows(_Scope.tasks) && tasks.isNotEmpty) ...[
        const _Line.heading('Tasks'),
        for (final task in tasks) _taskRow(task),
        if (allFound > tasks.length)
          _Line.row(
            icon: KapyIcons.searchRounded,
            title: 'Show all $allFound in Tasks',
            choice: FindTasksChoice(text),
          ),
      ],
      if (_shows(_Scope.drawings) && drawings.isNotEmpty) ...[
        const _Line.heading('Drawings'),
        for (final note in drawings.take(CommandMenu.perKind)) _noteRow(note),
      ],
      if (all && !actionsFirst) ...actionLines,
      if (all && !settingsFirst) ...settingsLines,
      if (!anything)
        _Line.heading(switch (_scope) {
          _Scope.all => 'Nothing matches',
          _Scope.notes => 'No notes match',
          _Scope.meetings => 'No meetings match',
          _Scope.tasks => 'No tasks match',
          _Scope.drawings => 'No drawings match',
        }),
      _Line.heading(make ? 'Make' : 'Use “$text”'),
      for (final made in _creates(
        text,
        make: make,
        context: context,
        nothingMatches: !anything && settings.isEmpty,
      ))
        made,
      if (make && _scope == _Scope.drawings)
        _Line.row(
          icon: KapyIcons.penRounded,
          title: 'New drawing',
          keycap: _keycap(ShortcutAction.newDrawing),
          choice: const NewDrawingChoice(),
        ),
      if (_shows(_Scope.notes) && archived > 0)
        _Line.row(
          icon: archiveIcon,
          title: '$archived more in Archive',
          muted: true,
          choice: SearchArchiveChoice(text),
        ),
      if (_asks)
        _Line.row(
          icon: KapyIcons.sparklesOutlined,
          title: 'Ask Kapy: $text',
          keycap: 'tab',
          choice: AskKapyAiChoice(text),
        ),
    ];
  }

  /// What # lists: the tags, in the person's order with their counts, whose
  /// names hold the letters after it.
  List<_Line> _tagLines(TagShelf tags, String text) {
    final name = text.substring(1).trim();
    final matches = [
      for (final entry in tags.listed())
        if (entry.tag.name.v.toLowerCase().contains(name.toLowerCase())) entry,
    ];
    if (matches.isEmpty) {
      return [
        _Line.heading(name.isEmpty ? 'No tags yet' : 'No tag named “$name”'),
      ];
    }
    return [
      const _Line.heading('Filter by tag'),
      for (final entry in matches)
        _Line.row(
          leading: TagDot(tagColourOf(entry.tag.colour.v)),
          title: entry.tag.name.v,
          trailing: '${entry.count}',
          choice: FilterTagChoice(entry.tag.id),
        ),
    ];
  }

  /// New note leads, then New task, then New notebook, as on a phone. In
  /// the Tasks scope New task stays first.
  List<_Line> _creates(
    String text, {
    required bool make,
    required BuildContext context,
    required bool nothingMatches,
  }) {
    final task = widget.tasks != null && (make ? _scope == _Scope.tasks : true)
        ? _Line.row(
            icon: KapyIcons.tasksOutlined,
            title: make ? 'New task “$text”' : 'New task: $text',
            keycap: _keycap(ShortcutAction.newTask),
            choice: NewTaskChoice(text),
          )
        : null;
    final note = !make || _shows(_Scope.notes)
        ? _Line.row(
            icon: KapyIcons.noteOutlined,
            leading: make
                ? KapyIcon(
                    KapyIcons.addRounded,
                    size: 18,
                    color: context.palette.accent,
                  )
                : null,
            title: make ? 'New note “$text”' : 'New note: $text',
            keycap: _newNoteKey,
            choice: NewNoteChoice(text),
          )
        : null;
    final notebook = switch (_newNotebookName(
      text,
      nothingMatches: nothingMatches,
    )) {
      final name? => _Line.row(
        icon: KapyIcons.folderAddOutlined,
        title: widget.phone ? 'New notebook “$name”' : 'New notebook: $name',
        choice: NewNotebookChoice(name),
      ),
      _ => null,
    };
    return [
      for (final row
          in _scope == _Scope.tasks
              ? [task, note, notebook]
              : [note, task, notebook])
        ?row,
    ];
  }

  /// A pointer lights a row only after it has moved. One resting where a
  /// row is built must not pick that row.
  void _pointed(Offset position, int index) {
    if (!_pointerMoved) {
      final at = _pointerAt;
      if (at == null) {
        _pointerAt = position;
        return;
      }
      if ((position - at).distance <= 1) return;
      _pointerMoved = true;
    }
    if (_highlight == index) return;
    setState(() => _highlight = index);
  }

  void _search(String query) {
    setState(() {
      _lines = _build(query);
      _rowKeys.clear();
      _pointerAt = null;
      _pointerMoved = false;
      _highlight = _rows.firstOrNull ?? 0;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  /// Whether it lists from the bottom up over the bar: on a computer or a
  /// tablet, where the field is in the bar's place under the results.
  bool get _fromBelow => !widget.phone && widget.box == null;

  /// The narrowest it grows, so a result's title and its date both show.
  static const double _leastWidth = 480;

  /// The least it keeps between its top and a keyboard: the field and the
  /// scopes.
  static const double _leastHeight = 96;

  /// The lines in the order they are drawn from the top over the bar: the
  /// sections last first, each under its heading with its best row at the
  /// bottom, so the best result of all sits just above the field.
  List<int> _fromBelowOrder() {
    final sections = <List<int>>[];
    for (var index = 0; index < _lines.length; index++) {
      if (_lines[index].heading != null || sections.isEmpty) sections.add([]);
      sections.last.add(index);
    }
    return [
      for (final section in sections.reversed) ...[
        if (_lines[section.first].heading != null) section.first,
        ...section
            .skip(_lines[section.first].heading != null ? 1 : 0)
            .toList()
            .reversed,
      ],
    ];
  }

  void _move(int by) {
    final rows = _rows;
    if (rows.isEmpty) return;
    final next =
        rows[(rows.indexOf(_highlight) + by).clamp(0, rows.length - 1)];
    setState(() => _highlight = next);
    final row = _rowKeys[next]?.currentContext;
    if (row == null) return;
    Scrollable.ensureVisible(
      row,
      alignmentPolicy: by > 0
          ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
          : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
    );
  }

  /// Whether there is a question to ask: Tab asks it from wherever the
  /// highlight is. Not while # lists the tags, or while tagging a note.
  bool get _asking {
    final text = _field.text.trim();
    return _picker == null &&
        text.isNotEmpty &&
        !(widget.tags != null && text.startsWith('#'));
  }

  void _choose(int index) {
    final line = _lines.elementAtOrNull(index);
    if (line?.action case final action?) return action();
    if ((line?.choice, widget.box?.ask) case (AskKapyAiChoice(), final ask?)) {
      return ask();
    }
    if (line?.choice case final choice?) widget.onChosen(choice);
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final picker = _picker;
    switch (event.logicalKey) {
      // Over the bar the best result sits nearest the field, at the
      // bottom, so ↑ goes on to the next.
      case LogicalKeyboardKey.arrowDown:
        picker == null ? _move(_fromBelow ? -1 : 1) : picker.move(1);
      case LogicalKeyboardKey.arrowUp:
        picker == null ? _move(_fromBelow ? 1 : -1) : picker.move(-1);
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter
          when event is KeyDownEvent:
        picker == null ? _choose(_highlight) : picker.activate();
      case LogicalKeyboardKey.tab
          when _asks && _asking && event is KeyDownEvent:
        widget.onChosen(AskKapyAiChoice(_field.text.trim()));
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final top = commandMenuTop(MediaQuery.sizeOf(context));
    final terms = noteSearchTerms(_field.text);
    if (widget.box != null) return _boxCard(terms, palette);
    if (widget.phone) {
      final picker = _picker;
      final page = Material(
        key: const ValueKey('command-menu'),
        color: palette.sidebarBackground,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _phoneField(palette),
            if (picker == null) _scopePills(palette),
            Expanded(
              child: picker != null
                  ? Column(children: [_tagList(picker, palette)])
                  : ListView(
                      controller: _scroll,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                      children: _phoneGroups(terms, palette),
                    ),
            ),
          ],
        ),
      );
      final host = widget.settingsIndex;
      if (host == null) return page;
      return Stack(children: [page, host((index) => _settings = index)]);
    }
    // The window it opens over, which [from] is measured in.
    final menu = LayoutBuilder(
      builder: (context, constraints) {
        final window = constraints.biggest;
        final from = widget.from;
        const margin = KapyPageBar.margin;
        final room = window.width - 2 * margin;
        // As wide as the bar, and no narrower than a result needs; 620 where
        // there is no bar (Final M2).
        final width = math.min(
          room,
          from == null ? 620.0 : math.max(from.width, _leastWidth),
        );
        final left = from == null
            ? (window.width - width) / 2
            : (from.center.dx - width / 2).clamp(
                margin,
                window.width - margin - width,
              );
        // Never under an on-screen keyboard or the home indicator: the
        // results shrink above them instead.
        final media = MediaQuery.of(context);
        final floor =
            math.max(media.viewInsets.bottom, media.padding.bottom) + margin;
        final bottom = math.min(
          from == null ? floor : math.max(window.height - from.bottom, floor),
          math.max(0.0, window.height - top - _leastHeight),
        );
        final picker = _picker;
        return Stack(
          children: [
            Positioned(
              left: left,
              width: width,
              top: top,
              bottom: bottom,
              child: Align(
                alignment: Alignment.bottomCenter,
                child: WindowButtonsCard(
                  child: FloatingGlass(
                    key: const ValueKey('command-menu'),
                    role: GlassRole.read,
                    look: GlassLook.of(context),
                    radius: AppRadii.menu,
                    child: Material(
                      type: MaterialType.transparency,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // The field first for a screen reader, though it is drawn
                          // last, in the bar's place; then the scopes; then the
                          // results, best first.
                          if (picker == null)
                            Semantics(
                              sortKey: const OrdinalSortKey(1),
                              child: Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: _scopePills(palette),
                              ),
                            ),
                          if (picker != null)
                            _tagList(picker, palette)
                          else
                            Flexible(
                              child: Semantics(
                                sortKey: const OrdinalSortKey(2),
                                child: SingleChildScrollView(
                                  controller: _scroll,
                                  reverse: true,
                                  padding: const EdgeInsets.fromLTRB(
                                    8,
                                    2,
                                    8,
                                    2,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      for (final index in _fromBelowOrder())
                                        Semantics(
                                          sortKey: OrdinalSortKey(
                                            index.toDouble(),
                                          ),
                                          child: _line(index, terms, palette),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          Semantics(
                            sortKey: const OrdinalSortKey(0),
                            child: _searchField(
                              palette,
                              height: from?.height ?? KapyPageBar.height,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
    final host = widget.settingsIndex;
    if (host == null) return menu;
    return Stack(children: [menu, host((index) => _settings = index)]);
  }

  /// The box's results: one card, its headings inside it, scrolled from the
  /// bottom so the last row sits on the box.
  Widget _boxCard(List<String> terms, CalcPalette palette) {
    if (_lines.isEmpty) return const SizedBox.shrink();
    final rule = BorderSide(
      color: palette.pageBorder,
      width: AppHairline.of(context),
    );
    final page = Container(
      key: const ValueKey('command-menu'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: palette.cardBackground,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: SingleChildScrollView(
          controller: _scroll,
          reverse: true,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var index = 0; index < _lines.length; index++)
                if (_lines[index].heading != null)
                  Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: _line(index, terms, palette),
                  )
                else if (_lines[index].choice is AskKapyAiChoice)
                  Container(
                    margin: const EdgeInsets.only(top: 6),
                    decoration: BoxDecoration(
                      color: palette.controlBackground,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: _line(index, terms, palette),
                  )
                else if (index > 0 && _lines[index - 1].heading == null)
                  DecoratedBox(
                    decoration: BoxDecoration(border: Border(top: rule)),
                    child: _line(index, terms, palette),
                  )
                else
                  _line(index, terms, palette),
            ],
          ),
        ),
      ),
    );
    final host = widget.settingsIndex;
    if (host == null) return page;
    return Stack(children: [page, host((index) => _settings = index)]);
  }

  /// A phone's field: a quiet well in the fill, then Cancel, or Android's
  /// back arrow before it (Paper 1ZKN-0).
  Widget _phoneField(CalcPalette palette) {
    final picker = _picker;
    final android = AppPlatform.isAndroid;
    final style = TextRole.body.inColor(palette.textPrimary, touch: true);
    void close() => unawaited(Navigator.of(context).maybePop());
    return Padding(
      padding: EdgeInsets.fromLTRB(android ? 4 : 20, 12, 20, 5),
      child: Row(
        spacing: android ? 0 : 12,
        children: [
          if (android)
            CompactIconButton(
              key: const ValueKey('command-menu-back'),
              tooltip: 'Back',
              extent: AppControlMetrics.iconButtonExtent,
              foregroundColor: palette.textPrimary,
              onPressed: close,
              icon: const KapyIcon(KapyIcons.arrowBackRounded, size: 22),
            ),
          Expanded(
            child: KeepsKeyboard(
              child: Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: palette.controlBackground,
                  borderRadius: BorderRadius.circular(AppRadii.control),
                ),
                child: Row(
                  spacing: 8,
                  children: [
                    KapyIcon(
                      KapyIcons.searchRounded,
                      size: 16,
                      color: palette.textSecondary,
                    ),
                    Expanded(
                      child: TextField(
                        key: const ValueKey('command-menu-field'),
                        contextMenuBuilder: kapyTextFieldMenu,
                        controller: picker?.query ?? _field,
                        autofocus: true,
                        inputFormatters: picker == null
                            ? null
                            : [LengthLimitingTextInputFormatter(tagNameMax)],
                        onChanged: picker == null
                            ? _search
                            : (_) => picker.typed(),
                        onSubmitted: (_) => picker == null
                            ? _choose(_highlight)
                            : picker.activate(),
                        textInputAction: TextInputAction.go,
                        style: style,
                        cursorHeight: 20,
                        decoration: InputDecoration.collapsed(
                          hintText: picker != null
                              ? ''
                              : _scope == _Scope.drawings
                              ? 'Search drawings'
                              : widget.tasks == null
                              ? 'Search notes'
                              : widget.meetings != null
                              ? 'Search notes, tasks and meetings'
                              : 'Search notes and tasks',
                          hintStyle: style.copyWith(
                            color: palette.textTertiary,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (!android)
            TextButton(
              key: const ValueKey('command-menu-cancel'),
              onPressed: close,
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 44),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                'Cancel',
                style: TextRole.body.inColor(
                  palette.textSecondary,
                  touch: true,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// All, Notes, Tasks, Drawings: what the results are narrowed to. The one
  /// chosen sits on the fill; the others are its words alone.
  Widget _scopePills(CalcPalette palette) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: _ScopeRow(
      inset: 16,
      gap: 4,
      target: AppControlMetrics.iconButtonExtent,
      children: [
        for (final scope in _Scope.values)
          if ((scope != _Scope.tasks || widget.tasks != null) &&
              (scope != _Scope.meetings || widget.meetings != null))
            KeepsKeyboard(
              child: Semantics(
                button: true,
                selected: scope == _scope,
                label: scope.label,
                excludeSemantics: true,
                onTap: () => _setScope(scope),
                child: GestureDetector(
                  key: ValueKey('command-scope-${scope.name}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _setScope(scope),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: AppControlMetrics.iconButtonExtent,
                    ),
                    child: Center(
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 30),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: scope == _scope
                              ? palette.controlBackground
                              : null,
                          borderRadius: BorderRadius.circular(AppRadii.control),
                        ),
                        child: Align(
                          widthFactor: 1,
                          heightFactor: 1,
                          child: Text(
                            scope.label,
                            style: TextRole.body.inColor(
                              scope == _scope
                                  ? palette.textPrimary
                                  : palette.textSecondary,
                              touch: false,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
      ],
    ),
  );

  /// A phone's results: each heading's rows in one card on the window
  /// colour, a hairline between them (Paper 1ZKN-0).
  List<Widget> _phoneGroups(List<String> terms, CalcPalette palette) {
    final rule = BorderSide(
      color: palette.pageBorder,
      width: AppHairline.of(context),
    );
    final groups = <Widget>[];
    for (var index = 0; index < _lines.length;) {
      if (_lines[index].heading != null) {
        groups.add(_line(index++, terms, palette));
        continue;
      }
      final rows = <Widget>[];
      for (; index < _lines.length && _lines[index].heading == null; index++) {
        final row = _line(index, terms, palette);
        rows.add(
          rows.isEmpty
              ? row
              : DecoratedBox(
                  decoration: BoxDecoration(border: Border(top: rule)),
                  child: row,
                ),
        );
      }
      groups.add(
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: palette.cardBackground,
            borderRadius: BorderRadius.circular(AppRadii.menu),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: rows,
          ),
        ),
      );
    }
    return groups;
  }

  void _setScope(_Scope scope) {
    if (scope == _scope) return;
    _scope = scope;
    _search(_field.text);
  }

  /// Checks a task off in place, or back on; its row stays until Quick find
  /// closes, so a mistaken tap can be undone where it was made.
  void _tick(TaskItem item) {
    final done = !_done.contains(item.id);
    done ? Haptics.ticked() : Haptics.unticked();
    setState(() => done ? _done.add(item.id) : _done.remove(item.id));
    unawaited(widget.onSetTaskDone!(item, done: done));
  }

  Widget _searchField(CalcPalette palette, {required double height}) {
    final picker = _picker;
    final style = TextRole.row.inColor(
      palette.textPrimary,
      weight: AppWeight.regular,
      line: 20,
      touch: true,
    );
    final wanted = picker != null
        ? ''
        : _scope == _Scope.drawings
        ? 'Search drawings…'
        : _asks
        ? 'Search or ask Kapy…'
        : 'Search…';
    return Container(
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final (:placeholder, :hints) = _fieldEnd(
            wanted,
            style,
            room: constraints.maxWidth - 18 - 10 - 10,
          );
          return Row(
            spacing: 10,
            children: [
              KapyIcon(
                KapyIcons.searchRounded,
                size: 18,
                color: palette.textSecondary,
              ),
              if (picker != null)
                Container(
                  key: const ValueKey('command-menu-tagging'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: palette.separator,
                    borderRadius: BorderRadius.circular(AppRadii.control),
                  ),
                  child: Text(
                    'Tag note · ${widget.tagNote!.name}',
                    style: TextRole.secondary.inColor(
                      palette.textPrimary,
                      touch: false,
                    ),
                  ),
                ),
              Expanded(
                child: Focus(
                  onKeyEvent: _onKey,
                  skipTraversal: true,
                  canRequestFocus: false,
                  child: TextField(
                    key: const ValueKey('command-menu-field'),
                    contextMenuBuilder: kapyTextFieldMenu,
                    controller: picker?.query ?? _field,
                    autofocus: true,
                    inputFormatters: picker == null
                        ? null
                        : [LengthLimitingTextInputFormatter(tagNameMax)],
                    onChanged: picker == null ? _search : (_) => picker.typed(),
                    textInputAction: TextInputAction.go,
                    style: style,
                    cursorHeight: 20,
                    decoration: AppPlatform.hasPointer
                        ? InputDecoration.collapsed(
                            hintText: placeholder,
                            hintStyle: style.copyWith(
                              color: palette.textTertiary,
                            ),
                          )
                        : InputDecoration(
                            border: InputBorder.none,
                            hintText: placeholder,
                            hintStyle: style.copyWith(
                              color: palette.textTertiary,
                            ),
                            // A phone's target is the whole 44 pt row: the field
                            // carries the room rather than a box around it.
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 12,
                            ),
                          ),
                  ),
                ),
              ),
              if (AppPlatform.hasPointer) _keys(palette, hints: hints),
            ],
          );
        },
      ),
    );
  }

  Widget _line(int index, List<String> terms, CalcPalette palette) {
    final phone = widget.phone;
    final line = _lines[index];
    if (line.heading case final heading?) {
      return Padding(
        padding: phone
            ? EdgeInsets.fromLTRB(0, index == 0 ? 11 : 14, 0, 6)
            : const EdgeInsets.fromLTRB(12, 10, 12, 4),
        child: Text(
          heading,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextRole.meta.inColor(palette.textTertiary, touch: phone),
        ),
      );
    }
    final lit = !phone && index == _highlight;
    final mark = line.noteId == null
        ? null
        : TagMarks.of(context, line.noteId!).firstOrNull;
    final detail = line.detail;
    final task = line.task;
    final taskMark = task == null || phone
        ? null
        : TagMarks.of(context, task.id).firstOrNull;
    final item = line.item;
    final done = item != null && _done.contains(item.id);
    final trailing = line.trailing;
    final keycap = line.keycap;
    final below = phone && task != null ? widget.taskLabel(task) : detail;
    final inset = phone ? 16.0 : 12.0;
    return MouseRegion(
      onEnter: (event) => _pointed(event.position, index),
      onHover: (event) => _pointed(event.position, index),
      child: GestureDetector(
        key: _rowKeys.putIfAbsent(index, GlobalKey.new),
        behavior: HitTestBehavior.opaque,
        onTap: () => _choose(index),
        onLongPress: switch (line.choice) {
          FilterTagChoice(:final tagId) => widget.tags?.hold(
            tagId,
            close: () => Navigator.of(context).pop(),
          ),
          _ => null,
        },
        child: Container(
          key: ValueKey('command-menu-row-${line.title}'),
          constraints: BoxConstraints(
            minHeight: phone
                ? (below == null ? 44 : 56)
                : (below == null ? 40 : 52),
          ),
          margin: EdgeInsets.only(top: line.muted && !phone ? 4 : 0),
          padding: EdgeInsets.fromLTRB(
            item == null ? inset : 0,
            below == null ? 0 : 8,
            inset,
            below == null ? 0 : 8,
          ),
          decoration: BoxDecoration(
            color: lit ? palette.menuHighlight : null,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            spacing: item == null ? 12 : 0,
            children: [
              if (item != null)
                Semantics(
                  checked: done,
                  label: 'Done',
                  onTap: () => _tick(item),
                  excludeSemantics: true,
                  child: GestureDetector(
                    key: ValueKey('command-task-check-${item.id}'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _tick(item),
                    child: SizedBox.square(
                      dimension: AppControlMetrics.iconButtonExtent,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 16, right: 12),
                        child: Center(
                          child: Container(
                            width: 16,
                            height: 16,
                            decoration: BoxDecoration(
                              color: done ? palette.accentFill : null,
                              border: Border.all(
                                color: done
                                    ? palette.accentFill
                                    : palette.checkboxBorder,
                                width: 1.5,
                              ),
                              shape: BoxShape.circle,
                            ),
                            child: done
                                ? KapyIcon(
                                    KapyIcons.checkRounded,
                                    size: 11,
                                    color: palette.onAccent,
                                  )
                                : null,
                          ),
                        ),
                      ),
                    ),
                  ),
                )
              else
                line.leading ??
                    KapyIcon(
                      line.icon!,
                      size: phone ? 18 : 16,
                      color: lit ? palette.textPrimary : palette.textSecondary,
                    ),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text.rich(
                            _marked(
                              line.title,
                              switch (line.choice) {
                                OpenNoteChoice(:final note)
                                    when !note.isDrawing =>
                                  terms,
                                OpenTaskChoice() when phone => terms,
                                _ => const [],
                              },
                              TextRole.row
                                  .inColor(
                                    line.muted || done
                                        ? palette.textSecondary
                                        : palette.textPrimary,
                                    weight: AppWeight.regular,
                                    line: phone ? 22 : 18,
                                    touch: phone,
                                  )
                                  .copyWith(
                                    decoration: done
                                        ? TextDecoration.lineThrough
                                        : null,
                                  ),
                              palette,
                              weight: phone
                                  ? AppWeight.semibold
                                  : AppWeight.regular,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (task != null && !phone) ...[
                          const SizedBox(width: 10),
                          if (taskMark != null) ...[
                            TagDot(taskMark.colour, size: TagDots.size),
                            const SizedBox(width: 6),
                          ],
                          Flexible(
                            child: Text(
                              widget.taskLabel(task),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextRole.body.inColor(
                                palette.textSecondary,
                                touch: false,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (below != null)
                      Text.rich(
                        _marked(
                          below,
                          detail == null || line.choice is RevealSettingChoice
                              ? const []
                              : terms,
                          chromeStyle(
                            size: 13,
                            line: phone ? 16 : 17,
                            weight: AppWeight.regular,
                            color: phone
                                ? palette.textTertiary
                                : palette.textSecondary,
                            tabular: true,
                          ),
                          palette,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
              if (mark != null || trailing != null)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: phone ? 6 : 12,
                  children: [
                    if (mark != null) TagDot(mark.colour, size: TagDots.size),
                    if (trailing != null)
                      Text(
                        trailing,
                        style: TextRole.meta.inColor(
                          palette.textTertiary,
                          line: 16,
                          touch: phone,
                        ),
                      ),
                  ],
                ),
              if (keycap != null && AppPlatform.hasPointer)
                Keycap(keycap, plain: true),
            ],
          ),
        ),
      ),
    );
  }

  /// [text] with every place a search word turns up in the accent, at
  /// [weight], so a result shows why it matched.
  static TextSpan _marked(
    String text,
    List<String> terms,
    TextStyle style,
    CalcPalette palette, {
    double weight = AppWeight.regular,
  }) {
    if (terms.isEmpty || text.isEmpty) {
      return TextSpan(text: text, style: style);
    }
    final lower = text.toLowerCase();
    final marked = List<bool>.filled(text.length, false);
    for (final term in terms) {
      for (
        var at = lower.indexOf(term);
        at >= 0;
        at = lower.indexOf(term, at + 1)
      ) {
        marked.fillRange(at, math.min(at + term.length, text.length), true);
      }
    }
    final mark = TextStyle(
      color: palette.accentText,
      fontWeight: AppWeight.font(weight),
      fontVariations: AppWeight.wght(weight),
    );
    final spans = <TextSpan>[];
    var start = 0;
    for (var at = 1; at <= text.length; at++) {
      if (at < text.length && marked[at] == marked[start]) continue;
      spans.add(
        TextSpan(
          text: text.substring(start, at),
          style: marked[start] ? mark : null,
        ),
      );
      start = at;
    }
    return TextSpan(style: style, children: spans);
  }

  /// The open note's tags in the menu's own rows: ticks for the ones it
  /// carries, ↵ to tick or untick, and the same refusals as + Tag.
  Widget _tagList(TagPickerController picker, CalcPalette palette) {
    return Flexible(
      child: ListenableBuilder(
        listenable: Listenable.merge([picker.shelf.store, picker]),
        builder: (context, _) {
          final matches = picker.matches();
          final name = picker.query.text.trim();
          final problem = picker.problem;
          Widget row({
            required Key key,
            required int index,
            required Widget leading,
            required String label,
            String? count,
            bool ticked = false,
            required VoidCallback onTap,
            VoidCallback? onLongPress,
          }) => KeepsKeyboard(
            child: MouseRegion(
              onEnter: (_) => picker.at = index,
              child: GestureDetector(
                key: key,
                behavior: HitTestBehavior.opaque,
                onTap: onTap,
                onLongPress: onLongPress,
                child: Container(
                  constraints: AppPlatform.isMobile
                      ? const BoxConstraints(minHeight: 44)
                      : const BoxConstraints.tightFor(height: 40),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: index == picker.at ? palette.menuHighlight : null,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    spacing: 12,
                    children: [
                      leading,
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextRole.row.inColor(
                            palette.textPrimary,
                            weight: AppWeight.regular,
                            touch: false,
                          ),
                        ),
                      ),
                      if (count != null)
                        Text(
                          count,
                          style: TextRole.meta.inColor(
                            palette.textTertiary,
                            touch: false,
                          ),
                        ),
                      SizedBox(
                        width: 16,
                        child: ticked
                            ? KapyIcon(
                                KapyIcons.checkRounded,
                                size: 14,
                                color: palette.textPrimary,
                              )
                            : null,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (picker.noteIds.any(picker.shelf.isShared))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
                    child: Text(
                      'Shared note: your tags and their colours show only to you.',
                      style: TextRole.meta.inColor(
                        palette.textTertiary,
                        touch: false,
                      ),
                    ),
                  ),
                for (final (index, entry) in matches.indexed)
                  row(
                    key: ValueKey('tag-row-${entry.tag.id}'),
                    index: index,
                    leading: TagDot(tagColourOf(entry.tag.colour.v)),
                    label: entry.tag.name.v,
                    count: '${entry.count}',
                    ticked: picker.isOn(entry.tag.id) == true,
                    onTap: () => picker.toggle(entry.tag.id),
                    onLongPress: picker.shelf.hold(
                      entry.tag.id,
                      close: () => Navigator.of(context).pop(),
                    ),
                  ),
                if (matches.isEmpty && name.isNotEmpty)
                  row(
                    key: const ValueKey('tag-create'),
                    index: 0,
                    leading: KapyIcon(
                      KapyIcons.addRounded,
                      size: 14,
                      color: palette.textTertiary,
                    ),
                    label: 'Create “$name”',
                    onTap: picker.create,
                  ),
                if (problem != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 2),
                    child: Text(
                      problem,
                      key: const ValueKey('tag-picker-problem'),
                      style: TextRole.secondary.inColor(
                        palette.dangerText,
                        touch: false,
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  /// The keys the field's end offers besides esc, while nothing is typed
  /// and every row is one Return opens.
  static const _hints = [('↑↓', 'Move'), ('↵', 'Open')];

  static const _hintGap = 12.0;
  static const _keyGap = 4.0;

  TextStyle _hintStyle(CalcPalette palette) =>
      TextRole.meta.inColor(palette.textTertiary, touch: false);

  /// What the empty field says and whether the hints stand beside it, in
  /// the [room] the row leaves the field and its end. Typing comes first:
  /// the hints show only while nothing is typed and the whole placeholder
  /// fits beside them, and a placeholder too long for the room even beside
  /// esc alone gives way to the shortest, so none is ever cut.
  ({String placeholder, bool hints}) _fieldEnd(
    String wanted,
    TextStyle style, {
    required double room,
  }) {
    if (_picker != null) return (placeholder: wanted, hints: false);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    double width(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final width = painter.width.ceilToDouble();
      painter.dispose();
      return width;
    }

    final keys = AppPlatform.hasPointer;
    final esc = keys ? Keycap.widthOf(context, 'esc', plain: true) : 0.0;
    var hints = 0.0;
    if (keys) {
      final meta = _hintStyle(context.palette);
      for (final (key, label) in _hints) {
        hints +=
            _hintGap +
            Keycap.widthOf(context, key, plain: true) +
            _keyGap +
            width(label, meta);
      }
    }
    final need = width(wanted, style);
    if (keys && _field.text.isEmpty && need <= room - esc - hints) {
      return (placeholder: wanted, hints: true);
    }
    if (need <= room - esc) return (placeholder: wanted, hints: false);
    return (placeholder: 'Search…', hints: false);
  }

  /// The keys at the field's end: the [hints] when they fit, then esc.
  Widget _keys(CalcPalette palette, {required bool hints}) {
    Widget hint(String key, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      spacing: _keyGap,
      children: [
        Keycap(key, plain: true),
        Text(label, style: _hintStyle(palette)),
      ],
    );
    return Row(
      key: const ValueKey('command-menu-keys'),
      mainAxisSize: MainAxisSize.min,
      spacing: _hintGap,
      children: [
        if (hints)
          for (final (key, label) in _hints) hint(key, label),
        const Keycap('esc', plain: true),
      ],
    );
  }
}

/// Ask Kapy's mark in the box: the sparkle on a warm square.
class _AskMark extends StatelessWidget {
  const _AskMark();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        color: palette.tonalBackground,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Center(
        child: KapyIcon(
          KapyIcons.sparklesOutlined,
          size: 16,
          color: palette.tonalForeground,
        ),
      ),
    );
  }
}

enum _Scope {
  all('All'),
  meetings('Meetings'),
  notes('Notes'),
  tasks('Tasks'),
  drawings('Drawings');

  const _Scope(this.label);

  final String label;
}

/// A phone's scope pills, [gap] apart and [inset] from each edge where Paper
/// draws them (1ZKN-0), each with a tap target at least [target] wide. A pill
/// narrower than that stays where it is drawn, and its target reaches out
/// evenly on both sides into the gaps.
class _ScopeRow extends MultiChildRenderObjectWidget {
  const _ScopeRow({
    required this.inset,
    required this.gap,
    required this.target,
    super.children,
  });

  final double inset;
  final double gap;
  final double target;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderScopeRow(inset, gap, target);

  @override
  void updateRenderObject(BuildContext context, _RenderScopeRow renderObject) =>
      renderObject
        ..inset = inset
        ..gap = gap
        ..target = target;
}

class _ScopeRowParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderScopeRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _ScopeRowParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _ScopeRowParentData> {
  _RenderScopeRow(this._inset, this._gap, this._target);

  double _inset;
  set inset(double value) {
    if (value == _inset) return;
    _inset = value;
    markNeedsLayout();
  }

  double _gap;
  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  double _target;
  set target(double value) {
    if (value == _target) return;
    _target = value;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _ScopeRowParentData) {
      child.parentData = _ScopeRowParentData();
    }
  }

  double _width(double Function(RenderBox child) pill) {
    final pills = getChildrenAsList();
    if (pills.isEmpty) return 2 * _inset;
    return 2 * _inset +
        _gap * (pills.length - 1) +
        pills.fold(0.0, (sum, child) => sum + pill(child));
  }

  double _height(double Function(RenderBox child) of) =>
      getChildrenAsList().fold(0.0, (most, child) => math.max(most, of(child)));

  @override
  double computeMinIntrinsicWidth(double height) =>
      _width((child) => child.getMaxIntrinsicWidth(height));

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _width((child) => child.getMaxIntrinsicWidth(height));

  @override
  double computeMinIntrinsicHeight(double width) =>
      _height((child) => child.getMinIntrinsicHeight(double.infinity));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _height((child) => child.getMaxIntrinsicHeight(double.infinity));

  @override
  void performLayout() {
    var x = _inset;
    var height = 0.0;
    for (final child in getChildrenAsList()) {
      final pill = child.getMaxIntrinsicWidth(double.infinity);
      final box = math.max(pill, _target);
      child.layout(BoxConstraints.tightFor(width: box), parentUsesSize: true);
      (child.parentData! as _ScopeRowParentData).offset = Offset(
        x - (box - pill) / 2,
        0,
      );
      height = math.max(height, child.size.height);
      x += pill + _gap;
    }
    size = constraints.constrain(
      Size(
        _width((child) => child.getMaxIntrinsicWidth(double.infinity)),
        height,
      ),
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);
}
