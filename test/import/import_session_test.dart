import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/import/import_session.dart';

import '../support/haptics.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'import-session-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

class _Source extends ImportSource {
  _Source(this.app, this.suffix, this.notes);

  @override
  final ImportApp app;
  final String suffix;
  final List<ImportedNote> notes;
  int cleaned = 0;

  @override
  bool claims(ImportInput input) => input.path.endsWith(suffix);

  @override
  Future<ImportRead> read(List<ImportInput> inputs) async {
    if (!inputs.any(claims)) throw ImportNotThisApp(app);
    return ImportRead(
      app: app,
      notes: notes,
      inputNames: [for (final input in inputs) input.name],
      cleanUp: () async => cleaned++,
    );
  }
}

/// Reads [app] on this device: refuses with [fault], or reads [notes],
/// telling the count after each.
class _Direct extends ImportDirectSource {
  _Direct(this.app, {this.notes = const [], this.fault});

  @override
  final ImportApp app;
  final List<ImportedNote> notes;
  final Exception? fault;

  @override
  Future<ImportRead> readHere({
    void Function(int done, int total)? progress,
  }) async {
    if (fault case final fault?) throw fault;
    for (var i = 1; i <= notes.length; i++) {
      progress?.call(i, notes.length);
    }
    return ImportRead(app: app, notes: notes);
  }
}

/// Reads files, telling the count after each note, or finds another part
/// of Apple's copy.
class _Counting extends ImportCountingSource {
  _Counting(this.notes, {this.holds});

  final List<ImportedNote> notes;
  final String? holds;

  @override
  ImportApp get app => ImportApp.appleCopy;

  @override
  bool claims(ImportInput input) => input.path.endsWith('.zip');

  @override
  Future<ImportRead> readCounting(
    List<ImportInput> inputs, {
    void Function(int done, int total)? progress,
  }) async {
    if (holds != null) throw ImportNotThisApp(app, holds: holds);
    for (var i = 1; i <= notes.length; i++) {
      progress?.call(i, notes.length);
    }
    return ImportRead(app: app, notes: notes);
  }
}

ImportedNote _note(String key) => ImportedNote(
  key: key,
  content: ImportedContent(text: 'Note $key'),
  createdAt: DateTime.utc(2024),
  updatedAt: DateTime.utc(2024),
);

