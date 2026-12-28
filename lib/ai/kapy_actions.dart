import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../data/note.dart';
import '../data/note_attachment.dart';
import '../data/tags.dart';
import '../data/task_index.dart';
import '../mcp/mcp_library.dart';
import '../mcp/mcp_settings.dart';
import '../mcp/mcp_tools.dart';
import 'task_note.dart';

/// A step Kapy AI made ready that only the person's own tap takes: anything
/// that deletes, shares with other people, signs out, touches the account,
/// security or payment, or shows Hidden Notes.
enum KapyStepKind {
  deleteNote,
  hideNote,
  shareNote,
  deleteFolder,
  deleteTag,
  showHidden,
  signOut,
  account,
}

/// One step waiting for the person: its [kind], what it is about ([id], a
/// note or folder id, a tag's name, or the account page), and the words
/// its card shows.
@immutable
class KapyStep {
  const KapyStep(this.kind, this.label, {this.id});

  final KapyStepKind kind;
  final String label;
  final String? id;

  /// The button that takes it.
  String get button => switch (kind) {
    KapyStepKind.deleteNote ||
    KapyStepKind.deleteFolder ||
    KapyStepKind.deleteTag => 'Delete…',
    KapyStepKind.hideNote => 'Hide…',
    KapyStepKind.shareNote => 'Share…',
    KapyStepKind.showHidden => 'Unlock…',
    KapyStepKind.signOut => 'Sign out…',
    KapyStepKind.account => 'Open',
  };

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'label': label,
    'id': ?id,
  };

  static KapyStep? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kind = KapyStepKind.values.asNameMap()[raw['kind']];
    final label = raw['label'];
    final id = raw['id'];
    if (kind == null || label is! String || label.length > 300) return null;
    return KapyStep(kind, label, id: id is String ? id : null);
  }

  @override
  bool operator ==(Object other) =>
      other is KapyStep &&
      other.kind == kind &&
      other.label == label &&
      other.id == id;

  @override
  int get hashCode => Object.hash(kind, label, id);
}

/// Where Kapy AI's actions reach the app itself: what is on screen, and the
/// flows only the app can run. The home page is the one host.
abstract interface class KapyHost {
  /// Whether Hidden Notes is open, unlocked, right now.
  bool get hiddenOpen;

  void openNote(String id);
  void openDay(DateTime day);

  /// The recap of the [kind] (day, week, month or year) holding [day].
  void openRecap(String kind, DateTime day);

  /// Settings at [place], the section as Settings names it, on [row].
  void openSettings(String place, String? row);

  /// Takes [step] through the app's own flow and its own confirmation,
  /// after the person tapped it.
  Future<void> take(KapyStep step);

  /// Lines about the person's plan, credits, account and devices, with
  /// nothing secret in them.
  Future<List<String>> accountFacts();

  /// Gives the open task [words] in the note [noteId] [time], as When does.
  /// False when there's no such task, or no tasks here to time.
  Future<bool> timeTask(String noteId, String words, TaskTime time);

  /// Puts the open task [words] in the note [noteId] on [day] with no hour.
  /// False when there's no such task, or no tasks here to place.
  Future<bool> dayTask(String noteId, String words, DateTime day);
}

/// An action as Kapy AI offers it to a model: its name, and what it does
/// and takes.
typedef KapyActionSpec = ({String name, String about});

/// An action a model chose: its name and its input.
typedef KapyAction = ({String name, Map<String, Object?> input});

/// The most actions one answer takes.
const int kapyActionsMax = 20;

const _note =
    '"note": the note\'s title exactly as the data shows it, with "day": '
    '"YYYY-MM-DD" too when two notes share a title';
const _confirms = 'The person confirms it.';

