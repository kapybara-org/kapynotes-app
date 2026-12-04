import 'package:flutter/foundation.dart';

import '../core/platform.dart';
import '../data/folders.dart';
import '../data/note_days.dart';
import '../data/notes_store.dart';
import '../data/tags.dart';
import 'import_model.dart';
import 'import_writer.dart';
import 'sources/apple_notes.dart';
import 'sources/evernote.dart';
import 'sources/keep.dart';
import 'sources/markdown.dart';
import 'sources/reminders.dart';
import 'sources/ticktick.dart';
import 'sources/todoist.dart';

/// The sources, most particular first: Markdown claims any folder, so it is
/// asked last when a drop names no app, and a drop of Markdown is read as
/// Other apps rather than Apple Notes. A Mac reads Notes itself; an iPhone
/// takes the Markdown files Notes saves. Reminders are read on both.
List<ImportSource> importSources({DateTime Function()? now}) => [
  EvernoteSource(now: now),
  KeepSource(now: now),
  TodoistSource(now: now),
  TickTickSource(now: now),
  MarkdownSource(now: now),
  if (AppPlatform.isMacOS)
    const AppleNotesSource()
  else
    MarkdownSource(now: now, app: ImportApp.appleNotes),
  RemindersSource(now: now),
];

/// The limits an import is planned against, read when it is planned.
class ImportLimits {
  const ImportLimits({
    required this.maxFileBytes,
    this.noteLimit,
    this.noteCount = 0,
    this.storageRoom,
  });

  final int maxFileBytes;
  final int? noteLimit;
  final int noteCount;
  final int? storageRoom;
}

enum ImportStage { reading, preview, writing, done }

/// Why a read gave nothing to preview.
enum ImportProblem {
  /// None of the files is the chosen app's export.
  notThisApp,

  /// Dropped files that no source recognises.
  unknown,

  /// The files were that app's, but held nothing to import.
  nothing,

  /// The person hasn't let Kapy Notes read the app on this device.
  notAllowed,

  /// The app on this device couldn't be reached, or stopped answering.
  unreachable,
}

/// One run of Import, from the files to the summary, for the dialog and
/// the phone sheet to show.
class ImportSession extends ChangeNotifier {
  ImportSession({
    required this.notes,
    required this.limits,
    this.folders,
    this.tags,
    this.days,
    List<ImportSource>? sources,
  }) : sources = sources ?? importSources();

  final NotesStore notes;
  final FolderStore? folders;
  final TagStore? tags;
  final NoteDayStore? days;
  final ImportLimits Function() limits;
  final List<ImportSource> sources;

  ImportStage? _stage;
  ImportApp? _app;
  ImportProblem? _problem;
  ImportPlan? _plan;
  ImportResult? _result;
  ImportRead? _read;
  int _done = 0;
  int _total = 0;
  bool _stopping = false;
  bool _undone = false;
  bool _closed = false;

  ImportStage? get stage => _stage;
  ImportApp? get app => _app;
  ImportProblem? get problem => _problem;
  ImportPlan? get plan => _plan;
  ImportResult? get result => _result;
  int get done => _done;
  int get total => _total;
  bool get undone => _undone;

  /// Whether [app] is read straight from this device, with no files.
  bool readsHere(ImportApp app) => sourceFor(app) is ImportDirectSource;

  ImportSource? sourceFor(ImportApp app) {
    for (final source in sources) {
      if (source.app == app) return source;
    }
    return null;
  }

  /// The app whose export [inputs] are, for a drop, or null.
  ImportApp? detect(List<ImportInput> inputs) {
    for (final source in sources) {
      if (inputs.any(source.claims)) return source.app;
    }
    return null;
  }

  /// Reads [inputs] as [app]'s export, or as whichever app they belong to
  /// when [app] is null, and plans the import.
  Future<void> read(List<ImportInput> inputs, {ImportApp? app}) async {
    if (_stage == ImportStage.reading || _stage == ImportStage.writing) return;
    await _release();
    _problem = null;
    _plan = null;
    _result = null;
    _undone = false;
    final chosen = app ?? detect(inputs);
    _app = chosen;
    final source = chosen == null ? null : sourceFor(chosen);
    if (source == null) {
      _problem = ImportProblem.unknown;
      _stage = null;
      _notify();
      return;
    }
    _stage = ImportStage.reading;
    _done = 0;
    _total = 0;
    _notify();
    final ImportRead read;
    try {
      read = source is ImportDirectSource
          ? await source.readHere(
              progress: (done, total) {
                _done = done;
                _total = total;
                _notify();
              },
            )
          : await source.read(inputs);
    } on Exception catch (e) {
      if (_closed) return;
      _problem = switch (e) {
        ImportNotThisApp() => ImportProblem.notThisApp,
        ImportNotAllowed() => ImportProblem.notAllowed,
        ImportUnreachable() => ImportProblem.unreachable,
        _ => null,
      };
      if (_problem == null) rethrow;
      _stage = null;
      _notify();
      return;
    }
    if (_closed) {
      await read.cleanUp?.call();
      return;
    }
    _read = read;
    final limit = limits();
    _plan = ImportPlan.of(
      read,
      notes,
      maxFileBytes: limit.maxFileBytes,
      noteLimit: limit.noteLimit,
      noteCount: limit.noteCount,
      storageRoom: limit.storageRoom,
      folders: folders,
    );
    if (read.notes.isEmpty) _problem = ImportProblem.nothing;
    _stage = ImportStage.preview;
    _notify();
  }

  /// Writes the planned import. [stop] ends it between notes, keeping what
  /// is in by then.
  Future<void> write() async {
    final plan = _plan;
    if (plan == null || _stage != ImportStage.preview) return;
    _stage = ImportStage.writing;
    _done = 0;
    _total = plan.noteTotal;
    _stopping = false;
    _notify();
    _result = await writeImport(
      plan,
      notes: notes,
      folders: folders,
      tags: tags,
      days: days,
      progress: (done, total) {
        _done = done;
        _total = total;
        _notify();
      },
      stopped: () => _stopping,
    );
    await _release();
    _stage = ImportStage.done;
    _notify();
  }

  void stop() {
    if (_stage != ImportStage.writing) return;
    _stopping = true;
  }

  /// Takes the finished import back.
  void undo() {
    final result = _result;
    if (result == null || _undone || _stage != ImportStage.done) return;
    undoImport(result, notes: notes, folders: folders, tags: tags);
    _undone = true;
    _notify();
  }

  /// Brings an undone import back: its notes leave Recently deleted and go
  /// back in their folders, with their tags and pins.
  Future<void> putBack() async {
    final plan = _plan;
    if (plan == null || !_undone || _stage != ImportStage.done) return;
    final limit = limits();
    _plan = ImportPlan.of(
      plan.read,
      notes,
      maxFileBytes: limit.maxFileBytes,
      noteLimit: limit.noteLimit,
      noteCount: limit.noteCount,
      storageRoom: limit.storageRoom,
      folders: folders,
    );
    _undone = false;
    _stage = ImportStage.preview;
    await write();
  }

  /// Back to the list of apps, dropping anything read but not written.
  Future<void> reset() async {
    if (_stage == ImportStage.writing) return;
    await _release();
    _stage = null;
    _app = null;
    _problem = null;
    _plan = null;
    _result = null;
    _undone = false;
    _notify();
  }

  void _notify() {
    if (!_closed) notifyListeners();
  }

  Future<void> _release() async {
    final read = _read;
    _read = null;
    await read?.cleanUp?.call();
  }

  @override
  void dispose() {
    _closed = true;
    _stopping = true;
    _release();
    super.dispose();
  }
}
