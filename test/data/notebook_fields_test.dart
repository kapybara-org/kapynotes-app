import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/stamped.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'notebook-fields-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

const idA = '0195f0d0-aaaa-4bbb-8ccc-00000000000a';
const idB = '0195f0d0-aaaa-4bbb-8ccc-00000000000b';
const idC = '0195f0d0-aaaa-4bbb-8ccc-00000000000c';

/// A folder's payload as a build from before covers, pins and order wrote
/// it.
Map<String, Object?> oldPayload(String id, String name, {String? parent}) => {
  'id': id,
  'kind': 'folder',
  'name': {'v': name, 'at': 10},
  'parent': {'v': parent, 'at': 10},
  'deleted': {'v': false, 'at': 10},
  'createdAt': 10,
};

/// The same through JSON, as it comes off the wire.
Object? wire(Map<String, Object?> payload) => jsonDecode(jsonEncode(payload));

void main() {
  late _MemoryStore store;
  late DateTime clock;
  late FolderStore folders;

  DateTime tick() => clock = clock.add(const Duration(milliseconds: 1));

  setUp(() {
    store = _MemoryStore();
    clock = DateTime.utc(2026, 12, 26, 9);
    folders = FolderStore(store, now: tick);
  });

  group('the record', () {
    test('a payload with a cover, a pin and an order round-trips through the '
        'reader with every field kept', () {
      final payload = {
        ...oldPayload(idA, 'Work'),
        'look': {
          'at': 20,
          'v': {'colour': 'sage', 'pattern': 'dots'},
        },
        'pinned': {'at': 21, 'v': true},
        'order': {'at': 22, 'v': 3},
        'later': {'kept': 'as it was'},
      };
      final read = FolderRecord.fromPayload(idA, wire(payload))!;
      expect(read.look.at, 20);
      expect(
        NotebookLook.fromJson(read.look.v),
        const NotebookLook('sage', pattern: 'dots'),
      );
      expect(read.pinned, const Stamped(true, 21));
      expect(read.order.v, 3);
      expect(read.order.at, 22);
      expect(wire(read.toPayload()), wire(payload));
    });

    test('an old payload without them reads with no cover, no pin and no '
        'order, and writes none back', () {
      final read = FolderRecord.fromPayload(
        idA,
        wire(oldPayload(idA, 'Work')),
      )!;
      expect(read.look, const Stamped<Map<String, Object?>?>(null, 0));
      expect(read.pinned, const Stamped(false, 0));
      expect(read.order, const Stamped<num?>(null, 0));
      expect(wire(read.toPayload()), wire(oldPayload(idA, 'Work')));

      folders.applyRemoteFolder(read, 10);
      final folder = folders.tree.byId(idA)!;
      expect(folder.look, isNull);
      expect(folder.pinned, isFalse);
      expect(folder.order, isNull);
    });

    test('a cover, pin or order this build can\'t read stays as it was, in '
        'the fields kept for later builds', () {
      final payload = {
        ...oldPayload(idA, 'Work'),
        'look': 'a photo, in a shape from later',
        'pinned': {'at': 21, 'v': 'yes'},
        'order': [1, 2],
      };
      final read = FolderRecord.fromPayload(idA, wire(payload))!;
      expect(read.pinned.v, isFalse);
      expect(read.extra.keys, containsAll(['look', 'pinned', 'order']));
      expect(wire(read.toPayload()), wire(payload));
    });

    test('a look with a colour this build doesn\'t know reads as none, and '
        'one with a later picture keeps its colour', () {
      expect(NotebookLook.fromJson({'colour': 'ultraviolet'}), isNull);
      expect(
        NotebookLook.fromJson({'colour': 'navy', 'photo': 'abc'}),
        const NotebookLook('navy'),
      );
      expect(
        NotebookLook.fromJson({'colour': 'rose', 'kapy': 'standing'}),
        const NotebookLook('rose', kapy: 'standing'),
      );
      expect(const NotebookLook('navy').dark, isTrue);
    });

    test('each field merges on its own, the later stamp winning, the same '
        'whichever side merges', () {
      final base = FolderRecord.fromPayload(
        idA,
        wire(oldPayload(idA, 'Work')),
      )!;
      final mine = base.copyWith(
        look: const Stamped({'colour': 'rose'}, 30),
        pinned: const Stamped(true, 20),
      );
      final theirs = base.copyWith(
        look: const Stamped({'colour': 'sea'}, 25),
        pinned: const Stamped(false, 40),
        order: const Stamped(2, 35),
      );
      for (final merged in [mine.merge(theirs), theirs.merge(mine)]) {
        expect(merged.look.v, {'colour': 'rose'});
        expect(merged.pinned, const Stamped(false, 40));
        expect(merged.order.v, 2);
      }
    });

    test('an older build, keeping them only as unknown fields, keeps the '
        'later edit of each', () {
      // An older build merges fields it doesn't know by their JSON text,
      // the greater winning; stamp first, the later stamp is the greater.
      final earlier = jsonEncode(
        const Stamped({
          'colour': 'slate',
        }, 1766740000000).toJsonStampFirst((v) => v),
      );
      final later = jsonEncode(
        const Stamped({
          'colour': 'moss',
        }, 1766740000001).toJsonStampFirst((v) => v),
      );
      expect(later.compareTo(earlier), greaterThan(0));
      final kept = mergeExtra(
        {'look': jsonDecode(earlier)},
        {'look': jsonDecode(later)},
      );
      expect(jsonEncode(kept['look']), later);
    });
  });

  test('each field goes out stamp first, so an older build keeps the later '
      'edit by its JSON text', () {
    final base = FolderRecord.fromPayload(idA, wire(oldPayload(idA, 'Work')))!;
    final earlier = base.copyWith(
      look: const Stamped({'colour': 'slate'}, 1766740000000),
      pinned: const Stamped(true, 1766740000000),
      order: const Stamped(2, 1766740000000),
    );
    final later = base.copyWith(
      look: const Stamped({'colour': 'moss'}, 1766740000001),
      pinned: const Stamped(false, 1766740000001),
      order: const Stamped(1, 1766740000001),
    );
    final old = wire(earlier.toPayload())! as Map<String, Object?>;
    final now = wire(later.toPayload())! as Map<String, Object?>;
    for (final field in ['look', 'pinned', 'order']) {
      final kept = mergeExtra({field: old[field]}, {field: now[field]});
      expect(jsonEncode(kept[field]), jsonEncode(now[field]), reason: field);
      final back = mergeExtra({field: now[field]}, {field: old[field]});
      expect(jsonEncode(back[field]), jsonEncode(now[field]), reason: field);
    }
  });

  group('the store', () {
    test('a cover set is stamped and read back on the tree', () {
      final work = folders.create('Work')!;
      expect(folders.tree.byId(work.id)!.look, isNull);
      expect(
        folders.setLook(work.id, const NotebookLook('wheat', kapy: 'sleeping')),
        isTrue,
      );
      final payload = folders.owed.single.payload!;
      final look = payload['look']! as Map;
      expect(look.keys.first, 'at', reason: 'stamp first');
      expect(look['at'], greaterThan(work.createdAt));
      expect(look['v'], {'colour': 'wheat', 'kapy': 'sleeping'});
      expect(
        folders.tree.byId(work.id)!.look,
        const NotebookLook('wheat', kapy: 'sleeping'),
      );
      expect(folders.setLook(idC, const NotebookLook('sea')), isFalse);
    });

    test('pins list in the order they were made, and come off', () {
      final work = folders.create('Work')!;
      final home = folders.create('Home')!;
      folders.setPinned(home.id, pinned: true);
      folders.setPinned(work.id, pinned: true);
      expect(folders.tree.pinned.map((f) => f.name), ['Home', 'Work']);
      folders.setPinned(home.id, pinned: false);
      expect(folders.tree.pinned.map((f) => f.name), ['Work']);
      folders.delete(work.id);
      expect(folders.tree.pinned, isEmpty, reason: 'a deleted one is gone');
      folders.restore(work.id);
      expect(folders.tree.pinned.map((f) => f.name), ['Work']);
    });

    test('folders put in place keep it; those never placed follow by name', () {
      final work = folders.create('Work')!;
      final home = folders.create('Home')!;
      final trips = folders.create('Trips')!;
      expect(folders.tree.top.map((f) => f.name), ['Home', 'Trips', 'Work']);
      expect(folders.place(work.id, index: 0), isNull);
      expect(folders.tree.top.map((f) => f.name), ['Work', 'Home', 'Trips']);
      expect(folders.place(home.id, index: 2), isNull);
      expect(folders.tree.top.map((f) => f.name), ['Work', 'Trips', 'Home']);
      folders.create('Aardvark');
      expect(folders.tree.top.map((f) => f.name), [
        'Work',
        'Trips',
        'Home',
        'Aardvark',
      ], reason: 'a new one goes after those put in place');
      expect(folders.place(trips.id, parentId: work.id, index: 0), isNull);
      expect(folders.tree.byId(trips.id)!.parentId, work.id);
      expect(
        folders.place(work.id, parentId: trips.id, index: 0),
        FolderRefusal.intoItself,
      );
    });

    test('the order survives a sync from another device', () {
      final work = folders.create('Work')!;
      final home = folders.create('Home')!;
      folders.place(work.id, index: 0);
      final other = FolderStore(_MemoryStore(), now: tick);
      for (final record in folders.owed) {
        other.applyRemoteFolder(
          FolderRecord.fromPayload(record.key, wire(record.payload!))!,
          record.updatedAt,
        );
      }
      expect(other.tree.top.map((f) => f.id), [work.id, home.id]);

      // A rename made there meanwhile keeps the order made here.
      final renamed = other.tree.byId(home.id)!;
      expect(other.rename(renamed.id, 'House'), isNull);
      for (final record in other.owed) {
        folders.applyRemoteFolder(
          FolderRecord.fromPayload(record.key, wire(record.payload!))!,
          record.updatedAt,
        );
      }
      expect(folders.tree.top.map((f) => f.name), ['Work', 'House']);
    });

    test('a parent\'s count holds the notes in its own notebooks', () async {
      final notes = NotesStore(store, now: tick);
      await notes.load();
      final a = notes.create(body: 'A');
      final b = notes.create(body: 'B');
      final c = notes.create(body: 'C');
      final work = folders.create('Work')!;
      final clients = folders.create('Clients', parentId: work.id)!;
      final acme = folders.create('Acme', parentId: clients.id)!;
      folders.file([a.id], work.id);
      folders.file([b.id], clients.id);
      folders.file([c.id], acme.id);
      final tree = folders.tree;
      expect(tree.countIn(notes.notes, work.id), 3);
      expect(tree.countIn(notes.notes, clients.id), 2);
      expect(tree.countIn(notes.notes, acme.id), 1);
      expect(tree.ordered.map((f) => f.name), ['Work', 'Clients', 'Acme']);
    });
  });
}
