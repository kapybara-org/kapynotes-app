import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/import/import_session.dart';

import 'enex_generator.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'import-speed-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  test('5,000 small notes from an .enex import in under 30 s', () async {
    final temp = await Directory.systemTemp.createTemp('import-speed');
    addTearDown(() => temp.delete(recursive: true));
    final file = writeEnex('${temp.path}/Big.enex', 5000);

    final store = _MemoryStore();
    final notes = NotesStore(store, blobs: BlobStore(directory: temp));
    await notes.load();
    final folders = FolderStore(store);
    final tags = TagStore(store);
    final session = ImportSession(
      notes: notes,
      folders: folders,
      tags: tags,
      limits: () => const ImportLimits(maxFileBytes: 25 << 20),
    );
    addTearDown(session.dispose);

    final watch = Stopwatch()..start();
    await session.read([ImportInput(file.path)]);
    final read = watch.elapsedMilliseconds;
    expect(session.plan!.noteTotal, 5000);
    await session.write();
    final total = watch.elapsedMilliseconds;
    // ignore: avoid_print
    print(
      '5,000 notes: read and plan $read ms, write ${total - read} ms, total $total ms',
    );

    expect(session.result!.notes, 5000);
    expect(notes.notes, hasLength(5000));
    expect(total, lessThan(30000));
  });
}