/// What Kapy AI may do beyond writing in notes. [settings] lists what
/// set_setting may change; without a [host] nothing can be opened or made
/// ready.
List<KapyActionSpec> kapyActionSpecs({
  McpSettings? settings,
  bool host = true,
}) {
  final changeable = [
    for (final setting in settings?.all ?? const <McpSetting>[])
      if (setting.write != null && !setting.id.startsWith('shortcut_'))
        '${setting.id} (${setting.title}): ${setting.choices.join(' / ')}',
  ];
  return [
    (name: 'rename_note', about: 'Renames a note. {$_note, "title": string}'),
    (
      name: 'pin_note',
      about: 'Pins a note, or unpins it. {$_note, "pinned": boolean}',
    ),
    (
      name: 'archive_note',
      about: 'Moves a note to Archive, or back. {$_note, "archived": boolean}',
    ),
    (
      name: 'tag_note',
      about:
          'Puts tags on a note or takes them off; a tag that doesn\'t exist '
          'yet is made. {$_note, "add": [tag name], "remove": [tag name]}',
    ),
    (
      name: 'file_note',
      about:
          'Puts a note in a notebook (people may also say folder), or takes '
          'it out of its notebook with "folder": null. {$_note, "folder": '
          'notebook name or null}',
    ),
    (
      name: 'move_note_to_day',
      about: 'Moves a note to another day. {$_note, "day": "YYYY-MM-DD"}',
    ),
    (name: 'duplicate_note', about: 'Makes a copy of a note. {$_note}'),
    (
      name: 'restore_note',
      about: 'Puts a note back from Recently deleted. {$_note}',
    ),
    (
      name: 'add_to_note',
      about:
          'Adds lines at the end of a note that isn\'t the open one. '
          '{$_note, "text": string}',
    ),
    (
      name: 'edit_note',
      about:
          'Replaces words in a note that isn\'t the open one and whose text '
          'you were given. {$_note, "find": text copied exactly from it, '
          '"replace": string}',
    ),
    (
      name: 'add_task',
      about:
          'Adds a task at the end of a note, with its date and time when the '
          'person gives one. {$_note, "text": the task in a few words with no '
          'date in it, "when": {"words": the person\'s own words for the date '
          'and time, copied exactly from their question, "date": '
          '"YYYY-MM-DD", "time": "HH:MM" or null} or null}. A day alone is '
          'enough: when they give no clock time, set "time" to null and never '
          'ask for one. The app puts the task on that day, or at 9:00 when '
          'they ask to be reminded.',
    ),
    (name: taskNoteAction, about: taskNoteAbout),
    (
      name: 'tick_task',
      about:
          'Ticks a task off, or back on. {"task": its words, "note": its '
          'note\'s title or null, "done": boolean}',
    ),
    (
      name: 'edit_task',
      about:
          'Rewords a task, moves it to the end of another note, or takes it '
          'out. {"task": its words, "note": its note\'s title or null, '
          '"text": new words or null, "move_to": a note\'s title or null, '
          '"remove": boolean}',
    ),
    (
      name: 'folder',
      about:
          'Makes, renames or moves a notebook (people may also say folder). '
          '{"action": "create" | "rename" | "move", "name": notebook name, '
          '"new_name": string or null, "parent": notebook name or null for '
          'the top}',
    ),
    (
      name: 'tag',
      about:
          'Makes, renames or recolours a tag. {"action": "create" | "rename" '
          '| "recolour", "tag": tag name, "new_name": string or null, '
          '"colour": one of ${tagColours.join(', ')} or null}',
    ),
    if (settings != null)
      (
        name: 'set_setting',
        about:
            'Changes a setting. {"setting": its id, "value": one of its '
            'choices}. A shortcut is named "<what it does> shortcut" and '
            'takes keys like "Ctrl+Shift+K", or "None". The settings: '
            '${changeable.join('; ')}.',
      ),
    if (host) ...[
      (name: 'open_note', about: 'Opens a note. {$_note}'),
      (name: 'open_day', about: 'Opens a day\'s notes. {"day": "YYYY-MM-DD"}'),
      (
        name: 'open_recap',
        about:
            'Opens the recap of a day, week, month or year, where the person '
            'can read or make it. {"period": "day" | "week" | "month" | '
            '"year", "day": "YYYY-MM-DD" in it}',
      ),
      if (settings != null)
        (
          name: 'open_settings',
          about:
              'Opens Settings at a setting, for one set_setting can\'t '
              'change. {"setting": its id or title}',
        ),
      (name: 'delete_note', about: 'Deletes a note. {$_note} $_confirms'),
      (
        name: 'hide_note',
        about: 'Moves a note to Hidden Notes. {$_note} $_confirms',
      ),
      (
        name: 'share_note',
        about: 'Shares a note with other people. {$_note} $_confirms',
      ),
      (
        name: 'delete_folder',
        about:
            'Deletes a notebook (people may also say folder); its notes stay. '
            '{"folder": name} $_confirms',
      ),
      (
        name: 'delete_tag',
        about: 'Deletes a tag; its notes stay. {"tag": name} $_confirms',
      ),
      (name: 'show_hidden_notes', about: 'Opens Hidden Notes. {} $_confirms'),
      (name: 'sign_out', about: 'Signs out of this device. {} $_confirms'),
      (
        name: 'account',
        about:
            'Opens the account page for the plan, payment, security or '
            'devices. {"page": "plan" | "security" | "devices" | "account"} '
            '$_confirms',
      ),
    ],
  ];
}

