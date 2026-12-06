import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tombstone.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'changed-elsewhere-test.json');

  /// How many times the record of changed notes has been written.
  int markWrites = 0;

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) {
    if (key == 'changedElsewhere.v1') markWrites++;
    data[key] = value;
  }
}

DateTime at(int hour) => DateTime(2026, 9, 9, hour);

Note remote(
  String id, {
  String body = 'Words',
  required DateTime updated,
  String? spaceId,
}) => Note.fromJson({
  'id': id,
  'body': body,
  'createdAt': at(1).millisecondsSinceEpoch,
  'updatedAt': updated.millisecondsSinceEpoch,
  'spaceId': ?spaceId,
})!;

void main() {
  late _MemoryStore store;
  late NotesStore notes;
  late DateTime now;

  setUp(() async {
    store = _MemoryStore();
    now = at(9);
    notes = NotesStore(store, now: () => now);
    await notes.load();
  });

  group('a note changed elsewhere', () {
    test('is marked when a remote edit changes its words', () {
      final note = notes.create(body: 'Mine');
      notes.applyRemote(
        notes: [remote(note.id, body: 'Theirs', updated: at(12))],
      );
      expect(notes.changedElsewhere(note.id), isTrue);
    });

    test('is marked when a note arrives with words in it', () {
      notes.applyRemote(notes: [remote('phone', updated: at(8))]);
      expect(notes.changedElsewhere('phone'), isTrue);
    });

    test('is not marked when a note arrives blank', () {
      notes.applyRemote(
        notes: [remote('phone', body: '', updated: at(8))],
      );
      expect(notes.changedElsewhere('phone'), isFalse);
    });

    test('is not marked when a remote copy changes nothing in it', () {
      final note = notes.create(body: 'Same');
      notes.applyRemote(
        notes: [remote(note.id, body: 'Same', updated: at(12))],
      );
      expect(notes.changedElsewhere(note.id), isFalse);
    });

    test('is marked when a rendered document changes its words', () {
      final note = notes.create(body: 'Mine');
      notes.applyDoc(remote(note.id, body: 'Mine and theirs', updated: at(12)));
      expect(notes.changedElsewhere(note.id), isTrue);
    });

    test('is marked when a shared note arrives through a document', () {
      notes.applyDoc(remote('team', updated: at(8), spaceId: 's1'));
      expect(notes.changedElsewhere('team'), isTrue);
    });

    test('is not marked by the echo of this device\'s own edits', () {
      final note = notes.create();
      notes.updateBody(note.id, 'Typed here');
      final held = notes.byId(note.id)!;

      notes.applyDoc(held.copyWith(updatedAt: at(10)));

      expect(notes.changedElsewhere(note.id), isFalse);
      expect(store.markWrites, 0);
    });

    test('is not marked by a remote copy a newer local edit beats', () {
      final note = notes.create(body: 'Mine');
      now = at(12);
      notes.updateBody(note.id, 'Mine, later');

      notes.applyRemote(
        notes: [remote(note.id, body: 'Old', updated: at(10))],
      );

      expect(notes.byId(note.id)!.body, 'Mine, later');
      expect(notes.changedElsewhere(note.id), isFalse);
    });

    test('is not marked by a copy of a note deleted here since', () {
      final note = notes.create(body: 'Mine');
      notes.delete(note.id);

      notes.applyRemote(
        notes: [remote(note.id, body: 'Old', updated: at(8))],
      );

      expect(notes.byId(note.id), isNull);
      expect(notes.changedElsewhere(note.id), isFalse);
    });

    test('is not marked when it is a shared note this account left', () {
      notes.dismiss(Tombstone(id: 'team', deletedAt: at(8), spaceId: 's1'));

      notes.applyRemote(
        notes: [remote('team', updated: at(10), spaceId: 's1')],
      );
      notes.applyDoc(
        remote('team', body: 'More', updated: at(11), spaceId: 's1'),
      );

      expect(notes.byId('team'), isNull);
      expect(notes.changedElsewhere('team'), isFalse);
    });

    test('is cleared, and written, by markSeen', () async {
      notes.applyRemote(notes: [remote('phone', updated: at(8))]);
      expect(store.markWrites, 1);
      expect(store.data['changedElsewhere.v1'], ['phone']);

      notes.markSeen('phone');

      expect(notes.changedElsewhere('phone'), isFalse);
      expect(store.data['changedElsewhere.v1'], <String>[]);
      expect(store.markWrites, 2);
    });

    test('is told to listeners when marked and when seen', () {
      var heard = 0;
      notes.addListener(() => heard++);

      notes.applyRemote(notes: [remote('phone', updated: at(8))]);
      final afterMark = heard;
      notes.markSeen('phone');

      expect(afterMark, greaterThan(0));
      expect(heard, afterMark + 1);
    });

    test('is left alone, with no write, by markSeen of a note not marked', () {
      var heard = 0;
      final note = notes.create(body: 'Mine');
      notes.addListener(() => heard++);

      notes.markSeen(note.id);
      notes.markSeen('nothing-here');

      expect(heard, 0);
      expect(store.markWrites, 0);
    });

    test('is written once however often it is marked again', () {
      notes.applyRemote(notes: [remote('phone', updated: at(8))]);
      notes.applyRemote(
        notes: [remote('phone', body: 'More', updated: at(9))],
      );
      expect(store.markWrites, 1);
    });

    test('stays marked across a restart, and seen stays seen', () async {
      notes.applyRemote(
        notes: [
          remote('b', updated: at(8)),
          remote('a', updated: at(7)),
        ],
      );
      expect(store.data['changedElsewhere.v1'], ['a', 'b']);

      var reopened = NotesStore(store, now: () => now);
      await reopened.load();
      expect(reopened.changedElsewhere('a'), isTrue);
      expect(reopened.changedElsewhere('b'), isTrue);

      reopened.markSeen('a');
      reopened = NotesStore(store, now: () => now);
      await reopened.load();
      expect(reopened.changedElsewhere('a'), isFalse);
      expect(reopened.changedElsewhere('b'), isTrue);
    });

    test('is cleared when this device writes the note', () {
      final note = notes.create(body: 'Mine');
      notes.applyRemote(
        notes: [remote(note.id, body: 'Theirs', updated: at(12))],
      );
      expect(notes.changedElsewhere(note.id), isTrue);

      now = at(13);
      notes.updateBody(note.id, 'Theirs, and mine');

      expect(notes.changedElsewhere(note.id), isFalse);
      expect(store.data['changedElsewhere.v1'], <String>[]);
    });

    test('is cleared when this device writes it in a bulk change', () {
      notes.applyRemote(notes: [remote('phone', updated: at(8))]);

      now = at(13);
      notes.archiveAll(['phone']);

      expect(notes.changedElsewhere('phone'), isFalse);
    });

    test('is kept when only the sync adopts a key for it', () {
      final note = notes.create(body: 'Mine');
      notes.applyRemote(
        notes: [remote(note.id, body: 'Theirs', updated: at(12))],
      );

      notes.adoptKey(
        note.id,
        contentKey: Uint8List(32),
        contentKeyEpoch: 1,
        contentKeyGeneration: 1,
      );

      expect(notes.changedElsewhere(note.id), isTrue);
    });

    test('is dropped when the note is deleted for good', () {
      notes.applyRemote(notes: [remote('phone', updated: at(8))]);

      notes.delete('phone');

      expect(notes.changedElsewhere('phone'), isFalse);
      expect(store.data['changedElsewhere.v1'], <String>[]);
    });

    test('is dropped on load when the note no longer exists', () async {
      store.data['notes.v2'] = {
        'notes': [
          {
            'id': 'kept',
            'body': 'Words',
            'createdAt': at(1).millisecondsSinceEpoch,
            'updatedAt': at(2).millisecondsSinceEpoch,
          },
        ],
        'tombstones': <Object?>[],
      };
      store.data['changedElsewhere.v1'] = ['gone', 'kept'];

      final reopened = NotesStore(store, now: () => now);
      await reopened.load();

      expect(reopened.changedElsewhere('kept'), isTrue);
      expect(reopened.changedElsewhere('gone'), isFalse);
    });
  });
}
