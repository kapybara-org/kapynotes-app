import 'dart:io';
import 'dart:typed_data';

import '../data/note_format.dart';
import '../data/task_index.dart';
import '../data/task_repeat.dart';

/// The apps Import knows, in the order the dialog lists them.
enum ImportApp {
  evernote('Evernote'),
  appleNotes('Apple Notes'),

  /// Apple Notes again, from the copy of iCloud Notes Apple sends, on any
  /// device.
  appleCopy('Apple Notes'),
  reminders('Reminders'),
  microsoftTodo('Microsoft To Do'),
  keep('Google Keep'),
  todoist('Todoist'),
  ticktick('TickTick'),
  other('Other apps'),
  kapyBackup('Kapy Notes backup');

  const ImportApp(this.label);

  final String label;

  /// The folder everything from this app lands in.
  String get folderName => 'From $label';
}

/// A file or folder the person chose or dropped.
class ImportInput {
  const ImportInput(this.path);

  final String path;

  String get name => path.split(Platform.pathSeparator).last;

  bool get isDirectory => FileSystemEntity.isDirectorySync(path);
}

/// A picture or file a note will hold, read only when the note is written.
class ImportedFile {
  const ImportedFile({
    required this.name,
    required this.mime,
    required this.size,
    required this.read,
  });

  final String name;
  final String mime;
  final int size;
  final Future<Uint8List> Function() read;

  bool get isImage => mime.startsWith('image/');
}

/// A file's place in a note's text: the U+FFFC at [offset] stands for it.
class ImportedFilePlace {
  const ImportedFilePlace(this.offset, this.file);

  final int offset;
  final ImportedFile file;
}

/// A note's words and how they look, with its files still to be stored.
class ImportedContent {
  const ImportedContent({
    required this.text,
    this.formats = const [],
    this.files = const [],
  });

  final String text;
  final List<NoteFormatRange> formats;
  final List<ImportedFilePlace> files;
}

/// When one of a note's open tasks is due, for its record once the note is
/// written: the task is found by [words], what its line says after the box,
/// in the order the note's open tasks read.
class ImportedTaskTime {
  const ImportedTaskTime(
    this.words,
    this.time, {
    this.repeat,
    this.dayOnly = false,
  });

  final String words;
  final TaskTime time;

  /// How it repeats, when Kapy Notes can follow the other app's rule.
  final TaskRepeat? repeat;

  /// The app gave it a day and no time, so its minute is the one an import
  /// gives such a task.
  final bool dayOnly;
}

/// One thing a source read, before it becomes a note.
class ImportedNote {
  const ImportedNote({
    required this.key,
    required this.content,
    required this.createdAt,
    required this.updatedAt,
    this.folder = const [],
    this.tags = const [],
    this.pinned = false,
    this.archived = false,
    this.tasks = 0,
    this.times = const [],
    this.repeatsInWords = 0,
    this.formerKeys = const [],
  });

  /// Names this item within its app and stays the same between exports of
  /// it. Import derives the note's id from it, which is what keeps a second
  /// import from doubling.
  final String key;
  final ImportedContent content;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// Folders under the app's own, outermost first.
  final List<String> folder;
  final List<String> tags;
  final bool pinned;
  final bool archived;

  /// How many tasks the note holds, for the preview's count.
  final int tasks;

  /// The times of its open tasks that have a date, in the order they read.
  final List<ImportedTaskTime> times;

  /// Open tasks that repeat in a way Kapy Notes can't follow, which keep
  /// how they repeat in their words.
  final int repeatsInWords;

  /// Keys an earlier Kapy Notes gave this item's notes instead: 1.35 put a
  /// task list's dated tasks in a note for each day. When any of them came
  /// in before, this note did too.
  final List<String> formerKeys;
}

/// Gives the event loop a turn once the work since the last one has run long
/// enough to cost a frame, so reading a big export doesn't freeze the window.
/// Sources call it between notes: awaiting work that is already done only
/// yields to microtasks, which never lets the UI draw.
class ImportPause {
  ImportPause({this.slice = const Duration(milliseconds: 8)});

  final Duration slice;
  final Stopwatch _since = Stopwatch()..start();

  Future<void> call() async {
    if (_since.elapsed < slice) return;
    await Future<void>.delayed(Duration.zero);
    _since
      ..reset()
      ..start();
  }
}

/// Why something was left out.
enum ImportSkipReason {
  locked,
  empty,
  trashed,
  tooBig,
  unreadable,

  /// The note came, but some of its files couldn't and stayed in the app.
  filesStayed,

  /// A flagged email in Microsoft To Do: it stays in Outlook.
  flaggedEmail,

  /// The note came, but its drawing or handwriting stayed in the app.
  drawing,

  /// A part of an export that came in parts wasn't chosen; its name says
  /// which, as "Part 2 of 3".
  partMissing,
}

class ImportSkip {
  const ImportSkip(this.reason, {this.name});

  final ImportSkipReason reason;
  final String? name;
}