/// [raw], a reply's "actions", as actions: each {"do", "input"}, with the
/// input a JSON object or that object written as text. Anything else is
/// left out, and at most [kapyActionsMax] are kept.
List<KapyAction> parseKapyActions(Object? raw) {
  if (raw is! List) return const [];
  final actions = <KapyAction>[];
  for (final item in raw) {
    if (item is! Map) continue;
    final name = item['do'];
    var input = item['input'];
    if (input is String) {
      try {
        input = input.trim().isEmpty
            ? const <String, Object?>{}
            : jsonDecode(input);
      } on FormatException {
        continue;
      }
    }
    if (name is! String || name.length > 40) continue;
    if (input != null && input is! Map) continue;
    actions.add((
      name: name,
      input: {
        if (input is Map)
          for (final MapEntry(:key, :value) in input.entries) '$key': value,
      },
    ));
    if (actions.length == kapyActionsMax) break;
  }
  return actions;
}

/// What an answer's actions did: a line for each one taken ([done]), each
/// step waiting for the person ([steps]), why any couldn't be taken
/// ([refused]), the note [taskNoteAction] made ([made]), and one [undo] for
/// everything taken.
class KapyActionsDone {
  const KapyActionsDone({
    this.done = const [],
    this.steps = const [],
    this.refused = const [],
    this.made,
    this.undo,
  });

  final List<String> done;
  final List<KapyStep> steps;
  final List<String> refused;
  final ({Note note, KapyTaskMade? task})? made;
  final McpUndo? undo;

  bool get isEmpty =>
      done.isEmpty && steps.isEmpty && refused.isEmpty && made == null;
}

/// What [takeKapyActions] needs to make a note from what the person sent:
/// their own words, the moment they asked, whether new notes are Markdown,
/// and the files they attached, by name and as a note holds them. [talk]
/// when they said it out loud, in a talk with Kapy AI.
typedef KapyAsked = ({
  String question,
  DateTime now,
  bool markdownNote,
  List<String> files,
  Future<List<NoteAttachmentRef>> Function() media,
  TimeTask? timeTask,
  DayTask? dayTask,
  bool talk,
});

/// Takes [actions] for Kapy AI, in order, through the same tools connected
/// apps use, at their change level. Each is taken or refused on its own.
/// Notes are named by title: only among [within] when it is set, the notes
/// the person attached, and otherwise among every note they can see. Steps
/// only the person takes are made ready, never taken. An action not
/// [offered] is left out. One note is made from what the person sent, as
/// [asked] says, and without [asked] none is.
Future<KapyActionsDone> takeKapyActions(
  List<KapyAction> actions, {
  required McpLibrary library,
  required Set<String> offered,
  KapyHost? host,
  Set<String>? within,
  KapyAsked? asked,
}) async {
  final tools = McpTools(library);
  final done = <String>[];
  final steps = <KapyStep>[];
  final refused = <String>[];
  final undos = <McpUndo>[];
  ({Note note, KapyTaskMade? task})? made;
  for (final action in actions.take(kapyActionsMax)) {
    if (!offered.contains(action.name)) continue;
    try {
      if (action.name == taskNoteAction) {
        if (asked == null) {
          throw const McpRefusal('Kapy AI can’t make that note here.');
        }
        if (made != null) {
          throw const McpRefusal('Kapy AI makes one note like this at a time.');
        }
        final note = await makeTaskNote(
          library,
          action.input,
          question: asked.question,
          now: asked.now,
          media: await asked.media(),
          files: asked.files,
          markdownNote: asked.markdownNote,
          timeTask: asked.timeTask,
          dayTask: asked.dayTask,
          talk: asked.talk,
        );
        made = (note: note.note, task: note.task);
        undos.add(note.undo);
        continue;
      }
      switch (await _take(
        action,
        tools: tools,
        library: library,
        host: host,
        within: within,
        asked: asked,
      )) {
        case _Done(:final line, :final undo):
          done.add(line);
          if (undo != null) undos.add(undo);
        case _Ready(:final step):
          if (!steps.contains(step)) steps.add(step);
      }
    } on McpRefusal catch (refusal) {
      refused.add(refusal.message);
    }
  }
  return KapyActionsDone(
    done: done,
    steps: steps,
    refused: refused,
    made: made,
    undo: McpLibrary.both(undos),
  );
}

