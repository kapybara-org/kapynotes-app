import '../data/note.dart';
import '../data/note_attachment.dart';
import '../data/note_format.dart';
import '../data/task_index.dart';
import '../mcp/mcp_library.dart';
import '../ui/editor/markdown_syntax.dart' show markdownCodeBlocks;
import 'ask_dates.dart';
import 'note_actions.dart';

/// The action Kapy AI takes to make a note from what the person attached or
/// describes, with a task and its date.
const String taskNoteAction = 'make_task_note';

/// What [taskNoteAction] does and takes, as a model is offered it.
const String taskNoteAbout =
    'Makes one new note from what the person attached or describes: the '
    'files they attached go at its top by themselves, the task right under '
    'them, then the details. {"title": a short title naming who or what it '
    'is about, "task": the task in a few words in the person\'s language '
    'with no date in it, or null when they asked for no task or reminder, '
    '"when": {"words": the person\'s own words for the date and time, copied '
    'exactly from their question, "date": "YYYY-MM-DD", "time": "HH:MM" or '
    'null} or null when they gave no date, "details": [{"label": string, '
    '"value": string}]}. In "details" put only what the attached files or '
    'the question show, such as a name, a company, a phone number, an email, '
    'an address and what it is about, each copied exactly; leave out '
    'anything not there and the files\' own names, and never guess one. '
    'Use this instead of "newNote" when the person attached files or asks '
    'to be reminded.';

/// Gives the open task [words] in the note [noteId] a time; false when it
/// couldn't.
typedef TimeTask =
    Future<bool> Function(String noteId, String words, TaskTime time);

/// Puts the open task [words] in the note [noteId] on a day with no hour;
/// false when it couldn't.
typedef DayTask =
    Future<bool> Function(String noteId, String words, DateTime day);

/// The minute a task gets when the person named a day and no time: 9:00,
/// or for today once 9:00 has gone, the next whole hour.
const int taskNoteMorning = 9 * 60;

/// The minute a task on [day] gets with no time said, asked at [now]: never
/// one that has already gone today.
int taskNoteMinute(DateTime day, DateTime now) {
  final today =
      day.year == now.year && day.month == now.month && day.day == now.day;
  final minute = now.hour * 60 + now.minute;
  if (!today || minute < taskNoteMorning) return taskNoteMorning;
  return now.hour == 23 ? 23 * 60 + 59 : (now.hour + 1) * 60;
}

/// When a task asked for at [asked] goes (KAP-1034). A day alone, when the
/// person didn't ask to be reminded ([reminds]), puts it on that day with
/// no hour where [canDay]: `onDay`. Otherwise, with [canTime], at its
/// minute or [taskNoteMinute] when none was said, and `timed` unless that
/// has already gone, which is `gone`. A task neither timed nor on its day
/// keeps [at] in its words.
({AskWhen? at, bool gone, bool timed, bool onDay}) taskTiming(
  AskWhen? asked,
  DateTime now, {
  required bool canTime,
  required bool canDay,
  required bool reminds,
}) {
  if (asked != null && asked.minute == null && !reminds && canDay) {
    return (at: asked, gone: false, timed: false, onDay: true);
  }
  final at = asked == null || !canTime || asked.minute != null
      ? asked
      : AskWhen(
          asked.day,
          minute: taskNoteMinute(asked.day, now),
          nextYear: asked.nextYear,
        );
  final minute = at?.minute;
  final gone =
      canTime &&
      minute != null &&
      !DateTime(
        at!.day.year,
        at.day.month,
        at.day.day,
      ).add(Duration(minutes: minute)).isAfter(now);
  return (
    at: at,
    gone: gone,
    timed: at != null && canTime && !gone,
    onDay: false,
  );
}

/// The most details a note from [taskNoteAction] lists.
const int taskNoteDetailsMax = 12;

/// The longest a detail's label and its value may be.
const int taskNoteLabelMax = 40;
const int taskNoteValueMax = 300;

/// The longest a task's words may be.
const int taskNoteTaskMax = 200;

/// The longest a title may be.
const int taskNoteTitleMax = 120;

/// What a note from [taskNoteAction] holds besides its title: its task and
/// the day it's for, as a later step reads it.
class KapyTaskMade {
  const KapyTaskMade({
    required this.text,
    this.when,
    this.dateDropped = false,
    this.reminds = false,
    this.onDay = false,
    this.timePassed = false,
  });

