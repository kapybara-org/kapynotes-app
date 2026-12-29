import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/haptics.dart';
import '../core/platform.dart';
import '../data/folders.dart';
import '../data/notes_store.dart';
import '../data/tags.dart';
import '../data/task_library.dart';
import 'import_model.dart';
import 'import_times.dart';
import 'import_writer.dart';
import 'sources/apple_copy.dart';
import 'sources/apple_notes.dart';
import 'sources/evernote.dart';
import 'sources/keep.dart';
import 'sources/markdown.dart';
import 'sources/microsoft_todo.dart';
import 'sources/reminders.dart';
import 'sources/ticktick.dart';
import 'sources/todoist.dart';

/// The sources, most particular first: Markdown claims any folder, so it is
/// asked last when a drop names no app, and a drop of Markdown is read as
/// Other apps rather than Apple Notes. A Mac reads Notes itself; an iPhone
/// takes the Markdown files Notes saves. Reminders are read on both. The
/// copy of iCloud Notes Apple sends is read everywhere.
/// Microsoft To Do is signed in to, where this build can sign in to
/// Microsoft.
List<ImportSource> importSources({DateTime Function()? now}) => [
  EvernoteSource(now: now),
  KeepSource(now: now),
  AppleCopySource(now: now),
  TodoistSource(now: now),
  TickTickSource(now: now),
  MarkdownSource(now: now),
  if (AppPlatform.isMacOS)
    const AppleNotesSource()
  else
    MarkdownSource(now: now, app: ImportApp.appleNotes),
  RemindersSource(now: now),
  if (MicrosoftTodoSource.offered) MicrosoftTodoSource.signingIn(now: now),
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

  /// The files were that app's, but laid out in a way its reader doesn't
  /// know.
  unfamiliar,

  /// The person hasn't let Kapy Notes read the app on this device.
  notAllowed,

  /// The app on this device couldn't be reached, or stopped answering.
  unreachable,

  /// The app's sign-in ran out before everything was read.
  signedOut,

  /// The app's sign-in didn't work.
  signInFailed,
}

/// One run of Import, from the files to the summary, for the dialog and
/// the phone sheet to show.
class ImportSession extends ChangeNotifier {
  ImportSession({
    required this.notes,
    required this.limits,
    this.folders,
    this.tags,
    this.tasks,
    List<ImportSource>? sources,
    DateTime Function()? now,
  }) : sources = sources ?? importSources(now: now),
       _now = now ?? DateTime.now;

  final NotesStore notes;
  final FolderStore? folders;
  final TagStore? tags;

  /// Where the open tasks an import brings get their dates as times; none
  /// get one without it.
  final TaskLibrary? tasks;
  final ImportLimits Function() limits;
  final DateTime Function() _now;
  final List<ImportSource> sources;

  ImportStage? _stage;
  ImportApp? _app;
  ImportProblem? _problem;
  String? _holds;
  ImportPlan? _plan;
  ImportResult? _result;
  ImportRead? _read;
  int _done = 0;
  int _total = 0;
  int _reading = 0;
  ImportSource? _readingFrom;
  Set<String> _picked = const {};
  bool _finished = false;
  bool _stopping = false;
  bool _undone = false;
  bool _closed = false;

  ImportStage? get stage => _stage;
  ImportApp? get app => _app;
  ImportProblem? get problem => _problem;

  /// What the files hold instead, when they aren't the chosen app's export
  /// and the source could tell: "iCloud Photos".
  String? get holds => _holds;
  ImportPlan? get plan => _plan;
  ImportResult? get result => _result;
  int get done => _done;
  int get total => _total;
  bool get undone => _undone;

  /// The lists the person can pick from before importing, for an app that
  /// offers the choice; empty otherwise.
  List<ImportGroup> get groups => _read?.groups ?? const [];

  /// The lists picked, and whether their finished tasks come too.
  Set<String> get picked => _picked;
  bool get finished => _finished;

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
    _holds = null;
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
    final reading = ++_reading;
    _readingFrom = source;
    _notify();
    bool current() => !_closed && reading == _reading;
    void counted(int done, int total) {
      if (!current()) return;
      _done = done;
      _total = total;
      _notify();
    }