/// Adds the task [words] to [note], and gives it the day and time [when]
/// names in the person's own words, as [makeTaskNote] does: a day alone
/// puts it on that day with no hour, or at 9:00 with Remind me on when they
/// asked to be reminded. Without [asked] or a way to place it, or once that
/// time has gone, the date goes in the task's words.
Future<_Taken> _addTask(
  Note note,
  String words,
  Object? when, {
  required Future<_Taken> Function(String, Map<String, Object?>) run,
  required KapyAsked? asked,
}) async {
  final read = asked == null
      ? null
      : taskWhenOf(when, asked.question, asked.now, talk: asked.talk).when;
  final timeTask = asked?.timeTask;
  final dayTask = asked?.dayTask;
  final (:at, gone: _, :timed, :onDay) = read == null
      ? (at: null, gone: false, timed: false, onDay: false)
      : taskTiming(
          read,
          asked!.now,
          canTime: timeTask != null,
          canDay: dayTask != null,
          reminds: asksToBeReminded(asked.question),
        );
  final added = await run('add_task', {
    'note_id': note.id,
    'text': at == null || timed || onDay ? words : '$words · ${at.label}',
  });
  if (timed) {
    await timeTask!(note.id, words, TaskTime(at!.day, at.minute!, alert: true));
  } else if (onDay) {
    await dayTask!(note.id, words, at!.day);
  }
  return added;
}

sealed class _Taken {
  const _Taken();
}

class _Done extends _Taken {
  const _Done(this.line, [this.undo]);

  final String line;
  final McpUndo? undo;
}

class _Ready extends _Taken {
  const _Ready(this.step);

  final KapyStep step;
}