  /// The task's words, as its line in the note holds them.
  final String text;

  /// The day, and maybe the minute, the person asked for.
  final AskWhen? when;

  /// Whether the person named a date that had already passed, so the task
  /// has none.
  final bool dateDropped;

  /// Whether the task has [when] as its time, with Remind me on.
  final bool reminds;

  /// Whether the task sits on [when]'s day with no hour, in its All day.
  final bool onDay;

  /// Whether the time the person said had already gone when they asked, so
  /// the task has no reminder and its words keep the date.
  final bool timePassed;

  Map<String, Object?> toJson() => {
    'text': text,
    if (when case final at?) ...{
      'day':
          '${at.day.year.toString().padLeft(4, '0')}-'
          '${at.day.month.toString().padLeft(2, '0')}-'
          '${at.day.day.toString().padLeft(2, '0')}',
      'minute': ?at.minute,
      if (at.nextYear) 'nextYear': true,
    },
    if (dateDropped) 'dateDropped': true,
    if (reminds) 'reminds': true,
    if (onDay) 'onDay': true,
    if (timePassed) 'timePassed': true,
  };

  static KapyTaskMade? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final text = raw['text'];
    if (text is! String || text.isEmpty || text.length > 2000) return null;
    final day = raw['day'] is String
        ? DateTime.tryParse(raw['day'] as String)
        : null;
    final minute = raw['minute'];
    return KapyTaskMade(
      text: text,
      when: day == null
          ? null
          : AskWhen(
              DateTime(day.year, day.month, day.day),
              minute: minute is int && minute >= 0 && minute < 1440
                  ? minute
                  : null,
              nextYear: raw['nextYear'] == true,
            ),
      dateDropped: raw['dateDropped'] == true,
      reminds: raw['reminds'] == true,
      onDay: raw['onDay'] == true,
      timePassed: raw['timePassed'] == true,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is KapyTaskMade &&
      other.text == text &&
      other.when == when &&
      other.dateDropped == dateDropped &&
      other.reminds == reminds &&
      other.onDay == onDay &&
      other.timePassed == timePassed;

  @override
  int get hashCode =>
      Object.hash(text, when, dateDropped, reminds, onDay, timePassed);
}

/// What [makeTaskNote] made: the note, its task, and how to take both back.
typedef TaskNoteMade = ({Note note, KapyTaskMade? task, McpUndo undo});

/// Whether [question], the person's own words, asks for a task or to be
/// reminded, so a picture or a forwarded chat that says "remind me" never
/// makes one on its own.
bool asksForTask(String question) => _taskWords.hasMatch(question);

/// Whether [question], the person's own words, asks to be reminded, which
/// gives a task on a day alone a time to remind at (KAP-1034).
bool asksToBeReminded(String question) => _remindWords.hasMatch(question);

final _remindWords = RegExp(
  '(?<![\\p{L}\\p{M}\\p{N}])(?:remind|reminds|reminder|reminders|reminding|'
  'alert me|notify me|ping me|nudge me|wake me|yaad dila|yad dila|'
  'याद दिला|रिमाइंड|रिमाइंडर)',
  caseSensitive: false,
  unicode: true,
);

final _taskWords = RegExp(
  '(?<![\\p{L}\\p{M}\\p{N}])(?:remind|reminds|reminder|reminders|remember|'
  'task|tasks|to-do|todo|to do|follow up|follow-up|followup|don\'t forget|'
  'dont forget|do not forget|yaad|yad|kaam|रिमाइंड|रिमाइंडर|याद|काम|टास्क)'
  '(?![\\p{L}\\p{M}\\p{N}])',
  caseSensitive: false,
  unicode: true,
);

/// [text] in lower case with only its letters, marks and digits, one space
/// between words: what "the same words" means when the person's words are
/// looked for in their question.
String _plain(String text) => text
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true), ' ')
    .trim();