    final ImportRead read;
    try {
      read = switch (source) {
        ImportDirectSource() => await source.readHere(progress: counted),
        ImportCountingSource() => await source.readCounting(
          inputs,
          progress: counted,
        ),
        _ => await source.read(inputs),
      };
    } on Exception catch (e) {
      if (!current()) return;
      _readingFrom = null;
      if (e is ImportCancelled) {
        _stage = null;
        _notify();
        return;
      }
      if (e is ImportNotThisApp) _holds = e.holds;
      _problem = switch (e) {
        ImportNotThisApp() => ImportProblem.notThisApp,
        ImportUnfamiliar() => ImportProblem.unfamiliar,
        ImportNotAllowed() => ImportProblem.notAllowed,
        ImportUnreachable() => ImportProblem.unreachable,
        ImportSignedOut() => ImportProblem.signedOut,
        ImportSignInFailed() => ImportProblem.signInFailed,
        _ => null,
      };
      if (_problem == null) rethrow;
      _stage = null;
      _notify();
      return;
    }
    if (!current()) {
      await read.cleanUp?.call();
      return;
    }
    _readingFrom = null;
    _read = read;
    _finished = false;
    _picked = {
      for (final group in read.groups)
        if (group.open > 0 && _fresh(group.key)) group.key,
    };
    _plan = _planOf(read);
    final empty = read.groups.isEmpty
        ? read.notes.isEmpty
        : read.groups.every((g) => g.open == 0 && g.finished == 0);
    if (empty) _problem = ImportProblem.nothing;
    _stage = ImportStage.preview;
    _notify();
  }

  /// The plan for [read], or for the lists picked from it.
  ImportPlan _planOf(ImportRead read) {
    final pick = read.pick;
    final limit = limits();
    return ImportPlan.of(
      pick == null ? read : read.withNotes(pick(_picked, finished: _finished)),
      notes,
      maxFileBytes: limit.maxFileBytes,
      noteLimit: limit.noteLimit,
      noteCount: limit.noteCount,
      storageRoom: limit.storageRoom,
      folders: folders,
    );
  }

  /// Whether the list [key] names would bring anything: it holds tasks the
  /// choice brings, and an earlier import hasn't brought it already.
  bool canPick(String key) {
    final read = _read;
    final pick = read?.pick;
    if (read == null || pick == null) return false;
    final group = read.groups.where((g) => g.key == key).firstOrNull;
    if (group == null || group.open + (_finished ? group.finished : 0) == 0) {
      return false;
    }
    return _fresh(key);
  }

  /// Whether the list [key] names came in with an earlier import, and is
  /// still here or was deleted for good since.
  bool alreadyHere(String key) => _read?.pick != null && !_fresh(key);

  /// Whether the list [key] names isn't in Kapy Notes from an earlier
  /// import, that is still here or was deleted for good since.
  bool _fresh(String key) {
    final pick = _read?.pick;
    if (pick == null) return false;
    for (final note in pick({key}, finished: _finished)) {
      final fate = importFateOf(note, notes);
      if (fate == ImportFate.alreadyHere || fate == ImportFate.deletedSince) {
        return false;
      }
    }
    return true;
  }

  /// Picks the list [key] names, or leaves it.
  void pickGroup(String key, {required bool picked}) {
    final read = _read;
    if (read == null || _stage != ImportStage.preview) return;
    if (picked && !canPick(key)) return;
    _picked = picked ? {..._picked, key} : ({..._picked}..remove(key));
    _plan = _planOf(read);
    _notify();
  }

  /// Brings the picked lists' finished tasks too, or leaves them.
  void bringFinished(bool finished) {
    final read = _read;
    if (read == null || _stage != ImportStage.preview) return;
    _finished = finished;
    _picked = {
      for (final key in _picked)
        if (canPick(key)) key,
    };
    _plan = _planOf(read);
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
    final result = await writeImport(
      plan,
      notes: notes,
      folders: folders,
      tags: tags,
      progress: (done, total) {
        _done = done;
        _total = total;
        _notify();
      },
      stopped: () => _stopping,
    );
    final library = tasks;
    if (library != null) {
      final made = result.made.toSet();
      await timeImportedTasks(library, {
        for (final entry in plan.writing)
          if (made.contains(entry.id)) entry.id: entry.note.times,
      }, now: _now);
    }
    _result = result;
    await _release();
    _stage = ImportStage.done;
    Haptics.succeeded();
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

  /// Back to the list of apps, dropping anything read but not written, and
  /// stopping a read that waits on a sign-in.
  Future<void> reset() async {
    if (_stage == ImportStage.writing) return;
    _reading++;
    final source = _readingFrom;
    _readingFrom = null;
    if (source is ImportDirectSource) unawaited(source.stopReading());
    await _release();
    _stage = null;
    _app = null;
    _problem = null;
    _holds = null;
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
    final source = _readingFrom;
    if (source is ImportDirectSource) unawaited(source.stopReading());
    _release();
    super.dispose();
  }
}
