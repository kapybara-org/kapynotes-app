import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/clean_copies.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/note_format.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/voice_prefs.dart';
import 'package:kapy_notes/ui/notes_grouping.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'notes-store-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// The note array inside the `notes.v2` record.
List<Object?> storedNotes(LocalStore store) =>
    (store.data['notes.v2'] as Map<String, Object?>)['notes'] as List<Object?>;

void main() {
  test('sorts persisted notes by most recent update on load', () async {
    final store = _MemoryStore();
    store.data['notes.v1'] = [
      {
        'id': 'oldest',
        'body': 'Oldest',
        'createdAt': DateTime.utc(2026, 8, 1).millisecondsSinceEpoch,
        'updatedAt': DateTime.utc(2026, 8, 2).millisecondsSinceEpoch,
      },
      {
        'id': 'latest',
        'body': 'Latest',
        'createdAt': DateTime.utc(2026, 8, 2).millisecondsSinceEpoch,
        'updatedAt': DateTime.utc(2026, 9, 2).millisecondsSinceEpoch,
      },
      {
        'id': 'middle',
        'body': 'Middle',
        'createdAt': DateTime.utc(2026, 8, 3).millisecondsSinceEpoch,
        'updatedAt': DateTime.utc(2026, 9, 1).millisecondsSinceEpoch,
      },
    ];
    final notes = NotesStore(store);

    await notes.load();

    expect(notes.notes.map((note) => note.id), ['latest', 'middle', 'oldest']);
    expect(notes.lastEditedNote?.id, 'latest');
  });

  test('moves an edited note to the top and persists that order', () async {
    var now = DateTime.utc(2026, 9, 1, 8);
    final store = _MemoryStore();
    final notes = NotesStore(store, now: () => now);
    await notes.load();

    final first = notes.create(body: 'First note');
    now = DateTime.utc(2026, 9, 1, 9);
    final second = notes.create(body: 'Second note');
    expect(notes.notes.map((note) => note.id), [second.id, first.id]);

    now = DateTime.utc(2026, 9, 2, 10, 15);
    notes.updateBody(first.id, 'First note\nChanged');

    expect(notes.notes.map((note) => note.id), [first.id, second.id]);
    expect(notes.notes.first.updatedAt, now);
    expect(notes.search('note').map((note) => note.id), [first.id, second.id]);
    final stored = storedNotes(store);
    expect(stored.map((entry) => (entry as Map<String, Object?>)['id']), [
      first.id,
      second.id,
    ]);
  });

  test(
    'pins notes above recency without turning pinning into an edit',
    () async {
      var now = DateTime.utc(2026, 9, 1, 8);
      final storage = _MemoryStore();
      final notes = NotesStore(storage, now: () => now);
      await notes.load();
      final older = notes.create(body: 'Reference');
      now = DateTime.utc(2026, 9, 1, 9);
      final newer = notes.create(body: 'Today');
      final olderUpdatedAt = older.updatedAt;

      expect(notes.togglePinned(older.id), isTrue);
      expect(notes.notes.map((note) => note.id), [newer.id, older.id]);
      expect(notes.search('').map((note) => note.id), [older.id, newer.id]);
      expect(notes.byId(older.id)!.updatedAt, olderUpdatedAt);
      expect(notes.isPinned(older.id), isTrue);

      final restored = NotesStore(storage);
      await restored.load();
      expect(restored.isPinned(older.id), isTrue);
      expect(restored.search('').first.id, older.id);

      expect(restored.togglePinned(older.id), isFalse);
      expect(restored.pinnedNoteIds, isEmpty);
      expect(restored.search('').map((note) => note.id), [newer.id, older.id]);
    },
  );

  test('deleting a pinned note clears its organization state', () async {
    final storage = _MemoryStore();
    final notes = NotesStore(storage);
    await notes.load();
    final note = notes.create(body: 'Temporary');
    notes.togglePinned(note.id);

    notes.delete(note.id);

    expect(notes.pinnedNoteIds, isEmpty);
    expect(storage.data['pinnedNoteIds.v1'], isEmpty);
  });

  test("hides a note's calculations on this device alone, through a restart, "
      'without touching the note (KAP-601)', () async {
    final storage = _MemoryStore();
    final notes = NotesStore(storage);
    await notes.load();
    final budget = notes.create(body: 'Budget\nrent 1200\ntotal');
    final other = notes.create(body: 'Other\n2 + 2');
    final updatedAt = budget.updatedAt;
    expect(notes.calculationsHidden(budget.id), isFalse);

    notes.setCalculationsHidden(budget.id, hidden: true);

    expect(notes.calculationsHidden(budget.id), isTrue);
    expect(notes.calculationsHidden(other.id), isFalse);
    expect(notes.byId(budget.id)!.updatedAt, updatedAt);
    expect(notes.byId(budget.id)!.body, 'Budget\nrent 1200\ntotal');

    final restored = NotesStore(storage);
    await restored.load();
    expect(restored.calculationsHidden(budget.id), isTrue);
    expect(restored.calculationsHidden(other.id), isFalse);

    restored.setCalculationsHidden(budget.id, hidden: false);
    expect(restored.calculationsHidden(budget.id), isFalse);
    expect(storage.data['calculationsHiddenNoteIds.v1'], isEmpty);
  });

  test('deleting a note forgets its hidden calculations', () async {
    final storage = _MemoryStore();
    final notes = NotesStore(storage);
    await notes.load();
    final note = notes.create(body: 'Temporary\n2 + 2');
    notes.setCalculationsHidden(note.id, hidden: true);

    notes.delete(note.id);

    expect(notes.calculationsHidden(note.id), isFalse);
    expect(storage.data['calculationsHiddenNoteIds.v1'], isEmpty);
  });

  test('deleting many notes is one change with a tombstone each', () async {
    final storage = _MemoryStore();
    final notes = NotesStore(storage);
    await notes.load();
    final first = notes.create(body: 'One');
    final second = notes.create(body: 'Two');
    final kept = notes.create(body: 'Three');
    var rebuilds = 0;
    notes.addListener(() => rebuilds++);

    // An id that is not there is not an error: a list picked in the UI can
    // have lost a note to a sync between the pick and the press.
    final deleted = notes.deleteAll([first.id, second.id, 'never-existed']);

    expect(deleted, 2);
    expect(notes.notes.map((note) => note.id), [kept.id]);
    expect(
      notes.tombstones.map((stone) => stone.id),
      unorderedEquals([first.id, second.id]),
    );
    // One save and one rebuild, not one per note.
    expect(rebuilds, 1);
  });

  test('deleting nothing writes nothing', () async {
    final storage = _MemoryStore();
    final notes = NotesStore(storage);
    await notes.load();
    notes.create(body: 'One');
    var rebuilds = 0;
    notes.addListener(() => rebuilds++);

    expect(notes.deleteAll(const []), 0);
    expect(notes.deleteAll(['gone-already']), 0);
    expect(rebuilds, 0);
    expect(notes.tombstones, isEmpty);
  });

  test('archives a note without deleting it and restores it later', () async {
    var now = DateTime.utc(2026, 9, 4, 8);
    final store = _MemoryStore();
    final notes = NotesStore(store, now: () => now);
    await notes.load();
    final kept = notes.create(body: 'Keep me');
    final archived = notes.create(body: 'Bring me back');

    now = DateTime.utc(2026, 9, 4, 9);
    notes.archive(archived.id);

    expect(notes.notes.map((note) => note.id), [kept.id]);
    expect(notes.archivedNotes.single.id, archived.id);
    expect(notes.allNotes, hasLength(2));
    expect(notes.byId(archived.id)?.archivedAt, now);
    expect(notes.search('bring'), isEmpty);
    expect(notes.searchArchived('bring').single.id, archived.id);
    expect(notes.tombstones, isEmpty, reason: 'archive is not a deletion');

    now = DateTime.utc(2026, 9, 4, 10);
    notes.restore(archived.id);

    expect(notes.archivedNotes, isEmpty);
    expect(notes.notes.first.id, archived.id);
    expect(notes.byId(archived.id)?.archivedAt, isNull);
  });

  test('many notes archive, restore, hide, unhide and pin as one change '
      'each, newest first in the order they were in', () async {
    var now = DateTime.utc(2026, 9, 4, 8);
    final store = _MemoryStore();
    final notes = NotesStore(store, now: () => now);
    await notes.load();
    final a = notes.create(body: 'A');
    final b = notes.create(body: 'B');
    final c = notes.create(body: 'C');
    final shared = notes.create(
      body: 'Shared',
      spaceId: 'team-1',
      contentKey: Uint8List(32),
    );
    var changes = 0;
    notes.addListener(() => changes++);

    now = DateTime.utc(2026, 9, 4, 9);
    notes.archiveAll([a.id, c.id, 'gone']);
    expect(changes, 1);
    expect(notes.archivedNotes.map((note) => note.id), [c.id, a.id]);
    expect(notes.byId(a.id)?.archivedAt, now);
    expect(notes.notes.map((note) => note.id), [shared.id, b.id]);
    expect(notes.tombstones, isEmpty);

    notes.restoreAll([a.id, c.id, b.id]);
    expect(changes, 2);
    expect(notes.archivedNotes, isEmpty);
    expect(notes.notes.map((note) => note.id), [c.id, a.id, shared.id, b.id]);

    // The shared one is refused, as one at a time it always was.
    notes.hideAll([shared.id, b.id, a.id]);
    expect(changes, 3);
    expect(notes.hiddenNotes.map((note) => note.id), [a.id, b.id]);
    notes.unhideAll([a.id, b.id]);
    expect(notes.hiddenNotes, isEmpty);

    expect(notes.pinAll([a.id, b.id, shared.id], pinned: true), 3);
    expect(notes.pinAll([a.id, b.id], pinned: true), 0);
    expect(notes.pinAll([a.id, c.id], pinned: false), 1);
    expect(notes.isPinned(a.id), isFalse);
    expect(notes.isPinned(b.id), isTrue);

    final before = changes;
    notes.archiveAll(const []);
    notes.unhideAll([a.id]);
    expect(changes, before, reason: 'nothing to change is no change');
  });

  test('archive state survives a restart', () async {
    final store = _MemoryStore();
    final notes = NotesStore(store, now: () => DateTime.utc(2026, 9, 4));
    await notes.load();
    final note = notes.create(body: 'Stored safely');
    notes.archive(note.id);

    final restored = NotesStore(store);
    await restored.load();

    expect(restored.notes, isEmpty);
    expect(restored.archivedNotes.single.id, note.id);
  });

  test(
    'hidden notes leave every ordinary view and survive a restart',
    () async {
      var now = DateTime.utc(2026, 9, 5, 8);
      final storage = _MemoryStore();
      final notes = NotesStore(storage, now: () => now);
      await notes.load();
      final visible = notes.create(body: 'Keep visible');
      final secret = notes.create(body: 'Private thought');

      now = DateTime.utc(2026, 9, 5, 9);
      notes.hide(secret.id);

      expect(notes.notes.map((note) => note.id), [visible.id]);
      expect(notes.archivedNotes, isEmpty);
      expect(notes.hiddenNotes.single.id, secret.id);
      expect(notes.search('private'), isEmpty);
      expect(notes.searchArchived('private'), isEmpty);
      expect(notes.searchHidden('private').single.id, secret.id);
      expect(notes.byId(secret.id)?.hiddenAt, now);
      expect(notes.tombstones, isEmpty, reason: 'hiding is not deletion');

      final restored = NotesStore(storage);
      await restored.load();
      expect(restored.hiddenNotes.single.id, secret.id);
      expect(restored.notes.single.id, visible.id);

      restored.unhide(secret.id);
      expect(restored.hiddenNotes, isEmpty);
      expect(restored.notes.first.id, secret.id);
      expect(restored.byId(secret.id)?.hiddenAt, isNull);
    },
  );

  test('hiding and unhiding a note keeps its day and its place', () async {
    var now = DateTime.utc(2026, 9, 1, 8);
    final storage = _MemoryStore();
    final notes = NotesStore(storage, now: () => now);
    await notes.load();
    final old = notes.create(body: 'Written first');
    now = DateTime.utc(2026, 9, 2, 8);
    final middle = notes.create(body: 'Written second');
    now = DateTime.utc(2026, 9, 3, 8);
    final latest = notes.create(body: 'Written third');
    final written = old.updatedAt;

    now = DateTime.utc(2026, 9, 10, 8);
    notes.hide(old.id);
    expect(notes.hiddenNotes.single.id, old.id);
    expect(notes.byId(old.id)!.hiddenAt, now);
    expect(noteDay(notes.byId(old.id)!, (at) => at), DateTime(2026, 9, 1));

    now = DateTime.utc(2026, 9, 11, 8);
    notes.unhide(old.id);
    final back = notes.byId(old.id)!;
    expect(back.hiddenAt, isNull);
    expect(noteDay(back, (at) => at), DateTime(2026, 9, 1));
    expect(
      back.updatedAt.difference(written).inSeconds,
      0,
      reason: 'only a millisecond may separate it from the time it was written',
    );
    expect(notes.notes.map((note) => note.id), [latest.id, middle.id, old.id]);

    final restored = NotesStore(storage);
    await restored.load();
    expect(restored.notes.map((note) => note.id), [
      latest.id,
      middle.id,
      old.id,
    ]);
  });

  test(
    'a hidden or unhidden note is still sent, and wins on the server',
    () async {
      var now = DateTime.utc(2026, 9, 1, 8);
      final notes = NotesStore(_MemoryStore(), now: () => now);
      await notes.load();
      final note = notes.create(body: 'Private thought');
      notes.markSynced(notes: [notes.byId(note.id)!]);
      expect(notes.dirtyNotes, isEmpty);
      final confirmed = notes.byId(note.id)!.updatedAt;

      now = DateTime.utc(2026, 9, 10, 8);
      notes.hide(note.id);
      var hidden = notes.byId(note.id)!;
      expect(notes.dirtyNotes.map((n) => n.id), [note.id]);
      expect(hidden.updatedAt.isAfter(confirmed), isTrue);

      notes.markSynced(notes: [hidden]);
      now = DateTime.utc(2026, 9, 11, 8);
      notes.unhide(note.id);
      final shown = notes.byId(note.id)!;
      expect(notes.dirtyNotes.map((n) => n.id), [note.id]);
      expect(shown.updatedAt.isAfter(hidden.updatedAt), isTrue);
      expect(shown.updatedAt.difference(confirmed).inSeconds, 0);
    },
  );

  test(
    'hiding a note with a change not yet sent keeps that change\'s time',
    () async {
      var now = DateTime.utc(2026, 9, 1, 8);
      final notes = NotesStore(_MemoryStore(), now: () => now);
      await notes.load();
      final note = notes.create(body: 'Draft');
      notes.markSynced(notes: [notes.byId(note.id)!]);
      now = DateTime.utc(2026, 9, 2, 8);
      notes.updateBody(note.id, 'Draft, edited');
      final edited = notes.byId(note.id)!.updatedAt;

      now = DateTime.utc(2026, 9, 10, 8);
      notes.hide(note.id);

      expect(notes.byId(note.id)!.updatedAt, edited);
      expect(notes.dirtyNotes.map((n) => n.id), [note.id]);
    },
  );

  test('a note hidden or shown on another device keeps its day and its '
      'place here, and an edit that comes with it still moves it', () async {
    var now = DateTime.utc(2026, 9, 1, 8);
    final notes = NotesStore(_MemoryStore(), now: () => now);
    await notes.load();
    final old = notes.create(body: 'Written first');
    now = DateTime.utc(2026, 9, 2, 8);
    final middle = notes.create(body: 'Written second');
    now = DateTime.utc(2026, 9, 3, 8);
    final latest = notes.create(body: 'Written third');
    notes.markSynced(notes: notes.notes);
    final written = notes.byId(old.id)!.updatedAt;
    Note arrived(DateTime at, {DateTime? hiddenAt, String? body}) => notes
        .byId(old.id)!
        .copyWith(hiddenAt: hiddenAt, body: body, updatedAt: at)
        .markSynced(at);

    final hiddenAt = DateTime.utc(2026, 9, 10, 8);
    notes.applyDoc(arrived(hiddenAt, hiddenAt: hiddenAt));
    expect(notes.hiddenNotes.single.id, old.id);
    expect(notes.byId(old.id)!.updatedAt, written);
    expect(notes.byId(old.id)!.isDirty, isFalse);

    notes.applyDoc(arrived(DateTime.utc(2026, 9, 11, 8)));
    expect(notes.byId(old.id)!.hiddenAt, isNull);
    expect(notes.byId(old.id)!.updatedAt, written);
    expect(notes.notes.map((note) => note.id), [latest.id, middle.id, old.id]);

    final edited = DateTime.utc(2026, 9, 12, 8);
    notes.applyDoc(arrived(edited, hiddenAt: edited, body: 'Rewritten'));
    expect(notes.byId(old.id)!.updatedAt, edited);
    expect(notes.byId(old.id)!.body, 'Rewritten');
  });

  test('shared and archived notes cannot be hidden', () async {
    final storage = _MemoryStore();
    final notes = NotesStore(storage);
    await notes.load();
    final archived = notes.create(body: 'Already archived');
    final shared = notes.create(
      body: 'Shared',
      spaceId: 'team-1',
      contentKey: Uint8List(32),
    );
    notes.archive(archived.id);

    notes.hide(archived.id);
    notes.hide(shared.id);
    final hidden = notes.create(body: 'Private');
    notes.hide(hidden.id);

    expect(
      notes.moveToSpace(
        hidden.id,
        spaceId: 'team-1',
        contentKey: Uint8List(32),
      ),
      isNull,
    );
    expect(notes.hiddenNotes.single.id, hidden.id);
    expect(notes.archivedNotes.single.id, archived.id);
    expect(notes.notes.single.id, shared.id);

    final requestedHiddenShared = notes.create(
      body: 'Shared directly',
      spaceId: 'team-1',
      contentKey: Uint8List(32),
      hidden: true,
    );
    expect(requestedHiddenShared.isHidden, isFalse);
  });

  test('persists text formatting and restores it with the note', () async {
    final store = _MemoryStore();
    final notes = NotesStore(store);
    await notes.load();
    final note = notes.create(body: 'Formatting demo\nBold and italic');
    const formats = [
      NoteFormatRange(start: 0, end: 15, format: NoteFormat.heading),
      NoteFormatRange(start: 16, end: 20, format: NoteFormat.bold),
      NoteFormatRange(start: 25, end: 31, format: NoteFormat.italic),
    ];

    notes.updateDocument(note.id, note.body, formats);

    final json = storedNotes(store).single as Map<String, Object?>;
    expect(json['formats'], isNotNull);

    final restored = NotesStore(store);
    await restored.load();
    expect(restored.notes.single.formats, formats);
  });

  group('a shared space that ends', () {
    late DateTime now;
    late NotesStore notes;

    /// Three notes written on one day and two on earlier days, out of order,
    /// with two of them since moved into a shared space.
    Future<List<String>> seeded() async {
      notes = NotesStore(_MemoryStore(), now: () => now);
      await notes.load();
      final ids = <String, String>{};
      for (final (name, day, hour) in [
        ('noon', 9, 12),
        ('last week', 2, 8),
        ('morning', 9, 9),
        ('yesterday', 8, 20),
        ('evening', 9, 18),
      ]) {
        now = DateTime.utc(2026, 9, day, hour);
        ids[name] = notes.create(body: name).id;
      }
      final shared = [ids['last week']!, ids['morning']!];
      for (final (index, id) in shared.indexed) {
        now = DateTime.utc(2026, 9, 9, 19, index);
        notes.moveToSpace(id, spaceId: 'space-1', contentKey: Uint8List(32));
      }
      now = DateTime.utc(2026, 9, 9, 20);
      notes.create(body: 'later');
      now = DateTime.utc(2026, 9, 9, 21);
      return shared;
    }

    List<String> shown() => [for (final note in notes.notes) note.body];

    test('puts the notes it keeps first, as their new time says', () async {
      await seeded();

      notes.forgetSpace('space-1');

      expect(shown(), [
        'morning',
        'last week',
        'later',
        'evening',
        'noon',
        'yesterday',
      ]);
    });

    test(
      'puts the notes it brings home first, as their new time says',
      () async {
        final shared = await seeded();

        notes.bringHome(shared, at: now);

        expect(shown(), [
          'morning',
          'last week',
          'later',
          'evening',
          'noon',
          'yesterday',
        ]);
      },
    );

    test(
      'puts a note marked to go up again first, as its new time says',
      () async {
        await seeded();
        final noon = notes.notes.singleWhere((note) => note.body == 'noon');

        notes.touch(noon.id);

        expect(shown(), [
          'noon',
          'later',
          'morning',
          'last week',
          'evening',
          'yesterday',
        ]);
      },
    );
  });

  group('updateAttachment', () {
    const anchor = NoteAttachmentRef.placeholder;

    NoteImageRef picture({String? attachmentId}) => NoteImageRef(
      offset: 0,
      hash: 'pic',
      key: Uint8List(32),
      mime: 'image/png',
      width: 4,
      height: 3,
      bytes: 12,
      attachmentId: attachmentId,
    );

    Future<NotesStore> seeded() async {
      final store = NotesStore(_MemoryStore());
      await store.load();
      final note = store.create();
      store.updateDocument(note.id, '$anchor Notes', const [], [picture()]);
      return store;
    }

    test('learning a server id is not an edit', () async {
      final store = await seeded();
      final first = store.notes.single.id;
      final second = store.create().id;
      final before = store.byId(first)!.updatedAt;

      final ok = store.updateAttachment(
        first,
        'pic',
        (ref) => ref.copyWith(attachmentId: 'server-1'),
      );

      expect(ok, isTrue);
      expect(store.byId(first)!.attachments.single.attachmentId, 'server-1');
      expect(store.byId(first)!.updatedAt, before);
      expect([for (final note in store.notes) note.id], [second, first]);
    });

    test('a transcript is an edit, and moves its note to the top', () async {
      final store = await seeded();
      final first = store.notes.single.id;
      final second = store.create().id;
      final before = store.byId(first)!.updatedAt;

      final ok = store.updateAttachment(
        first,
        'pic',
        (ref) => ref.copyWith(attachmentId: 'server-1'),
        touch: true,
      );

      expect(ok, isTrue);
      expect(store.byId(first)!.updatedAt.isAfter(before), isTrue);
      expect([for (final note in store.notes) note.id], [first, second]);
    });

    test('a write racing an edit keeps both', () async {
      final store = await seeded();
      final id = store.notes.single.id;

      // The user types while an upload is in flight.
      store.updateDocument(id, '$anchor Notes, edited', const [], [picture()]);
      // ...and the upload lands afterwards, holding a stale snapshot.
      store.updateAttachment(
        id,
        'pic',
        (ref) => ref.copyWith(attachmentId: 'server-1'),
      );

      expect(store.byId(id)!.body, '$anchor Notes, edited');
      expect(store.byId(id)!.attachments.single.attachmentId, 'server-1');
    });

    test('a note or a hash that is gone is not an error', () async {
      final store = await seeded();
      final id = store.notes.single.id;
      NoteAttachmentRef keep(NoteAttachmentRef ref) => ref;

      expect(store.updateAttachment('no-such-note', 'pic', keep), isFalse);
      expect(store.updateAttachment(id, 'no-such-hash', keep), isFalse);
    });
  });

  group('title', () {
    test('a line holding only an attachment is not the title', () {
      const anchor = NoteAttachmentRef.placeholder;
      final store = NotesStore(_MemoryStore());
      final note = store.create();
      store.updateDocument(note.id, '$anchor\nGroceries', const [], const []);
      expect(store.byId(note.id)!.title, 'Groceries');
    });

    test('a note that opens with code is named above its fence, with an '
        'empty line between, and its code stays as it was (KAP-1030)', () {
      final store = NotesStore(_MemoryStore());
      const code = '```sh\nflutter run\n```';
      final note = store.create(body: code);
      expect(store.byId(note.id)!.title, 'flutter run');
      expect(store.retitle(note.id, 'Run it'), isTrue);
      expect(store.byId(note.id)!.body, 'Run it\n\n$code');
      expect(store.byId(note.id)!.title, 'Run it');
      // Named again, it is the name that changes.
      expect(store.retitle(note.id, 'Run the app'), isTrue);
      expect(store.byId(note.id)!.body, 'Run the app\n\n$code');

      expect(store.untitleAboveFence(note.id, 'Run it'), isFalse);
      expect(store.untitleAboveFence(note.id, 'Run the app'), isTrue);
      expect(store.byId(note.id)!.body, code);
      // Only a name over a fence comes out that way.
      final plain = store.create(body: 'Plan\n\nwords');
      expect(store.untitleAboveFence(plain.id, 'Plan'), isFalse);
    });
  });
  group('a delete held for Undo', () {
    test(
      'takes notes out of every list and search, and writes nothing',
      () async {
        final storage = _MemoryStore();
        final notes = NotesStore(storage);
        await notes.load();
        final kept = notes.create(body: 'Kept');
        final pinned = notes.create(body: 'Groceries\nMilk');
        notes.togglePinned(pinned.id);
        final archived = notes.create(body: 'Old trip');
        notes.archive(archived.id);
        final hidden = notes.create(body: 'Diary');
        notes.hide(hidden.id);
        final held = [pinned.id, archived.id, hidden.id];
        final before = {for (final id in held) id: notes.byId(id)};
        final written = jsonEncode(storage.data);
        var rebuilds = 0;
        notes.addListener(() => rebuilds++);

        notes.holdDelete(held);

        expect(notes.notes.map((note) => note.id), [kept.id]);
        expect(notes.archivedNotes, isEmpty);
        expect(notes.hiddenNotes, isEmpty);
        expect(notes.search('Groceries'), isEmpty);
        expect(notes.searchArchived('trip'), isEmpty);
        expect(notes.searchHidden('Diary'), isEmpty);
        expect(held.every(notes.isDeleting), isTrue);
        expect(notes.isDeleting(kept.id), isFalse);
        // Every note is still whole, for sync and for Undo.
        for (final id in held) {
          expect(notes.byId(id), same(before[id]));
        }
        expect(notes.allNotes, hasLength(4));
        expect(notes.isPinned(pinned.id), isTrue);
        expect(notes.tombstones, isEmpty);
        expect(jsonEncode(storage.data), written);
        expect(rebuilds, 1);
      },
    );

    test('Undo puts each note back in its place, the very same note', () async {
      final storage = _MemoryStore();
      final notes = NotesStore(storage);
      await notes.load();
      for (final body in ['One', 'Two', 'Three', 'Four']) {
        notes.create(body: body);
      }
      final listed = [...notes.notes];
      final middle = [listed[1].id, listed[2].id];
      notes.holdDelete(middle);
      expect(notes.notes, [listed.first, listed.last]);

      notes.undoDelete(middle);

      expect(notes.notes, orderedEquals(listed));
      for (var i = 0; i < listed.length; i++) {
        expect(notes.notes[i], same(listed[i]));
      }
      expect(middle.any(notes.isDeleting), isFalse);
      expect(notes.tombstones, isEmpty);
    });

    test('deleteAll takes a held note for good', () async {
      final notes = NotesStore(_MemoryStore());
      await notes.load();
      final note = notes.create(body: 'Doomed');
      notes.holdDelete([note.id]);

      expect(notes.deleteAll([note.id]), 1);

      expect(notes.byId(note.id), isNull);
      expect(notes.isDeleting(note.id), isFalse);
      expect(notes.tombstones.single.id, note.id);
    });

    test('one the app closes on is there on the next launch', () async {
      final storage = _MemoryStore();
      final notes = NotesStore(storage);
      await notes.load();
      final note = notes.create(body: 'Keep me');
      notes.togglePinned(note.id);
      notes.holdDelete([note.id]);

      final relaunched = NotesStore(storage);
      await relaunched.load();

      expect(relaunched.notes.single.id, note.id);
      expect(relaunched.notes.single.body, 'Keep me');
      expect(relaunched.isPinned(note.id), isTrue);
      expect(relaunched.tombstones, isEmpty);
    });

    test(
      "its pictures outlast any sweep while it is held, and go with it",
      () async {
        final dir = Directory.systemTemp.createTempSync('held-delete-');
        addTearDown(() => dir.deleteSync(recursive: true));
        final blobs = BlobStore(directory: dir, sweepGrace: Duration.zero);
        final notes = NotesStore(_MemoryStore(), blobs: blobs);
        await notes.load();
        final hash = await blobs.put(Uint8List.fromList([1, 2, 3]));
        final note = notes.create();
        notes.updateDocument(
          note.id,
          '${NoteAttachmentRef.placeholder} Receipt',
          const [],
          [
            NoteImageRef(
              offset: 0,
              hash: hash,
              key: Uint8List(32),
              mime: 'image/png',
              width: 4,
              height: 3,
              bytes: 3,
            ),
          ],
        );

        notes.holdDelete([note.id]);
        await notes.sweepBlobs();
        expect(await blobs.has(hash), isTrue);

        notes.deleteAll([note.id]);
        await notes.sweepBlobs();
        expect(await blobs.has(hash), isFalse);
      },
    );
  });

  // KAP-1009: a meeting's recording is its note's. It stays while the note
  // is in Recently deleted, so Restore brings both back, and goes with the
  // note's last copy.
  test('a sweep hands on the meetings notes hold, Recently deleted\'s '
      'included, and never before the notes are read', () async {
    final storage = _MemoryStore();
    final notes = NotesStore(storage);
    final asked = <Set<String>>[];
    notes.sweepMeetings = (live, _) async => asked.add(live);
    await notes.sweepMeetingFolders();
    expect(await notes.sweepBlobs(), 0);
    expect(asked, isEmpty, reason: 'no notes read: every folder looks unheld');

    await notes.load();
    NoteMeetingRef meeting(String folder) => NoteMeetingRef(
      offset: 0,
      hash: 'meeting-$folder',
      key: Uint8List(32),
      startedAt: DateTime.utc(2026, 12, 28).millisecondsSinceEpoch,
      durationMs: 60000,
      stage: MeetingNoteStage.done,
      device: 'MacBook Air',
    );
    const kept = '20261228T100000-0000aaaa';
    const binned = '20261228T110000-0000bbbb';
    final standup = notes.create();
    notes.updateDocument(
      standup.id,
      '${NoteAttachmentRef.placeholder} Standup',
      const [],
      [meeting(kept)],
    );
    final review = notes.create();
    notes.updateDocument(
      review.id,
      '${NoteAttachmentRef.placeholder} Review',
      const [],
      [meeting(binned)],
    );

    notes.trashAll([review.id]);
    await notes.sweepBlobs();
    expect(asked.last, {kept, binned});

    notes.deleteAll([review.id]);
    await notes.sweepMeetingFolders();
    expect(asked.last, {kept});
  });

  // A recording whose note is deleted for good goes in that same sweep,
  // not half an hour later: only a finished one, which was in its note.
  test('Delete forever, and a note\'s 30 days running out, hand the sweep '
      'that note\'s finished recording to take at once', () async {
    var now = DateTime.utc(2026, 12, 28, 10);
    final notes = NotesStore(_MemoryStore(), now: () => now);
    final released = <Set<String>>[];
    notes.sweepMeetings = (_, gone) async => released.add(gone);
    await notes.load();
    String meetingNote(String folder, MeetingNoteStage stage) {
      final note = notes.create();
      notes.updateDocument(
        note.id,
        '${NoteAttachmentRef.placeholder} Call',
        const [],
        [
          NoteMeetingRef(
            offset: 0,
            hash: '${NoteMeetingRef.hashPrefix}$folder',
            key: Uint8List(32),
            startedAt: now.millisecondsSinceEpoch,
            durationMs: 60000,
            stage: stage,
            device: 'MacBook Air',
          ),
        ],
      );
      return note.id;
    }

    const written = '20261228T100000-0000aaaa';
    const waiting = '20261228T100500-0000bbbb';
    const writing = '20261228T101000-0000cccc';
    const expiring = '20261228T101500-0000dddd';
    final ids = [
      meetingNote(written, MeetingNoteStage.done),
      meetingNote(waiting, MeetingNoteStage.needsSpeech),
      meetingNote(writing, MeetingNoteStage.words),
    ];
    final old = meetingNote(expiring, MeetingNoteStage.done);

    notes.trashAll(ids);
    await notes.sweepMeetingFolders();
    expect(released.last, isEmpty, reason: 'Recently deleted still holds');

    notes.deleteAll(ids);
    await notes.sweepMeetingFolders();
    expect(released.last, {
      written,
      waiting,
    }, reason: 'one still being written down keeps its half hour');
    await notes.sweepMeetingFolders();
    expect(released.last, isEmpty, reason: 'handed on once');

    const single = '20261228T102000-0000eeee';
    notes.delete(meetingNote(single, MeetingNoteStage.done));
    await notes.sweepMeetingFolders();
    expect(released.last, {single}, reason: 'one note deleted on its own');

    notes.trashAll([old]);
    now = now.add(const Duration(days: 31));
    expect(notes.emptyExpiredTrash(), 1);
    await notes.sweepBlobs();
    expect(released.last, {expiring});
  });

  test(
    'a meetings sweep that fails leaves the pictures\' sweep to run',
    () async {
      final dir = Directory.systemTemp.createTempSync('meetings-sweep-fails-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final blobs = BlobStore(directory: dir, sweepGrace: Duration.zero);
      final notes = NotesStore(_MemoryStore(), blobs: blobs);
      await notes.load();
      notes.sweepMeetings = (_, _) async =>
          throw const FileSystemException('cannot list', '/meetings');
      final orphan = await blobs.put(Uint8List.fromList([1, 2, 3]));

      expect(await notes.sweepBlobs(), greaterThan(0));
      expect(await blobs.has(orphan), isFalse);
    },
  );

  // KAP-453: which recordings play their original after their noise was
  // removed is kept on this device only, and goes with the recording, in the
  // sweep that deletes its clean copy.
  test('a sweep forgets which recordings play their original once no note '
      'has them, and changes nothing that syncs', () async {
    final dir = Directory.systemTemp.createTempSync('noise-off-sweep-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final storage = _MemoryStore();
    final copies = CleanCopies(directory: Directory('${dir.path}/voice-clean'));
    final notes = NotesStore(
      storage,
      blobs: BlobStore(directory: Directory('${dir.path}/blobs')),
      cleanCopies: copies,
    );
    await notes.load();
    final prefs = VoicePrefs(storage)..load();
    copies.onSweep = prefs.keepNoiseOff;

    NoteVoiceRef voice(String hash) => NoteVoiceRef(
      offset: 0,
      hash: hash,
      key: Uint8List(32),
      bytes: 3,
      durationMs: 1000,
    );
    final kept = 'aa' * 32, gone = 'dd' * 32, never = 'ee' * 32;
    final standup = notes.create();
    notes.updateDocument(
      standup.id,
      '${NoteAttachmentRef.placeholder} Standup',
      const [],
      [voice(kept)],
    );
    final call = notes.create();
    notes.updateDocument(
      call.id,
      '${NoteAttachmentRef.placeholder} Call',
      const [],
      [voice(gone)],
    );
    for (final hash in [kept, gone, never]) {
      prefs.setNoiseOff(hash, true);
    }

    await notes.sweepBlobs();
    expect(prefs.isNoiseOff(kept), isTrue);
    expect(prefs.isNoiseOff(gone), isTrue, reason: 'its note is still here');
    expect(prefs.isNoiseOff(never), isFalse, reason: 'no note ever had it');

    notes.delete(call.id);
    final synced = jsonEncode(storage.data['notes.v2']);
    await notes.sweepBlobs();
    expect(prefs.isNoiseOff(kept), isTrue);
    expect(prefs.isNoiseOff(gone), isFalse);
    expect(storage.data['voice.noiseOff.v1'], [kept]);
    expect((VoicePrefs(storage)..load()).isNoiseOff(gone), isFalse);
    expect(jsonEncode(storage.data['notes.v2']), synced);
    expect(notes.byId(standup.id)!.attachments.single.hash, kept);
  });
}