/// One line of [raw], or null: no line breaks or characters a note can't
/// hold, and at most [max] characters.
String? _line(Object? raw, int max) {
  if (raw is! String) return null;
  final line = raw
      .replaceAll(RegExp('[\\x00-\\x1F\\x7F\\uFFFC]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (line.isEmpty || line.length > max) return null;
  return line;
}

/// A label naming a phone number or an email as a word of its own, so a
/// hotel's or an invoice number's label isn't taken for one.
final _phoneLabel = RegExp(
  '(?<![\\p{L}\\p{M}\\p{N}])(?:phone|telephone|mobile|cell|tel|whatsapp|'
  'contact number|फ़ोन|फोन|मोबाइल)(?![\\p{L}\\p{M}\\p{N}])|'
  '^(?:number|नंबर)\$',
  caseSensitive: false,
  unicode: true,
);
final _emailLabel = RegExp(
  '(?<![\\p{L}\\p{M}\\p{N}])(?:e-?mail|ईमेल|मेल)(?![\\p{L}\\p{M}\\p{N}])',
  caseSensitive: false,
  unicode: true,
);
final _phone = RegExp(
  r'^[+(]?[0-9][0-9 ()./\-]{5,}[0-9](?: ?(?:x|ext\.?) ?\d{1,5})?$',
);
final _email = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');

/// The details a model listed, as lines for the note: "Label: value", only
/// one that reads as what its label says, never the name of one of [files],
/// which are in the note already, and at most [taskNoteDetailsMax].
List<String> _detailLines(Object? raw, {required List<String> files}) {
  if (raw is! List) return const [];
  final lines = <String>[];
  for (final item in raw) {
    if (item is! Map) continue;
    final value = _line(item['value'], taskNoteValueMax);
    if (value == null || files.contains(value)) continue;
    final label = _line(item['label'], taskNoteLabelMax) ?? '';
    if (_emailLabel.hasMatch(label) && !_email.hasMatch(value)) continue;
    if (!_emailLabel.hasMatch(label) &&
        _phoneLabel.hasMatch(label) &&
        !_phone.hasMatch(value)) {
      continue;
    }
    final line = label.isEmpty ? value : '$label: $value';
    if (!lines.contains(line)) lines.add(line);
    if (lines.length == taskNoteDetailsMax) break;
  }
  return lines;
}

/// The day and minute [raw], an action's "when", names: read by the app's
/// own rules from the person's words, which must be in [question], so a
/// date written in a picture or a page never sets one. Null for none, and
/// `dropped` when the words named a date that has passed. In a [talk], a
/// weekday may be the later one the talk settled on (see [readAskWhen]).
({AskWhen? when, bool dropped}) taskWhenOf(
  Object? raw,
  String question,
  DateTime now, {
  bool talk = false,
}) {
  const none = (when: null, dropped: false);
  if (raw is! Map) return none;
  final words = raw['words'];
  if (words is! String) return none;
  final plain = _plain(words);
  if (plain.isEmpty || !' ${_plain(question)} '.contains(' $plain ')) {
    return none;
  }
  final date = raw['date'] is String
      ? DateTime.tryParse(raw['date'] as String)
      : null;
  final time = raw['time'] is String
      ? RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(raw['time'] as String)
      : null;
  final when = readAskWhen(
    words,
    now: now,
    modelDay: date,
    modelMinute: time == null
        ? null
        : int.parse(time[1]!) * 60 + int.parse(time[2]!),
    talk: talk,
  );
  final today = DateTime(now.year, now.month, now.day);
  return (
    when: when,
    dropped: when == null && date != null && date.isBefore(today),
  );
}

/// A task's box at the start of a line, Markdown's or the app's own.
final _box = RegExp(r'^([ \t]*)(?:[-*+] \[[ xX]\]|[☐☑]) ', multiLine: true);

/// [text] with every task's box made a bullet, but in code, which stays as
/// it was written.
String _withoutBoxes(String text) {
  final code = markdownCodeBlocks(text);
  return text.replaceAllMapped(
    _box,
    (box) =>
        code.any((block) => block.start <= box.end && block.end > box.start)
        ? box[0]!
        : '${box[1]}- ',
  );
}

/// Makes the note [input], a [taskNoteAction]'s input, asks for: titled,
/// with [media] at its top, then the task when [question] asks for one,
/// then the details, then any "body" written as a new note's is, its tasks
/// only list lines unless [question] asks for tasks. [now] is when the
/// person asked; [markdownNote] whether new notes are written in Markdown,
/// which decides the task's box. A day alone, when [question] doesn't ask
/// to be reminded, puts the task on that day with no hour through
/// [dayTask]. Otherwise, with [timeTask], the task gets its day as its
/// time, at [taskNoteMinute] when no time was said, with Remind me on;
/// without it, or when the time said has already gone, the date goes in the
/// task's words. Refused with a sentence the person can read.
Future<TaskNoteMade> makeTaskNote(
  McpLibrary library,
  Map<String, Object?> input, {
  required String question,
  required DateTime now,
  required List<NoteAttachmentRef> media,
  required bool markdownNote,
  List<String> files = const [],
  TimeTask? timeTask,
  DayTask? dayTask,
  bool talk = false,
}) async {
  final words = asksForTask(question)
      ? _line(
          input['task'],
          taskNoteTaskMax,
        )?.replaceFirst(RegExp(r'^(?:[-*+] \[[ xX]\]|[☐☑])\s*'), '')
      : null;
  final taskWords = words == null || words.isEmpty ? null : words;
  final read = taskWords == null
      ? (when: null, dropped: false)
      : taskWhenOf(input['when'], question, now, talk: talk);
  final (:at, :gone, :timed, :onDay) = taskTiming(
    read.when,
    now,
    canTime: timeTask != null,
    canDay: dayTask != null,
    reminds: asksToBeReminded(question),
  );
  final title =
      _line(input['title'], taskNoteTitleMax) ??
      noteTitleOf(taskWords ?? question);
  if (title.isEmpty) throw const McpRefusal('A note needs a title.');
  final task = taskWords == null
      ? null
      : KapyTaskMade(
          text: at == null || timed || onDay
              ? taskWords
              : '$taskWords · ${at.label}',
          when: at,
          dateDropped: read.dropped,
          timePassed: gone,
        );
  final lead = [
    if (task != null) '${markdownNote ? '- [ ] ' : '☐ '}${task.text}',
    ..._detailLines(input['details'], files: files),
  ].join('\n');
  final written = switch (input['body']) {
    final String text => noteTextOf(
      keepLinks(
        asksForTask(question) ? text : _withoutBoxes(text),
        linksIn(question),
      ),
      markdownNote: markdownNote,
    ),
    _ => null,
  };
  if (written != null && written.text.length > ActLimits.newNote) {
    throw const McpRefusal('That note would be too long.');
  }
  final text = written?.text.trim() ?? '';
  final body = [lead, text].where((part) => part.isNotEmpty).join('\n');
  if (body.isEmpty && media.isEmpty) {
    throw const McpRefusal('There was nothing to put in the note.');
  }
  final from = body.length - text.length;
  final offset = from - (written?.text.indexOf(text) ?? 0);
  final note = await library.createWithMedia(
    title: title,
    media: media,
    body: body,
    formats: [
      if (text.isNotEmpty)
        for (final range in written!.formats)
          if (range.end + offset > from && range.start + offset < body.length)
            NoteFormatRange(
              start: (range.start + offset).clamp(from, body.length),
              end: (range.end + offset).clamp(from, body.length),
              format: range.format,
            ),
    ],
  );
  final reminds =
      timed &&
      await timeTask!(
        note.id,
        taskWords!,
        TaskTime(at!.day, at.minute!, alert: true),
      );
  final placed = onDay && await dayTask!(note.id, taskWords!, at!.day);
  return (
    note: note,
    task: task == null || !(reminds || placed)
        ? task
        : KapyTaskMade(
            text: task.text,
            when: task.when,
            dateDropped: task.dateDropped,
            timePassed: task.timePassed,
            reminds: reminds,
            onDay: placed,
          ),
    undo: library.createdUndo(note),
  );
}

/// [reply] with the new note it writes made as [taskNoteAction]'s note
/// instead, so the files the person attached go at its top whichever way
/// the model wrote it. Left as it is when it makes that note already, or
/// when [applyActReply] would hold the new note back to ask first.
ActReply withFilesOnTop(
  ActReply reply, {
  required String question,
  required String? targetId,
}) {
  final newNote = reply.newNote;
  if (newNote == null ||
      reply.actions.any((action) => action.name == taskNoteAction) ||
      !asksForChange(question) ||
      (targetId != null && !asksForNote(question))) {
    return reply;
  }
  return ActReply(
    reply: reply.reply,
    changes: reply.changes,
    sources: reply.sources,
    actions: [
      (
        name: taskNoteAction,
        input: {'title': newNote.title, 'task': null, 'body': newNote.body},
      ),
      ...reply.actions,
    ],
  );
}