void main() {
  late Directory temp;
  late NotesStore notes;
  late FolderStore folders;
  late _Source evernote;
  late _Source markdown;
  late ImportSession session;

  setUp(() async {
    final store = _MemoryStore();
    temp = await Directory.systemTemp.createTemp('kapy-import-session');
    notes = NotesStore(store, blobs: BlobStore(directory: temp));
    await notes.load();
    folders = FolderStore(store);
    evernote = _Source(ImportApp.evernote, '.enex', [
      for (var i = 0; i < 5; i++) _note('e$i'),
    ]);
    markdown = _Source(ImportApp.other, '', const []);
    session = ImportSession(
      notes: notes,
      folders: folders,
      limits: () => const ImportLimits(maxFileBytes: 1000),
      sources: [evernote, markdown],
    );
  });

  tearDown(() async {
    session.dispose();
    await temp.delete(recursive: true);
  });

  test('a drop is read as the app whose export it is', () async {
    await session.read([const ImportInput('/x/Work.enex')]);
    expect(session.app, ImportApp.evernote);
    expect(session.stage, ImportStage.preview);
    expect(session.plan!.noteTotal, 5);
  });

  test('a particular source is asked before the catch-all one', () {
    expect(
      session.detect([const ImportInput('/x/a.enex')]),
      ImportApp.evernote,
    );
    expect(session.detect([const ImportInput('/x/notes')]), ImportApp.other);
  });

  test(
    'the wrong file for the chosen app is a problem, not a preview',
    () async {
      await session.read([
        const ImportInput('/x/a.csv'),
      ], app: ImportApp.evernote);
      expect(session.problem, ImportProblem.notThisApp);
      expect(session.stage, isNull);
    },
  );

  test('an app with no source here is unknown', () async {
    await session.read([const ImportInput('/x/a.enex')], app: ImportApp.keep);
    expect(session.problem, ImportProblem.unknown);
  });

  test('an export with nothing in it says so', () async {
    await session.read([const ImportInput('/x/empty')]);
    expect(session.problem, ImportProblem.nothing);
    expect(session.plan!.nothingNew, isTrue);
  });

  test('an import that finishes is felt once, as success', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final felt = listenForHaptics();
    await session.read([const ImportInput('/x/Work.enex')]);
    expect(felt, isEmpty);
    await session.write();
    await Future<void>.delayed(Duration.zero);
    expect(felt, [Felt.success]);
    session.undo();
    await Future<void>.delayed(Duration.zero);
    expect(felt, [Felt.success]);
  });

  test('writing reports progress, cleans up, and undo takes it back', () async {
    await session.read([const ImportInput('/x/Work.enex')]);
    final seen = <int>[];
    session.addListener(() {
      if (session.stage == ImportStage.writing) seen.add(session.done);
    });
    await session.write();
    expect(session.stage, ImportStage.done);
    expect(session.result!.notes, 5);
    expect(seen.last, 5);
    expect(evernote.cleaned, 1);
    session.undo();
    expect(session.undone, isTrue);
    expect(notes.byId(notes.importedId('e0'))!.isTrashed, isTrue);
    session.undo();
    expect(notes.notes.where((n) => n.isTrashed), isEmpty);
  });

  test('stop keeps what is in so far', () async {
    await session.read([const ImportInput('/x/Work.enex')]);
    session.addListener(() {
      if (session.stage == ImportStage.writing && session.done == 2) {
        session.stop();
      }
    });
    await session.write();
    expect(session.result!.stopped, isTrue);
    expect(session.result!.made, hasLength(2));
  });

  test('going back drops what was read', () async {
    await session.read([const ImportInput('/x/Work.enex')]);
    await session.reset();
    expect(session.stage, isNull);
    expect(session.plan, isNull);
    expect(evernote.cleaned, 1);
  });

  group('files that take a while to read', () {
    test('the count moves as they are read', () async {
      final copy = ImportSession(
        notes: notes,
        folders: folders,
        limits: () => const ImportLimits(maxFileBytes: 1000),
        sources: [
          _Counting([_note('a1'), _note('a2')]),
        ],
      );
      addTearDown(copy.dispose);
      final seen = <(ImportStage?, int, int)>[];
      copy.addListener(() => seen.add((copy.stage, copy.done, copy.total)));
      await copy.read([const ImportInput('/x/iCloud Notes.zip')]);
      expect(seen, [
        (ImportStage.reading, 0, 0),
        (ImportStage.reading, 1, 2),
        (ImportStage.reading, 2, 2),
        (ImportStage.preview, 2, 2),
      ]);
    });

    test(
      'another part of a copy says what it holds, until read again',
      () async {
        final source = _Counting(const [], holds: 'iCloud Mail');
        final copy = ImportSession(
          notes: notes,
          folders: folders,
          limits: () => const ImportLimits(maxFileBytes: 1000),
          sources: [source],
        );
        addTearDown(copy.dispose);
        await copy.read([const ImportInput('/x/iCloud Mail.zip')]);
        expect(copy.problem, ImportProblem.notThisApp);
        expect(copy.holds, 'iCloud Mail');
        await copy.reset();
        expect(copy.holds, isNull);
      },
    );
  });

  group('an app read on this device', () {
    ImportSession direct(_Direct source) => ImportSession(
      notes: notes,
      folders: folders,
      limits: () => const ImportLimits(maxFileBytes: 1000),
      sources: [evernote, source],
    );

    test('reads with no files, and the count moves as it reads', () async {
      final here = direct(
        _Direct(ImportApp.reminders, notes: [_note('r1'), _note('r2')]),
      );
      addTearDown(here.dispose);
      final seen = <(ImportStage?, int, int)>[];
      here.addListener(() => seen.add((here.stage, here.done, here.total)));

      expect(here.readsHere(ImportApp.reminders), isTrue);
      expect(here.readsHere(ImportApp.evernote), isFalse);
      await here.read(const [], app: ImportApp.reminders);

      expect(seen, [
        (ImportStage.reading, 0, 0),
        (ImportStage.reading, 1, 2),
        (ImportStage.reading, 2, 2),
        (ImportStage.preview, 2, 2),
      ]);
      expect(here.plan!.noteTotal, 2);
    });

    test('a refusal is a problem that asks for leave', () async {
      final here = direct(
        _Direct(
          ImportApp.appleNotes,
          fault: const ImportNotAllowed(ImportApp.appleNotes),
        ),
      );
      addTearDown(here.dispose);
      await here.read(const [], app: ImportApp.appleNotes);
      expect(here.problem, ImportProblem.notAllowed);
      expect(here.stage, isNull);
    });

    test('an app that can’t be reached is a problem too', () async {
      final here = direct(
        _Direct(
          ImportApp.appleNotes,
          fault: const ImportUnreachable(ImportApp.appleNotes),
        ),
      );
      addTearDown(here.dispose);
      await here.read(const [], app: ImportApp.appleNotes);
      expect(here.problem, ImportProblem.unreachable);
      expect(here.stage, isNull);
    });
  });
}
