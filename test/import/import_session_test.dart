import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/import/import_session.dart';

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
}
