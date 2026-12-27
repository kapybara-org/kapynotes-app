import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_format.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/import/import_writer.dart';
import 'package:kapy_notes/import/task_lists.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'import-writer-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

final _uuid4 = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
);

ImportedNote _note(
  String key, {
  String text = 'Title\nBody',
  List<String> folder = const [],
  List<String> tags = const [],
  bool pinned = false,
  List<ImportedFilePlace> files = const [],
  List<NoteFormatRange> formats = const [],
}) => ImportedNote(
  key: key,
  content: ImportedContent(text: text, files: files, formats: formats),
  createdAt: DateTime.utc(2024, 3, 1, 9),
  updatedAt: DateTime.utc(2024, 3, 2, 9),
  folder: folder,
  tags: tags,
  pinned: pinned,
);

ImportedFile _file(String name, int size) => ImportedFile(
  name: name,
  mime: 'text/plain',
  size: size,
  read: () async => Uint8List(size),
);

void main() {
  late _MemoryStore store;
  late DateTime clock;
  late Directory temp;
  late NotesStore notes;
  late FolderStore folders;
  late TagStore tags;

  DateTime tick() => clock = clock.add(const Duration(milliseconds: 1));

  setUp(() async {
    store = _MemoryStore();
    clock = DateTime.utc(2026, 12, 2, 9);
    temp = await Directory.systemTemp.createTemp('kapy-import-writer');
    notes = NotesStore(
      store,
      now: tick,
      blobs: BlobStore(directory: temp),
    );
    await notes.load();
    folders = FolderStore(store, now: tick);
    tags = TagStore(store, now: tick);
  });

  tearDown(() => temp.delete(recursive: true));

  ImportPlan plan(ImportRead read, {int? noteLimit, int noteCount = 0}) =>
      ImportPlan.of(
        read,
        notes,
        maxFileBytes: 1000,
        noteLimit: noteLimit,
        noteCount: noteCount,
      );

  Future<ImportResult> write(ImportPlan p, {bool Function()? stopped}) =>
      writeImport(
        p,
        notes: notes,
        folders: folders,
        tags: tags,
        stopped: stopped,
      );

  for (final (room, unfiled) in [(1, 3), (3, 2), (5, 0)]) {
    test('with room for $room more folder records, $unfiled notes wait in '
        'My notes, as the preview said', () async {
      final full = folders.create('Full')!;
      expect(
        folders.file([
          for (var i = 0; i < folderRecordsMax - 1 - room; i++) 'filed-$i',
        ], full.id),
        isNull,
      );
      expect(folders.room, room);

      final p = ImportPlan.of(
        ImportRead(
          app: ImportApp.evernote,
          notes: [
            _note('a'),
            _note('b'),
            _note('c', folder: ['Trips']),
          ],
        ),
        notes,
        maxFileBytes: 1000,
        folders: folders,
      );
      expect(p.unfiled, unfiled);

      final result = await write(p);

      expect(result.made, hasLength(3));
      expect(result.unfiled, unfiled);
      for (final id in result.made) {
        expect(notes.byId(id), isNotNull);
      }
      expect(folders.room, 0);
    });
  }

  test('an imported id is a v4 UUID that stays the same for its key', () {
    final a = notes.importedId('evernote:Work/Plan');
    expect(a, matches(_uuid4));
    expect(notes.importedId('evernote:Work/Plan'), a);
    expect(notes.importedId('evernote:Work/Plan#2'), isNot(a));
  });

  test('another install gives the same key another id', () async {
    final other = NotesStore(_MemoryStore(), now: tick);
    await other.load();
    expect(other.importedId('keep:Wifi'), isNot(notes.importedId('keep:Wifi')));
  });

  test(
    'writes notes into the app folder, with folders, tags and pins',
    () async {
      final read = ImportRead(
        app: ImportApp.evernote,
        notes: [
          _note('a', folder: ['Work', 'Clients'], tags: ['plan', 'Plan']),
          _note('b', pinned: true),
        ],
      );
      final p = plan(read);
      expect(p.noteTotal, 2);
      expect(p.rootFolder, 'From Evernote');
      final result = await write(p);
      expect(result.notes, 2);
      final a = notes.byId(notes.importedId('a'))!;
      expect(a.body, 'Title\nBody');
      expect(a.createdAt, DateTime.utc(2024, 3, 1, 9));
      expect(folders.tree.pathOfNote(a.id).map((f) => f.name), [
        'From Evernote',
        'Work',
        'Clients',
      ]);
      expect(tags.tagsOf(a.id).map((t) => t.name.v), ['plan']);
      final b = notes.importedId('b');
      expect(notes.isPinned(b), isTrue);
      expect(folders.tree.pathOfNote(b).map((f) => f.name), ['From Evernote']);
    },
  );

  test('importing the same thing again makes nothing twice', () async {
    final read = ImportRead(
      app: ImportApp.keep,
      notes: [_note('k1'), _note('k2')],
    );
    await write(plan(read));
    final again = plan(read);
    expect(again.nothingNew, isTrue);
    expect(again.count(ImportFate.alreadyHere), 2);
    final before = notes.notes.length;
    await write(again);
    expect(notes.notes.length, before);
    expect(
      folders.tree.folders.where((f) => f.name == 'From Google Keep'),
      hasLength(1),
    );
  });

  test('a list 1.35 brought as notes for its days alone is not brought '
      'again as one note', () async {
    // 1.35 put a list's dated tasks in a note for each day, keyed
    // "<list key>:day:<yyyy-mm-dd>", and made no note for the list when
    // every task had a date.
    await write(
      plan(
        ImportRead(
          app: ImportApp.todoist,
          notes: [
            _note(
              'todoist:55:day:2026-12-05',
              text: 'Work · Fri 5 Dec\n☐ Report',
              folder: ['Work'],
            ),
          ],
        ),
      ),
    );
    final now = DateTime(2026, 12, 1, 12);
    final again = plan(
      ImportRead(
        app: ImportApp.todoist,
        notes: [
          taskListNote(
            key: 'todoist:55',
            list: 'Work',
            folder: ['Work'],
            tasks: [ImportedTask(text: 'Report', due: DateTime(2026, 12, 5))],
            createdAt: now,
            updatedAt: now,
            now: now,
          ),
        ],
      ),
    );
    expect(again.count(ImportFate.fresh), 0, reason: 'Report is here already');
  });

  group('a list whose day notes 1.35 brought', () {
    final now = DateTime(2026, 12, 1, 12);
    ImportedNote list() => taskListNote(
      key: 'todoist:55',
      list: 'Work',
      folder: ['Work'],
      tasks: [
        ImportedTask(text: 'Report', due: DateTime(2026, 12, 5)),
        const ImportedTask(text: 'Notes for it', depth: 1),
      ],
      createdAt: now,
      updatedAt: now,
      now: now,
    );

    Future<String> dayNote() async {
      final result = await write(
        plan(
          ImportRead(
            app: ImportApp.todoist,
            notes: [
              _note('todoist:55:day:2026-12-05', folder: ['Work']),
            ],
          ),
        ),
      );
      return result.made.single;
    }

    test('names those day notes as its former keys', () {
      expect(list().formerKeys, ['todoist:55:day:2026-12-05']);
    });

    test('deleted for good since, it stays deleted', () async {
      notes.delete(await dayNote());
      expect(
        plan(
          ImportRead(app: ImportApp.todoist, notes: [list()]),
        ).count(ImportFate.deletedSince),
        1,
      );
    });

    test('only in Recently deleted, it comes in as one note', () async {
      notes.trashAll([await dayNote()]);
      expect(
        plan(
          ImportRead(app: ImportApp.todoist, notes: [list()]),
        ).count(ImportFate.fresh),
        1,
      );
    });
  });

  test('a second import with one new note adds only that note', () async {
    await write(plan(ImportRead(app: ImportApp.keep, notes: [_note('k1')])));
    final p = plan(
      ImportRead(app: ImportApp.keep, notes: [_note('k1'), _note('k2')]),
    );
    expect(p.count(ImportFate.fresh), 1);
    expect(p.count(ImportFate.alreadyHere), 1);
  });

  test('two items with the same key are planned once', () {
    final p = plan(
      ImportRead(app: ImportApp.todoist, notes: [_note('t'), _note('t')]),
    );
    expect(p.entries, hasLength(1));
  });

  test(
    'undo moves the notes to Recently deleted and removes what it made',
    () async {
      final read = ImportRead(
        app: ImportApp.evernote,
        notes: [
          _note('a', folder: ['Work'], tags: ['plan'], pinned: true),
        ],
      );
      final result = await write(plan(read));
      final id = notes.importedId('a');
      undoImport(result, notes: notes, folders: folders, tags: tags);
      expect(notes.byId(id)!.isTrashed, isTrue);
      expect(notes.isPinned(id), isFalse);
      expect(folders.tree.folders, isEmpty);
      expect(tags.tags, isEmpty);

      final back = plan(read);
      expect(back.count(ImportFate.putBack), 1);
      final again = await write(back);
      expect(again.putBack, [id]);
      expect(notes.byId(id)!.isTrashed, isFalse);
    },
  );

  test('a folder or tag that was already there survives undo', () async {
    final mine = folders.create('From Evernote')!;
    final tag = tags.create('plan')!;
    final result = await write(
      plan(
        ImportRead(
          app: ImportApp.evernote,
          notes: [
            _note('a', tags: ['Plan']),
          ],
        ),
      ),
    );
    expect(result.rootFolderId, mine.id);
    undoImport(result, notes: notes, folders: folders, tags: tags);
    expect(folders.tree.folders.where((f) => f.id == mine.id), hasLength(1));
    expect(tags.tags.map((t) => t.id), [tag.id]);
  });

  test(
    'a note limit makes the overflow read-only and keeps pins out',
    () async {
      final p = plan(
        ImportRead(
          app: ImportApp.evernote,
          notes: [_note('a', pinned: true), _note('b'), _note('c')],
        ),
        noteLimit: 10,
        noteCount: 9,
      );
      expect(p.readOnly, 2);
      expect(p.pinsCarry, isFalse);
      final result = await write(p);
      expect(result.pinned, isEmpty);
      expect(notes.isPinned(notes.importedId('a')), isFalse);
      expect(
        plan(ImportRead(app: ImportApp.evernote, notes: [_note('z')])).readOnly,
        0,
      );
    },
  );

  test('a file over the size limit is left out and its mark removed', () async {
    const mark = '\uFFFC';
    final text = 'T\n$mark big $mark small';
    final big = text.indexOf(mark);
    final small = text.lastIndexOf(mark);
    final p = plan(
      ImportRead(
        app: ImportApp.evernote,
        notes: [
          _note(
            'f',
            text: text,
            files: [
              ImportedFilePlace(big, _file('big.txt', 5000)),
              ImportedFilePlace(small, _file('small.txt', 10)),
            ],
            formats: [
              NoteFormatRange(
                start: small + 1,
                end: text.length,
                format: NoteFormat.bold,
              ),
            ],
          ),
        ],
      ),
    );
    expect(p.tooBig, ['big.txt']);
    expect(p.fileTotal, 1);
    final result = await write(p);
    expect(result.tooBig, ['big.txt']);
    final note = notes.byId(notes.importedId('f'))!;
    expect(note.body, 'T\n big $mark small');
    expect(note.attachments.single.offset, note.body.indexOf(mark));
    expect(note.formats.single.start, note.body.indexOf(mark) + 1);
    expect(note.formats.single.end, note.body.length);
  });

  test(
    'a file that cannot be read is left out, and the note still comes',
    () async {
      const mark = '\uFFFC';
      final p = plan(
        ImportRead(
          app: ImportApp.evernote,
          notes: [
            _note(
              'g',
              text: 'T\n$mark',
              files: [
                ImportedFilePlace(
                  2,
                  ImportedFile(
                    name: 'gone.txt',
                    mime: 'text/plain',
                    size: 4,
                    read: () async => throw const FileSystemException('gone'),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
      await write(p);
      final note = notes.byId(notes.importedId('g'))!;
      expect(note.body, 'T\n');
      expect(note.attachments, isEmpty);
    },
  );

  test('stopping keeps what was written, and undo takes it back', () async {
    var asked = 0;
    final result = await write(
      plan(
        ImportRead(
          app: ImportApp.evernote,
          notes: [for (var i = 0; i < 5; i++) _note('n$i')],
        ),
      ),
      stopped: () => ++asked > 2,
    );
    expect(result.stopped, isTrue);
    expect(result.made, hasLength(2));
    expect(notes.byId(notes.importedId('n1')), isNotNull);
    expect(notes.byId(notes.importedId('n2')), isNull);
    undoImport(result, notes: notes, folders: folders, tags: tags);
    expect(notes.byId(notes.importedId('n0'))!.isTrashed, isTrue);
  });

  test('other apps land in a folder named after a chosen folder', () {
    ImportPlan of(List<String> names) => plan(
      ImportRead(app: ImportApp.other, notes: const [], inputNames: names),
    );
    expect(of(['Obsidian vault']).rootFolder, 'From Obsidian vault');
    expect(of(['a.md']).rootFolder, 'Imported');
    expect(of(['one', 'two']).rootFolder, 'Imported');
  });
}