Future<_Taken> _take(
  KapyAction action, {
  required McpTools tools,
  required McpLibrary library,
  required KapyHost? host,
  required Set<String>? within,
  required KapyAsked? asked,
}) async {
  final input = action.input;
  Note note({bool deleted = false}) =>
      _noteNamed(library, input, within: within, deleted: deleted);
  Future<_Taken> run(String tool, Map<String, Object?> args) async {
    final result = await tools.call(tool, args, level: McpLevel.change);
    if (result.error case final error?) throw McpRefusal(error);
    return _Done(result.activity, result.undo);
  }

  KapyHost open() =>
      host ?? (throw const McpRefusal('Kapy AI can’t open that here.'));
  _Ready ready(KapyStepKind kind, String label, {String? id}) {
    open();
    return _Ready(KapyStep(kind, label, id: id));
  }

  switch (action.name) {
    case 'rename_note':
      return run('update_note', {
        'id': note().id,
        'title': _text(input, 'title'),
      });
    case 'pin_note':
      return run('update_note', {
        'id': note().id,
        'pinned': input['pinned'] != false,
      });
    case 'archive_note':
      return run('update_note', {
        'id': note().id,
        'archived': input['archived'] != false,
      });
    case 'tag_note':
      return run('tag_note', {
        'id': note().id,
        'add': _names(input['add']),
        'remove': _names(input['remove']),
        'create_missing': true,
      });
    case 'file_note':
      final folder = input['folder'];
      return run('file_note', {
        'note_id': note().id,
        'folder_id': folder is String && folder.trim().isNotEmpty
            ? _folderNamed(library, folder)
            : null,
      });
    case 'move_note_to_day':
      return run('set_note_day', {'id': note().id, 'day': _iso(_day(input))});
    case 'duplicate_note':
      return run('duplicate_note', {'id': note().id});
    case 'restore_note':
      return run('restore_note', {'id': note(deleted: true).id});
    case 'add_to_note':
      return run('append_to_note', {
        'id': note().id,
        'text': _text(input, 'text'),
      });
    case 'edit_note':
      final target = note();
      final find = _text(input, 'find');
      final replace = input['replace'];
      if (replace is! String) {
        throw const McpRefusal('Kapy AI didn’t say what to put instead.');
      }
      final removed = _words(find) - _words(replace);
      if (removed > 0 && removed * 3 > _words(target.body)) {
        throw McpRefusal(
          'That would take out most of “${_clip(target.title)}”. Open the note '
          'and ask Kapy AI there, so you see the change before it’s made.',
        );
      }
      return run('edit_note', {
        'id': target.id,
        'edits': [
          {'find': find, 'replacement': replace},
        ],
      });
    case 'add_task':
      return _addTask(
        note(),
        _text(input, 'text'),
        input['when'],
        run: run,
        asked: asked,
      );
    case 'tick_task':
      return run('set_task_done', {
        'task_id': _taskNamed(library, input, within: within).id,
        'done': input['done'] != false,
      });
    case 'edit_task':
      final task = _taskNamed(library, input, within: within);
      final moveTo = input['move_to'];
      return run('edit_task', {
        'task_id': task.id,
        if (input['text'] case final String text when text.trim().isNotEmpty)
          'text': text.trim(),
        if (moveTo is String && moveTo.trim().isNotEmpty)
          'move_to_note_id': _noteNamed(library, {
            'note': moveTo,
          }, within: within).id,
        if (input['remove'] == true) 'remove': true,
      });
    case 'folder':
      final name = _text(input, 'name');
      final parent = input['parent'];
      String? parentId() => parent is String && parent.trim().isNotEmpty
          ? _folderNamed(library, parent)
          : null;
      return switch (input['action']) {
        'create' => run('manage_folder', {
          'action': 'create',
          'name': name,
          'parent_id': parentId(),
        }),
        'rename' => run('manage_folder', {
          'action': 'rename',
          'folder_id': _folderNamed(library, name),
          'new_name': _text(input, 'new_name'),
        }),
        'move' => run('manage_folder', {
          'action': 'move',
          'folder_id': _folderNamed(library, name),
          'parent_id': parentId(),
        }),
        _ => throw const McpRefusal(
          'Kapy AI can make, rename or move a notebook.',
        ),
      };
    case 'tag':
      final tag = _text(input, 'tag');
      return switch (input['action']) {
        'create' => run('manage_tag', {
          'action': 'create',
          'tag': tag,
          if (input['colour'] case final String colour) 'colour': colour,
        }),
        'rename' => run('manage_tag', {
          'action': 'rename',
          'tag': tag,
          'new_name': _text(input, 'new_name'),
        }),
        'recolour' => run('manage_tag', {
          'action': 'recolour',
          'tag': tag,
          'colour': _text(input, 'colour'),
        }),
        _ => throw const McpRefusal(
          'Kapy AI can make, rename or recolour a tag.',
        ),
      };
    case 'set_setting':
      return run('set_setting', {
        'setting': _text(input, 'setting'),
        'value': _text(input, 'value'),
      });
    case 'open_note':
      final target = note();
      open().openNote(target.id);
      return _Done('Opened “${_clip(target.title)}”');
    case 'open_day':
      final day = _day(input);
      open().openDay(day);
      return _Done('Opened ${_dayName(day)}');
    case 'open_recap':
      final period = input['period'];
      if (period is! String ||
          !const {'day', 'week', 'month', 'year'}.contains(period)) {
        throw const McpRefusal(
          'A recap is of a day, a week, a month or a year.',
        );
      }
      open().openRecap(period, _day(input));
      return _Done('Opened the recap of the $period');
    case 'open_settings':
      final name = _text(input, 'setting');
      final setting =
          library.settings?.find(name) ??
          (throw McpRefusal('There’s no setting called “${_clip(name)}”.'));
      open().openSettings(setting.place, setting.row);
      return _Done('Opened Settings at ${setting.title}');
    case 'delete_note':
      final target = note();
      return ready(
        KapyStepKind.deleteNote,
        'Delete “${_clip(target.title)}”',
        id: target.id,
      );
    case 'hide_note':
      final target = note();
      return ready(
        KapyStepKind.hideNote,
        'Move “${_clip(target.title)}” to Hidden Notes',
        id: target.id,
      );
    case 'share_note':
      final target = note();
      return ready(
        KapyStepKind.shareNote,
        'Share “${_clip(target.title)}”',
        id: target.id,
      );
    case 'delete_folder':
      final name = _text(input, 'folder');
      return ready(
        KapyStepKind.deleteFolder,
        'Delete the notebook “${_clip(name)}”',
        id: _folderNamed(library, name),
      );
    case 'delete_tag':
      final tag = library.tagNamed(_text(input, 'tag')).name.v;
      return ready(
        KapyStepKind.deleteTag,
        'Delete the tag “${_clip(tag)}”',
        id: tag,
      );
    case 'show_hidden_notes':
      return ready(KapyStepKind.showHidden, 'Unlock Hidden Notes');
    case 'sign_out':
      return ready(KapyStepKind.signOut, 'Sign out of this device');
    case 'account':
      final page = switch (input['page']) {
        'plan' || 'payment' => 'plan',
        'security' => 'security',
        'devices' => 'devices',
        _ => 'account',
      };
      return ready(KapyStepKind.account, switch (page) {
        'plan' => 'Open your plan',
        'security' => 'Open Sign-in and security',
        'devices' => 'Open your devices',
        _ => 'Open your account',
      }, id: page);
  }
  throw const McpRefusal('Kapy AI can’t do that here.');
}

