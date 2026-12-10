import 'dart:io';
import 'dart:typed_data';

import '../data/note_format.dart';

/// The apps Import knows, in the order the dialog lists them.
enum ImportApp {
  evernote('Evernote'),
  appleNotes('Apple Notes'),
  reminders('Reminders'),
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
    this.day,
    this.tasks = 0,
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

  /// The day the note is given, for tasks with that due date.
  final DateTime? day;

  /// How many tasks the note holds, for the preview's count.
  final int tasks;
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
}

class ImportSkip {
  const ImportSkip(this.reason, {this.name});

  final ImportSkipReason reason;
  final String? name;
}

/// What a source found in the person's files.
class ImportRead {
  const ImportRead({
    required this.app,
    required this.notes,
    this.skipped = const [],
    this.cutOff = const [],
    this.inputNames = const [],
    this.cleanUp,
  });

  final ImportApp app;
  final List<ImportedNote> notes;
  final List<ImportSkip> skipped;

  /// Files that ended part way; the notes before the break are in [notes].
  final List<String> cutOff;
  final List<String> inputNames;

  /// Removes whatever the source unpacked to read its files; called once the
  /// import is written or dropped.
  final Future<void> Function()? cleanUp;

  int get taskCount => notes.fold(0, (sum, note) => sum + note.tasks);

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
  const ImportNotThisApp(this.app);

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

/// Reads one app's export.
abstract class ImportSource {
  const ImportSource();

  ImportApp get app;

  /// Whether [input] looks like this app's export, from its name and first
  /// bytes only, for a file dropped with no app chosen.
  bool claims(ImportInput input);

  Future<ImportRead> read(List<ImportInput> inputs);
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
}