/// A list the person picks or leaves before importing: its key, its name,
/// and how many of its tasks are open and how many finished.
class ImportGroup {
  const ImportGroup({
    required this.key,
    required this.name,
    required this.open,
    this.finished = 0,
  });

  final String key;
  final String name;
  final int open;
  final int finished;
}

/// The notes for one choice of lists: those [keys] name, with their
/// finished tasks or without.
typedef ImportPick =
    List<ImportedNote> Function(Set<String> keys, {required bool finished});

/// What a source found in the person's files.
class ImportRead {
  const ImportRead({
    required this.app,
    required this.notes,
    this.skipped = const [],
    this.cutOff = const [],
    this.inputNames = const [],
    this.groups = const [],
    this.pick,
    this.cleanUp,
  });

  final ImportApp app;
  final List<ImportedNote> notes;
  final List<ImportSkip> skipped;

  /// Files that ended part way; the notes before the break are in [notes].
  final List<String> cutOff;
  final List<String> inputNames;

  /// The lists the person picks from, for a source that offers the choice,
  /// with [pick] to make their notes; [notes] is then every open task of
  /// every list.
  final List<ImportGroup> groups;
  final ImportPick? pick;

  /// Removes whatever the source unpacked to read its files; called once the
  /// import is written or dropped.
  final Future<void> Function()? cleanUp;

  int get taskCount => notes.fold(0, (sum, note) => sum + note.tasks);

  /// The same read with [chosen] as its notes, for one choice of [groups].
  /// What it unpacked stays the first read's to clean up.
  ImportRead withNotes(List<ImportedNote> chosen) => ImportRead(
    app: app,
    notes: chosen,
    skipped: skipped,
    cutOff: cutOff,
    inputNames: inputNames,
    groups: groups,
    pick: pick,
  );

  int get fileCount =>
      notes.fold(0, (sum, note) => sum + note.content.files.length);

  int get fileBytes => notes.fold(
    0,
    (sum, note) =>
        sum + note.content.files.fold(0, (bytes, f) => bytes + f.file.size),
  );
}

/// Thrown by a source when none of the inputs is its app's export.
class ImportNotThisApp implements Exception {
  const ImportNotThisApp(this.app, {this.holds});

  final ImportApp app;

  /// What the inputs hold instead, in the words their maker uses, when the
  /// source can tell: "iCloud Photos" for another part of Apple's copy.
  final String? holds;
}

/// Thrown by a source when the inputs are its app's, but laid out in a way
/// it doesn't know, so that reading them would bring only some of the notes
/// or bring them wrongly.
class ImportUnfamiliar implements Exception {
  const ImportUnfamiliar(this.app);

  final ImportApp app;
}

/// Thrown by a source that reads an app on this device when the person
/// hasn't let Kapy Notes read it.
class ImportNotAllowed implements Exception {
  const ImportNotAllowed(this.app);

  final ImportApp app;
}

/// Thrown by a source that reads an app on this device when the app
/// couldn't be reached, or stopped answering part way.
class ImportUnreachable implements Exception {
  const ImportUnreachable(this.app);

  final ImportApp app;
}

/// Thrown by a source that signs in when the sign-in ran out before
/// everything was read.
class ImportSignedOut implements Exception {
  const ImportSignedOut(this.app);

  final ImportApp app;
}

/// Thrown by a source that signs in when the sign-in didn't work.
class ImportSignInFailed implements Exception {
  const ImportSignInFailed(this.app);

  final ImportApp app;
}

/// Thrown by a source that signs in when the person closed the sign-in, or
/// it was stopped: nothing to say, only back to the steps.
class ImportCancelled implements Exception {
  const ImportCancelled(this.app);

  final ImportApp app;
}

/// Reads one app's export.
abstract class ImportSource {
  const ImportSource();

  ImportApp get app;

  /// Whether [input] looks like this app's export, from its name and first
  /// bytes only, for a file dropped with no app chosen.
  bool claims(ImportInput input);

  Future<ImportRead> read(List<ImportInput> inputs);
}

/// Reads files big enough to take a while, counting what it has read.
abstract class ImportCountingSource extends ImportSource {
  const ImportCountingSource();

  @override
  Future<ImportRead> read(List<ImportInput> inputs) => readCounting(inputs);

  /// Reads [inputs]. [progress] hears how many of their items are read so
  /// far, out of how many, as the reading goes.
  Future<ImportRead> readCounting(
    List<ImportInput> inputs, {
    void Function(int done, int total)? progress,
  });
}

/// Reads an app straight from this device, with no files to choose.
abstract class ImportDirectSource extends ImportSource {
  const ImportDirectSource();

  @override
  bool claims(ImportInput input) => false;

  @override
  Future<ImportRead> read(List<ImportInput> inputs) => readHere();

  /// Reads the app. [progress] hears how many of its items are read so far,
  /// out of how many, as the reading goes.
  Future<ImportRead> readHere({void Function(int done, int total)? progress});

  /// Stops a read waiting on something outside the app, such as a sign-in
  /// in the browser; the read then ends with [ImportCancelled].
  Future<void> stopReading() async {}
}