String _clip(String text) {
  final line = text.trim().split('\n').first;
  return line.isEmpty
      ? 'Untitled'
      : line.length > 60
      ? '${line.substring(0, 60)}…'
      : line;
}

String _text(Map<String, Object?> input, String key) {
  final value = input[key];
  if (value is String && value.trim().isNotEmpty) return value.trim();
  throw const McpRefusal(
    'Kapy AI missed a detail it needed. Try asking again in other words.',
  );
}

int _words(String text) => RegExp(r'\S+').allMatches(text).length;

List<String> _names(Object? raw) => [
  if (raw is List)
    for (final item in raw)
      if (item is String && item.trim().isNotEmpty) item.trim(),
];

DateTime _day(Map<String, Object?> input) {
  final raw = input['day'];
  final day = raw is String ? DateTime.tryParse(raw.trim()) : null;
  if (day == null) throw const McpRefusal('Kapy AI didn’t say which day.');
  return DateTime(day.year, day.month, day.day);
}

String _iso(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-'
    '${day.month.toString().padLeft(2, '0')}-'
    '${day.day.toString().padLeft(2, '0')}';

const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

String _dayName(DateTime day) =>
    '${day.day} ${_months[day.month - 1]} ${day.year}';

/// The note [input] names by its title, and its day when titles are shared.
Note _noteNamed(
  McpLibrary library,
  Map<String, Object?> input, {
  required Set<String>? within,
  bool deleted = false,
}) {
  final name = _text(input, 'note');
  final wanted = name.toLowerCase();
  var found = [
    for (final note in library.notes.allNotes)
      if (!note.isHidden &&
          note.isTrashed == deleted &&
          (within == null || within.contains(note.id)) &&
          note.title.trim().toLowerCase() == wanted)
        note,
  ];
  final day = input['day'] is String
      ? DateTime.tryParse(input['day']! as String)
      : null;
  if (found.length > 1 && day != null) {
    found = [
      for (final note in found)
        if (_sameDay(library.dayOf(note), day)) note,
    ];
  }
  if (found.length == 1) return found.single;
  if (found.isEmpty) {
    throw McpRefusal(
      within != null
          ? 'Kapy AI can only act on the notes you attached. Take them off '
                'to reach “${_clip(name)}”.'
          : deleted
          ? 'There’s no note called “${_clip(name)}” in Recently deleted.'
          : 'There’s no note called “${_clip(name)}”.',
    );
  }
  throw McpRefusal(
    '${found.length} notes are called “${_clip(name)}”. Say which day '
    'yours is on, or open it and ask there.',
  );
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

String _folderNamed(McpLibrary library, String name) {
  final wanted = name.trim().toLowerCase();
  final found = [
    for (final folder in library.listFolders())
      if ('${folder['name']}'.toLowerCase() == wanted) '${folder['id']}',
  ];
  if (found.length == 1) return found.single;
  throw McpRefusal(
    found.isEmpty
        ? 'There’s no notebook called “${_clip(name)}”.'
        : '${found.length} notebooks are called “${_clip(name)}”.',
  );
}

McpTask _taskNamed(
  McpLibrary library,
  Map<String, Object?> input, {
  required Set<String>? within,
}) {
  final words = _text(input, 'task').toLowerCase();
  final noteName = input['note'];
  final noteId = noteName is String && noteName.trim().isNotEmpty
      ? _noteNamed(library, {'note': noteName}, within: within).id
      : null;
  final tasks = [
    for (final task in library.tasks(noteId: noteId))
      if (within == null || within.contains(task.note.id)) task,
  ];
  final exact = [
    for (final task in tasks)
      if (task.text.trim().toLowerCase() == words) task,
  ];
  final found = exact.isNotEmpty
      ? exact
      : [
          for (final task in tasks)
            if (task.text.toLowerCase().contains(words)) task,
        ];
  if (found.length == 1) return found.single;
  throw McpRefusal(
    found.isEmpty
        ? 'There’s no task “${_clip(words)}”.'
        : '${found.length} tasks say “${_clip(words)}”. Say which note it’s '
              'in.',
  );
}
