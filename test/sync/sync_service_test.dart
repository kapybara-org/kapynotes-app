import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/editor_workspace.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/note_drawing.dart';
import 'package:kapy_notes/data/note_format.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/writing_streak.dart';
import 'package:kapy_notes/sync/aead.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/space_keyring.dart';
import 'package:kapy_notes/sync/sync_api.dart';
import 'package:kapy_notes/sync/sync_service.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:kapy_notes/sync/trust.dart';

import 'fake_server.dart';

class MemoryStore extends LocalStore {
  MemoryStore() : super(fileName: 'sync-service-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// One simulated device: its own local store, document store and clock, the
/// shared server. Named, and the name is its device id on the server, so a
/// test can read who wrote an op.
class Device {
  Device(
    this.server, {
    required this.name,
    DateTime? startAt,
    Duration pollInterval = const Duration(seconds: 60),
    int snapshotEvery = 150,
    MemoryDocStorage? docStorage,
  }) : clock = startAt ?? DateTime.utc(2026, 9, 1),
       docStorage = docStorage ?? MemoryDocStorage(),
       _pollInterval = pollInterval,
       _snapshotEvery = snapshotEvery {
    store = MemoryStore();
    store.data['sync.v1'] = {'deviceId': deviceIdFor(name)};
    notes = NotesStore(store, now: tick);
    state = SyncState(store)..load();
    api = FakeApi(server, device: state.deviceId);
    // An account that unlocked before sharing existed; the first pass adds
    // its identity keys.
    server.seedBundle(api.userId);
    keyring = SpaceKeyring(
      userId: api.userId,
      store: store,
      trust: TrustStore(store),
    );
    docs = DocStore(this.docStorage, replica: name);
    sync = _service();
  }

  final FakeServer server;
  final String name;
  final Duration _pollInterval;
  final int _snapshotEvery;

  SyncService _service() => SyncService(
    notes: notes,
    state: state,
    api: api,
    keyring: keyring,
    docs: docs,
    vault: sharedVault(),
    now: tick,
    sendDelay: const Duration(milliseconds: 1),
    pollInterval: _pollInterval,
    snapshotEvery: _snapshotEvery,
  );

  /// Where the documents are written, which outlives a [relaunch].
  final MemoryDocStorage docStorage;

  /// Quits and starts again over what this device had written down: the
  /// sync state as saved, and the documents read back from [docStorage].
  /// [whileDown] runs once nothing of the old run can write any more, for a
  /// test that wants the disk to say something else.
  Future<void> relaunch({
    void Function()? whileDown,
    bool notesFromDisk = false,
  }) async {
    sync.dispose();
    docs.dispose();
    await settle(server);
    whileDown?.call();
    if (notesFromDisk) {
      notes = NotesStore(store, now: tick);
      await notes.load();
    }
    state.load();
    docs = DocStore(docStorage, replica: name);
    sync = _service();
    await docs.load();
  }

  /// Moved by hand so a test can put two devices minutes or days apart, and
  /// forward a millisecond on every read so two edits never share an
  /// instant — a real clock does not stand still either, and an edit stamped
  /// with the time its predecessor was synced at would not look dirty.
  DateTime clock;

  DateTime tick() => clock = clock.add(const Duration(milliseconds: 1));

  late final MemoryStore store;
  late NotesStore notes;
  late final SyncState state;
  late final FakeApi api;
  late final SpaceKeyring keyring;
  late DocStore docs;
  late SyncService sync;

  String get personalId => server.personal(api.userId).id;

  /// The personal space's cursor, which is what a single-account test means
  /// by "the cursor".
  int get cursor => state.cursorFor(personalId);

  Future<void> boot() async {
    await notes.load();
    state.load();
    await docs.load();
  }

  /// Brings the device to the foreground: the socket connects, the first
  /// pass runs, and the personal space is caught up.
  Future<void> goLive() async {
    sync.resume();
    await settle(server);
  }

  bool get isConnected => server.isConnected(api.device);

  /// This device's end of the socket, for a test that drops just this one.
  FakeSocket get socket => server.sockets[api.device]!;

  List<String> get bodies => notes.notes.map((n) => n.body).toList()..sort();

  String bodyOf(String id) => notes.byId(id)?.body ?? '<gone>';

  void dispose() => sync.dispose();
}

/// Writes nothing while [hold] is pending, as a slow disk does.
class _HeldDocStorage extends MemoryDocStorage {
  Completer<void>? hold;

  @override
  Future<void> write(String noteId, Map<String, Object?> json) async {
    final copy = jsonDecode(jsonEncode(json)) as Map<String, Object?>;
    await hold?.future;
    files[noteId] = copy;
  }
}

void main() {
  late FakeServer server;

  setUp(() => server = FakeServer());

  group('push over HTTP', () {
    test('a new note is seeded and the outbox emptied', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      device.notes.create(body: 'Sent up');

      await device.sync.syncNow();

      expect(server.rows, hasLength(1));
      expect(server.snapshotsIn(device.personalId), hasLength(1));
      expect(device.sync.pendingCount, 0);
      expect(device.notes.notes.single.isDirty, isFalse);
      expect(device.sync.status, SyncStatus.idle);
      expect(server.calls, contains('pushOps'));
      device.dispose();
    });

    test('a deletion is a tombstone and a marker, not a payload', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      final note = device.notes.create(body: 'Doomed');
      await device.sync.syncNow();

      device.clock = DateTime.utc(2026, 9, 2);
      device.notes.delete(note.id);
      await device.sync.syncNow();

      final row = server.rows[note.id]!;
      expect(row.isTombstone, isTrue);
      final marker = server.opsIn(device.personalId).last;
      expect(marker.isMarker, isTrue);
      expect(marker.deleted, isTrue);
      expect(marker.payload.isEmpty, isTrue);
      expect(device.notes.dirtyTombstones, isEmpty);
      device.dispose();
    });

    test('the server never receives readable text', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      device.notes.create(body: 'Salary is 95000 GBP');
      await device.sync.syncNow();
      device.notes.updateBody(
        device.notes.notes.single.id,
        'Salary is 96000 GBP',
      );
      await device.sync.syncNow();

      final stored = server.ciphertextIn(device.personalId);
      expect(stored, isNotEmpty);
      expect(stored, isNot(contains('Salary')));
      expect(stored, isNot(contains('95000')));
      expect(stored, isNot(contains('96000')));
      device.dispose();
    });

    test('a retried push is answered with the seqs it already has', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      final note = device.notes.create(body: 'Once');
      await device.sync.syncNow();
      device.notes.updateBody(note.id, 'Once, edited');
      await device.sync.syncNow();
      final before = server.opsIn(device.personalId).length;

      // The same op again, as a client whose ack was lost would send it.
      final op = server.opsIn(device.personalId).last;
      final replay = await device.api.pushOps(
        OpsPush(
          spaceId: device.personalId,
          noteId: note.id,
          ops: [
            WireOp(
              deviceSeq: op.deviceSeq,
              epoch: op.epoch,
              engine: op.engine,
              payload: op.payload,
            ),
          ],
        ),
      );

      expect(replay.seqs, [op.seq]);
      expect(server.opsIn(device.personalId), hasLength(before));
      device.dispose();
    });
  });

  group('pull over HTTP', () {
    test('brings down what another device wrote', () async {
      final one = Device(server, name: 'one');
      final two = Device(server, name: 'two');
      await one.boot();
      await two.boot();

      one.notes.create(body: 'Written on one');
      await one.sync.syncNow();
      await two.sync.syncNow();

      expect(two.bodies, ['Written on one']);
      expect(two.notes.notes.single.isDirty, isFalse);
      expect(server.calls.where((c) => c.startsWith('pullOps')), isNotEmpty);
      one.dispose();
      two.dispose();
    });

    test(
      'archive and restore state follows the note between devices',
      () async {
        final one = Device(server, name: 'one');
        final two = Device(server, name: 'two');
        await one.boot();
        await two.boot();

        final note = one.notes.create(body: 'Recover me');
        await one.sync.syncNow();
        await two.sync.syncNow();

        one.clock = DateTime.utc(2026, 9, 2);
        one.notes.archive(note.id);
        await one.sync.syncNow();
        await two.sync.syncNow();

        expect(two.notes.notes, isEmpty);
        expect(two.notes.archivedNotes.single.id, note.id);
        expect(two.notes.tombstones, isEmpty);

        two.clock = DateTime.utc(2026, 9, 3);
        two.notes.restore(note.id);
        await two.sync.syncNow();
        await one.sync.syncNow();

        expect(one.notes.archivedNotes, isEmpty);
        expect(one.notes.notes.single.id, note.id);
        one.dispose();
        two.dispose();
      },
    );

    test('hide and unhide follow the note without moving its day, on any '
        'device', () async {
      final one = Device(server, name: 'one');
      final two = Device(server, name: 'two');
      await one.boot();
      await two.boot();

      final note = one.notes.create(body: 'Written on the first');
      await one.sync.syncNow();
      await two.sync.syncNow();
      final written = {
        one: one.notes.byId(note.id)!.updatedAt,
        two: two.notes.byId(note.id)!.updatedAt,
      };

      one.clock = DateTime.utc(2026, 9, 5);
      one.notes.hide(note.id);
      await one.sync.syncNow();
      two.clock = DateTime.utc(2026, 9, 6);
      await two.sync.syncNow();

      expect(two.notes.hiddenNotes.single.id, note.id);
      expect(two.notes.notes, isEmpty);
      expect(two.notes.byId(note.id)!.updatedAt, written[two]);
      expect(two.notes.byId(note.id)!.isDirty, isFalse);

      two.clock = DateTime.utc(2026, 9, 7);
      two.notes.unhide(note.id);
      await two.sync.syncNow();
      one.clock = DateTime.utc(2026, 9, 8);
      await one.sync.syncNow();

      expect(one.notes.hiddenNotes, isEmpty);
      expect(one.notes.notes.single.id, note.id);
      for (final device in [one, two]) {
        final shown = device.notes.byId(note.id)!;
        expect(shown.updatedAt.difference(written[device]!).inSeconds, 0);
        expect(shown.isDirty, isFalse);
      }
      one.dispose();
      two.dispose();
    });

    test('follows pagination to the end', () async {
      final one = Device(server, name: 'one');
      await one.boot();
      for (var i = 0; i < 25; i++) {
        one.clock = DateTime.utc(2026, 9, 1).add(Duration(minutes: i));
        one.notes.create(body: 'Note $i');
      }
      await one.sync.syncNow();
      expect(server.rows, hasLength(25));

      server.pageSize = 10;
      final two = Device(server, name: 'two');
      await two.boot();
      server.calls.clear();
      await two.sync.syncNow();

      expect(two.notes.notes, hasLength(25));
      // 10, 10, 5 — the third page reports no more and ends the loop.
      expect(server.calls.where((c) => c.startsWith('pullOps')), hasLength(3));
      one.dispose();
      two.dispose();
    });

    test('the cursor is the last seq applied and never moves back', () async {
      final one = Device(server, name: 'one');
      await one.boot();
      one.notes.create(body: 'Only note');
      await one.sync.syncNow();
      await one.sync.syncNow();
      final cursor = one.cursor;
      expect(cursor, server.opSeqOf(one.personalId));

      await one.sync.syncNow();

      expect(one.cursor, cursor);
      one.dispose();
    });
  });

  group('over the socket', () {
    test('a note typed on one device appears on the other unasked', () async {
      final one = Device(server, name: 'one');
      final two = Device(server, name: 'two');
      await one.boot();
      await two.boot();
      await one.goLive();
      await two.goLive();
      expect(one.isConnected, isTrue);
      expect(two.isConnected, isTrue);
      expect(two.sync.isLive, isTrue);
      final before = server.calls.length;

      final note = one.notes.create(body: 'Typed on one');
      await until(
        () => two.bodies.contains('Typed on one'),
        reason: 'two was never handed one\'s op',
      );
      one.notes.updateBody(note.id, 'Typed on one, then more');
      await until(() => two.bodyOf(note.id) == 'Typed on one, then more');

      // Nobody called syncNow: it all went over the socket.
      expect(
        server.calls.sublist(before).where((c) => c.startsWith('pullOps')),
        isEmpty,
      );
      expect(server.calls.sublist(before), contains('ws:push'));
      expect(server.ciphertextIn(one.personalId), isNot(contains('Typed')));
      expect(two.notes.notes.single.isDirty, isFalse);
      one.dispose();
      two.dispose();
    });

    test(
      'the author is handed its own op back and does not reapply it',
      () async {
        final one = Device(server, name: 'one');
        await one.boot();
        await one.goLive();

        final note = one.notes.create(body: 'Mine');
        await settle(server);
        one.notes.updateBody(note.id, 'Mine, edited');
        await settle(server);

        expect(one.bodyOf(note.id), 'Mine, edited');
        expect(one.sync.pendingCount, 0);
        // The echo moved the cursor past the device's own writes.
        expect(one.cursor, server.opSeqOf(one.personalId));
        one.dispose();
      },
    );

    test('two devices editing the same note concurrently converge', () async {
      final one = Device(server, name: 'one');
      final two = Device(server, name: 'two');
      await one.boot();
      await two.boot();
      await one.goLive();
      await two.goLive();

      final note = one.notes.create(body: 'Line 1\nLine 2');
      await until(() => two.bodyOf(note.id) == 'Line 1\nLine 2');

      // Different lines, at the same moment.
      one.notes.updateBody(note.id, 'Line 1 one\nLine 2');
      two.notes.updateBody(note.id, 'Line 1\nLine 2 two');
      await settle(server);
      expect(one.bodyOf(note.id), 'Line 1 one\nLine 2 two');
      expect(two.bodyOf(note.id), 'Line 1 one\nLine 2 two');

      // The same position, at the same moment: both append at the end.
      one.notes.updateBody(note.id, '${one.bodyOf(note.id)}\nfrom one');
      two.notes.updateBody(note.id, '${two.bodyOf(note.id)}\nfrom two');
      await settle(server);
      final merged = one.bodyOf(note.id);
      expect(two.bodyOf(note.id), merged);
      expect(merged, contains('from one'));
      expect(merged, contains('from two'));
      expect(merged, startsWith('Line 1 one\nLine 2 two'));

      // A third device joining later from cursor zero catches up to the
      // same text.
      final three = Device(server, name: 'three');
      await three.boot();
      await three.goLive();
      await until(() => three.bodyOf(note.id) == merged);
      expect(three.notes.notes, hasLength(1));
      one.dispose();
      two.dispose();
      three.dispose();
    });

    test('two devices drawing on one canvas keep both strokes', () async {
      final one = Device(server, name: 'one');
      final two = Device(server, name: 'two');
      await one.boot();
      await two.boot();
      await one.goLive();
      await two.goLive();

      final note = one.notes.create(drawing: true);
      await until(() => two.notes.byId(note.id)?.isDrawing ?? false);

      DrawElement line(String id, double y) => DrawElement(
        id: id,
        kind: DrawKind.line,
        points: [0, y, 100, y],
        z: 0,
      );
      one.notes.updateDrawing(
        note.id,
        NoteDrawing([line('from-one', 10)]),
        title: 'Plan',
      );
      two.notes.updateDrawing(note.id, NoteDrawing([line('from-two', 20)]));
      await settle(server);

      Set<String?> ids(Device device) => {
        for (final e in device.notes.byId(note.id)!.drawing!.elements) e.id,
      };
      expect(ids(one), {'from-one', 'from-two'});
      expect(ids(two), {'from-one', 'from-two'});
      expect(two.notes.byId(note.id)!.title, 'Plan');
      expect(server.ciphertextIn(one.personalId), isNot(contains('from-one')));
      one.dispose();
      two.dispose();
    });

    test('a delete on one device removes it on the other', () async {
      final one = Device(server, name: 'one');
      final two = Device(server, name: 'two');
      await one.boot();
      await two.boot();
      await one.goLive();
      await two.goLive();

      final note = one.notes.create(body: 'Shared');
      await until(() => two.notes.byId(note.id) != null);

      one.notes.delete(note.id);
      await until(
        () => two.notes.byId(note.id) == null,
        reason: 'the delete never reached two',
      );
      expect(one.notes.dirtyTombstones, isEmpty);
      expect(two.notes.tombstones.single.isDirty, isFalse);
      expect(server.rows[note.id]!.isTombstone, isTrue);
      one.dispose();
      two.dispose();
    });

    test('a note deleted on one does not come back from the other', () async {
      final one = Device(server, name: 'one');
      final two = Device(server, name: 'two');
      await one.boot();
      await two.boot();
      await one.goLive();
      await two.goLive();

      final note = one.notes.create(body: 'Delete me');
      await until(() => two.notes.byId(note.id) != null);

      // Two goes dark, still holding its copy. One deletes.
      server.socketsAllowed = false;
      server.dropSockets();
      await settle(server);
      one.notes.delete(note.id);
      await settle(server);

      // Two comes back and syncs. Without the marker it would push its
      // stale copy and resurrect the note on every device.
      server.socketsAllowed = true;
      await settle(server);
      await two.sync.syncNow();
      await settle(server);

      expect(two.notes.notes, isEmpty);
      expect(one.notes.notes, isEmpty);
      one.dispose();
      two.dispose();
    });
  });

  group('no edit is lost', () {
    test('an edit made after an offline delete wins over it', () async {
      final one = Device(server, name: 'one');
      final two = Device(server, name: 'two');
      await one.boot();
      await two.boot();
      await one.goLive();
      await two.goLive();
      final note = one.notes.create(body: 'Start');
      await until(() => two.bodyOf(note.id) == 'Start');
      await two.docs.flush();

      await two.relaunch(whileDown: () => two.notes.delete(note.id));
      one.notes.updateBody(note.id, 'Start, edited later');
      await settle(server);

      await two.goLive();
      await settle(server);
      expect(
        two.bodyOf(note.id),
        'Start, edited later',
        reason: 'the stale delete won',
      );
      expect(one.bodyOf(note.id), 'Start, edited later');
      expect(two.notes.tombstones.where((s) => s.id == note.id), isEmpty);
      one.dispose();
      two.dispose();
    });

    test('a crash before the outbox is written loses no edit', () async {
      final one = Device(server, name: 'one');
      final two = Device(server, name: 'two');
      await one.boot();
      await two.boot();
      await one.goLive();
      await two.goLive();
      final note = one.notes.create(body: 'Start');
      await until(() => two.bodyOf(note.id) == 'Start');
      await one.docs.flush();
      final records = Map.of(one.docStorage.files);

      server.socketsAllowed = false;
      one.socket.drop();
      await settle(server);
      one.notes.updateBody(note.id, 'Start, then this');
      await Future<void>.delayed(Duration.zero);

      await one.relaunch(
        notesFromDisk: true,
        whileDown: () => one.docStorage.files
          ..clear()
          ..addAll(records),
      );
      server.socketsAllowed = true;
      await one.goLive();
      await until(
        () => two.bodyOf(note.id) == 'Start, then this',
        reason: 'the edit died with the record that was never written',
      );
      await until(() => !one.notes.byId(note.id)!.isDirty);
      one.dispose();
      two.dispose();
    });

    test('an edit typed during the write stays unsynced', () async {
      final storage = _HeldDocStorage();
      final one = Device(server, name: 'one', docStorage: storage);
      final two = Device(server, name: 'two');
      await one.boot();
      await two.boot();
      await one.goLive();
      await two.goLive();
      final note = one.notes.create(body: 'Start');
      await until(() => two.bodyOf(note.id) == 'Start');
      await one.docs.flush();

      server.socketsAllowed = false;
      one.socket.drop();
      await settle(server);
      one.notes.updateBody(note.id, 'Start, then this');
      await Future<void>.delayed(Duration.zero);
      final hold = storage.hold = Completer<void>();
      final writing = one.docs.flush();
      await Future<void>.delayed(Duration.zero);
      one.notes.updateBody(note.id, 'Start, then this, and more');
      await Future<void>.delayed(Duration.zero);
      storage.hold = null;
      hold.complete();
      await writing;

      final written = Map.of(storage.files);
      await one.relaunch(
        notesFromDisk: true,
        whileDown: () => storage.files
          ..clear()
          ..addAll(written),
      );
      server.socketsAllowed = true;
      await one.goLive();
      await until(
        () => two.bodyOf(note.id) == 'Start, then this, and more',
        reason: 'the edit typed during the write never went up',
      );
      one.dispose();
      two.dispose();
    });

    test(
      'typing after a lost ack is not folded into the resent push',
      () async {
        final one = Device(server, name: 'one');
        final two = Device(server, name: 'two');
        await one.boot();
        await two.boot();
        await one.goLive();
        await two.goLive();
        final note = one.notes.create(body: 'Start');
        await until(() => two.bodyOf(note.id) == 'Start');

        // One's push lands and its answer is lost with the socket, which stays
        // down; the pass the drop starts finds no network either.
        server.socketsAllowed = false;
        server.dropBeforeAck = true;
        one.api.failNext = const SyncTransientException(
          'no route to host',
          offline: true,
        );
        one.notes.updateBody(note.id, 'Start, sent');
        await until(() => two.bodyOf(note.id) == 'Start, sent');
        await until(() => one.sync.status == SyncStatus.offline);

        // Typed while the first push is still unanswered. The server already
        // holds that push, so what follows has to travel as a push of its own.
        one.notes.updateBody(note.id, 'Start, sent, then more');
        await settle(server);
        server.socketsAllowed = true;
        await until(() => one.sync.isLive);
        await settle(server);

        await until(
          () => two.bodyOf(note.id) == 'Start, sent, then more',
          reason: 'the words typed after the lost ack never reached two',
        );
        expect(one.sync.pendingCount, 0);
        one.dispose();
        two.dispose();
      },
    );

    test(
      'a catch-up page is not overtaken by a live batch behind it',
      () async {
        final one = Device(server, name: 'one');
        final two = Device(server, name: 'two');
        await one.boot();
        await two.boot();
        await one.goLive();
        await two.goLive();
        final note = one.notes.create(body: 'Start');
        await until(() => two.bodyOf(note.id) == 'Start');

        // Two's network sleeps while one keeps writing.
        server.socketsAllowed = false;
        two.socket.drop();
        await settle(server);
        for (final word in [' one', ' two', ' three']) {
          one.notes.updateBody(note.id, '${one.bodyOf(note.id)}$word');
          await settle(server);
        }

        // It wakes: the catch-up page, and a word one typed meanwhile, reach it
        // in a single read.
        server.holdFramesFor.add(two.api.device);
        server.socketsAllowed = true;
        await until(() => two.isConnected);
        await settle(server);
        one.notes.updateBody(note.id, '${one.bodyOf(note.id)} four');
        await settle(server);
        server.releaseFrames(two.api.device);
        await settle(server);

        expect(one.bodyOf(note.id), 'Start one two three four');
        expect(two.bodyOf(note.id), one.bodyOf(note.id));
        one.dispose();
        two.dispose();
      },
    );

    test('a record read back behind what it sent does not lose the next '
        'edit', () async {
      final one = Device(server, name: 'one');
      final two = Device(server, name: 'two');
      await one.boot();
      await two.boot();
      await one.goLive();
      await two.goLive();
      final note = one.notes.create(body: 'Start');
      await until(() => two.bodyOf(note.id) == 'Start');
      await one.docs.flush();
      final records = Map.of(one.docStorage.files);
      final saved = Map<String, Object?>.of(
        one.store.data['sync.v1']! as Map<String, Object?>,
      );

      one.notes.updateBody(note.id, 'Start, sent');
      await until(() => two.bodyOf(note.id) == 'Start, sent');
      // The app dies before the record is written again: it comes back
      // with the note's words, and a document and numbering from before.
      await one.relaunch(
        whileDown: () {
          one.docStorage.files
            ..clear()
            ..addAll(records);
          one.store.data['sync.v1'] = saved;
        },
      );
      await one.goLive();

      one.notes.updateBody(note.id, 'Start, sent, then this');
      await until(
        () => two.bodyOf(note.id) == 'Start, sent, then this',
        reason: 'the edit after the relaunch was dropped as a retry',
      );
      expect(one.bodyOf(note.id), two.bodyOf(note.id));
      one.dispose();
      two.dispose();
    });
  });

  group('the one-off repair', () {
    // Held back in the app until its two known faults are fixed; these
    // cases still pin down what it does once it is let go.
    setUp(() => SyncService.logRepairEnabled = true);
    tearDown(() => SyncService.logRepairEnabled = false);

    /// Makes [device]'s saved sync state look like a build before the repair
    /// wrote it, so its next launch runs it.
    void unrepaired(Device device, {Map<String, int>? cursors}) {
      final saved = Map<String, Object?>.of(
        device.store.data['sync.v1']! as Map<String, Object?>,
      )..remove('repairVersion');
      if (cursors != null) saved['opCursors'] = cursors;
      device.store.data['sync.v1'] = saved;
    }

    test('a device whose cursor ran past ops it never applied reads the log '
        'again and has them', () async {
      final one = Device(server, name: 'one');
      final two = Device(server, name: 'two');
      await one.boot();
      await two.boot();
      await one.goLive();
      await two.goLive();
      final note = one.notes.create(body: 'Start');
      await until(() => two.bodyOf(note.id) == 'Start');

      // An overtaken page under an older build: two's cursor went past words
      // it never applied, and was saved like that.
      server.socketsAllowed = false;
      two.socket.drop();
      await settle(server);
      one.notes.updateBody(note.id, 'Start, and more');
      await settle(server);
      final seen = server.opSeqOf(two.personalId);
      server.socketsAllowed = true;
      await two.relaunch(
        whileDown: () => unrepaired(two, cursors: {two.personalId: seen}),
      );
      await two.goLive();

      await until(
        () => two.bodyOf(note.id) == 'Start, and more',
        reason: 'the log was never read again',
      );
      one.dispose();
      two.dispose();
    });

    test('words that never reached the server are handed over by the device '
        'that has them', () async {
      final one = Device(
        server,
        name: 'one',
        startAt: DateTime.utc(2026, 9, 20),
      );
      final two = Device(
        server,
        name: 'two',
        startAt: DateTime.utc(2026, 9, 20),
      );
      await one.boot();
      await two.boot();
      await one.goLive();
      await two.goLive();
      final note = one.notes.create(body: 'Start');
      await until(() => two.bodyOf(note.id) == 'Start');

      // Under an older build, words typed on one rode on a push the server
      // already had, and were dropped there: one's document holds them, and
      // no op anywhere does.
      final record = one.docs.get(note.id)!;
      final local = one.notes.byId(note.id)!;
      record.doc.reconcile(
        body: 'Start, lost',
        formats: local.formats,
        attachments: local.attachments,
        createdAt: local.createdAt,
        now: one.tick(),
      );
      final at = one.tick();
      one.notes.applyDoc(
        local.copyWith(body: 'Start, lost', updatedAt: at).markSynced(at),
      );
      await one.docs.flush();
      await settle(server);
      expect(two.bodyOf(note.id), 'Start');

      await one.relaunch(whileDown: () => unrepaired(one));
      await one.goLive();

      await until(
        () => two.bodyOf(note.id) == 'Start, lost',
        reason: 'one never republished what it held',
      );
      expect(one.bodyOf(note.id), 'Start, lost');
      one.dispose();
      two.dispose();
    });
  });

  group('offline', () {
    test(
      'a device without a socket still syncs over HTTP, and converges when it is back',
      () async {
        final one = Device(server, name: 'one');
        final two = Device(server, name: 'two');
        await one.boot();
        await two.boot();
        await one.goLive();
        await two.goLive();
        // Two's network stops carrying a socket: the one it had drops, and no
        // reconnect gets through.
        server.socketsAllowed = false;
        two.socket.drop();
        await settle(server);
        expect(two.isConnected, isFalse);
        expect(two.sync.isLive, isFalse);
        // One's is still up.
        expect(one.isConnected, isTrue);

        final note = one.notes.create(body: 'From one');
        await settle(server);
        expect(
          two.notes.byId(note.id),
          isNull,
          reason: 'nothing to deliver it on',
        );

        // Two asks: the whole pass goes over HTTP.
        server.calls.clear();
        await two.sync.syncNow();
        expect(two.bodyOf(note.id), 'From one');
        expect(server.calls.where((c) => c.startsWith('pullOps')), isNotEmpty);

        // Two edits while socketless: the outbox drains over HTTP too.
        two.notes.updateBody(note.id, 'From one\nand two');
        await settle(server);
        expect(server.calls, contains('pushOps'));
        expect(two.sync.pendingCount, 0);
        await until(() => one.bodyOf(note.id) == 'From one\nand two');

        // The socket comes back; the edits made meanwhile flow both ways.
        server.socketsAllowed = true;
        await until(() => two.sync.isLive, reason: 'two never reconnected');
        await settle(server);
        one.notes.updateBody(note.id, 'From one\nand two\nand one again');
        await until(
          () => two.bodyOf(note.id) == 'From one\nand two\nand one again',
        );
        two.notes.updateBody(
          note.id,
          'From one\nand two\nand one again\nand two again',
        );
        await until(() => one.bodyOf(note.id) == two.bodyOf(note.id));
        expect(server.calls.where((c) => c == 'ws:push'), isNotEmpty);
        one.dispose();
        two.dispose();
      },
    );

    test('edits made offline go up when the network returns', () async {
      final one = Device(server, name: 'one');
      final two = Device(server, name: 'two');
      await one.boot();
      await two.boot();
      await one.goLive();
      await two.goLive();
      final note = one.notes.create(body: 'Start');
      await until(() => two.bodyOf(note.id) == 'Start');

      // Two loses everything: the socket drops and every request fails.
      server.socketsAllowed = false;
      server.dropSockets();
      await settle(server);
      two.api.failAll = const SyncTransientException(
        'no route to host',
        offline: true,
      );
      two.notes.updateBody(note.id, 'Start\nwritten in a tunnel');
      await settle(server);
      await until(() => two.sync.status == SyncStatus.offline);
      expect(two.sync.pendingCount, 1, reason: 'held, not lost');
      expect(
        server
            .opsIn(one.personalId)
            .where((op) => op.deviceId == two.api.device),
        isEmpty,
      );

      // Meanwhile one keeps typing.
      one.notes.updateBody(note.id, 'Start\nwritten at a desk');
      await settle(server);

      server.socketsAllowed = true;
      two.api.failAll = null;
      await until(() => two.sync.isLive);
      await settle(server);
      await until(() => two.sync.status == SyncStatus.idle);
      expect(two.sync.pendingCount, 0);
      expect(one.bodyOf(note.id), two.bodyOf(note.id));
      expect(one.bodyOf(note.id), contains('tunnel'));
      expect(one.bodyOf(note.id), contains('desk'));
      one.dispose();
      two.dispose();
    });

    test('a dropped socket falls back to polling until it is back', () async {
      final one = Device(server, name: 'one');
      final two = Device(
        server,
        name: 'two',
        pollInterval: const Duration(milliseconds: 30),
      );
      await one.boot();
      await two.boot();
      await one.goLive();
      await two.goLive();

      // A relay that lost its channel, and a socket that went with it.
      server.deliverLive = false;
      server.socketsAllowed = false;
      server.dropSockets();
      await settle(server);
      expect(two.sync.isLive, isFalse);

      one.notes.create(body: 'Written while two was deaf');
      await settle(server);

      await until(
        () => two.bodies.contains('Written while two was deaf'),
        reason: 'two never polled once its socket had gone',
      );
      expect(server.calls.where((c) => c.startsWith('pullOps')), isNotEmpty);

      server.deliverLive = true;
      server.socketsAllowed = true;
      await until(() => two.sync.isLive);
      one.dispose();
      two.dispose();
    });
  });

  group('two devices holding the same note', () {
    test(
      'a delete from a device whose clock runs slow still takes the note',
      () async {
        server.now = () => DateTime.utc(2026, 9, 1);
        final fast = Device(
          server,
          name: 'fast',
          startAt: DateTime.utc(2026, 9, 1, 6),
        );
        final slow = Device(
          server,
          name: 'slow',
          startAt: DateTime.utc(2026, 8, 31, 18),
        );
        await fast.boot();
        await slow.boot();
        await fast.goLive();
        await slow.goLive();
        final note = fast.notes.create(body: 'Delete me');
        await until(() => slow.bodyOf(note.id) == 'Delete me');

        slow.notes.delete(note.id);
        await settle(server);
        await until(
          () => fast.notes.byId(note.id) == null,
          reason: 'the fast clock kept a note deleted elsewhere',
        );
        fast.dispose();
        slow.dispose();
      },
    );

    /// A note both devices already have — restored from a backup, or from
    /// the store as it was before sync existed.
    Note held(String id, String body, DateTime at) =>
        Note(id: id, body: body, createdAt: at, updatedAt: at);

    test('identical text is not duplicated', () async {
      final one = Device(server, name: 'one');
      final two = Device(server, name: 'two');
      await one.boot();
      await two.boot();
      final at = DateTime.utc(2026, 8, 1);
      one.notes.importNotes([held('note-x', 'The same words', at)]);
      two.notes.importNotes([held('note-x', 'The same words', at)]);

      await one.sync.syncNow();
      await two.sync.syncNow();
      await settle(server);
      await one.sync.syncNow();

      expect(one.bodies, ['The same words']);
      expect(two.bodies, ['The same words']);
      expect(server.rows, hasLength(1));
      expect(one.sync.pendingCount, 0);
      expect(two.sync.pendingCount, 0);
      one.dispose();
      two.dispose();
    });

    test('older local text is kept beside the document as a copy', () async {
      final one = Device(server, name: 'one');
      final two = Device(server, name: 'two');
      await one.boot();
      await two.boot();
      one.notes.importNotes([
        held('note-x', 'Newer, on one', DateTime.utc(2026, 8, 2)),
      ]);
      two.notes.importNotes([
        held('note-x', 'Older, on two', DateTime.utc(2026, 8, 1)),
      ]);
      // One seeds the document; its ops are stamped after two's edit.
      server.now = () => DateTime.utc(2026, 8, 3);

      await one.sync.syncNow();
      await two.sync.syncNow();
      await settle(server);
      await one.sync.syncNow();

      // The document holds one's words; two's are kept, once, as their own
      // note — and that note travels like any other.
      expect(two.bodyOf('note-x'), 'Newer, on one');
      expect(two.bodies, ['Newer, on one', 'Older, on two']);
      expect(one.bodies, ['Newer, on one', 'Older, on two']);
      expect(server.rows, hasLength(2));
      one.dispose();
      two.dispose();
    });

    test('newer local text wins onto the document', () async {
      final one = Device(server, name: 'one');
      final two = Device(server, name: 'two');
      await one.boot();
      await two.boot();
      one.notes.importNotes([
        held('note-x', 'Older, on one', DateTime.utc(2026, 8, 1)),
      ]);
      two.notes.importNotes([
        held('note-x', 'Newer, on two', DateTime.utc(2026, 8, 5)),
      ]);
      server.now = () => DateTime.utc(2026, 8, 3);

      await one.sync.syncNow();
      await two.sync.syncNow();
      await settle(server);
      await one.sync.syncNow();

      expect(two.bodyOf('note-x'), 'Newer, on two');
      expect(two.bodies, ['Newer, on two'], reason: 'nothing was copied aside');
      expect(one.bodyOf('note-x'), 'Newer, on two');
      expect(server.rows, hasLength(1));
      one.dispose();
      two.dispose();
    });
  });

  group('snapshots', () {
    test('compaction: a snapshot replaces the ops it covers', () async {
      final one = Device(server, name: 'one', snapshotEvery: 5);
      await one.boot();
      await one.goLive();

      final note = one.notes.create(body: 'v0');
      await settle(server);
      for (var i = 1; i <= 8; i++) {
        one.notes.updateBody(note.id, 'v$i');
        await settle(server);
      }

      final space = one.personalId;
      final ops = server.opsIn(space).where((op) => op.noteId == note.id);
      final snapshot = server.snapshotOf(space, note.id)!;
      expect(
        snapshot.seq,
        greaterThan(1),
        reason: 'a fresh snapshot was written',
      );
      expect(ops.length, lessThan(8), reason: 'the covered ops were pruned');
      for (final op in ops) {
        expect(op.seq, greaterThan(snapshot.covers));
      }

      // A fresh device still gets the whole text.
      final fresh = Device(server, name: 'fresh');
      await fresh.boot();
      await fresh.sync.syncNow();
      expect(fresh.bodyOf(note.id), 'v8');
      one.dispose();
      fresh.dispose();
    });
  });

  group('a device waiting for a place', () {
    test('is held like a space that needs Pro, and never called '
        'a want of Pro', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      await device.goLive();
      final note = device.notes.create(body: 'Before');
      await settle(server);
      var asked = 0;
      device.sync.onPlacesMayHaveChanged = () => asked++;

      server.holdCode = deviceWaitingCode;
      server.needsPro.add(device.personalId);
      server.announceUsers([device.api.userId]);
      await settle(server);

      expect(device.sync.waitingForPlace, isTrue);
      expect(device.sync.holdsForPlace, isTrue);
      expect(device.sync.personalNeedsPro, isFalse);
      expect(device.sync.spacesNeedingPro, isEmpty);
      expect(device.sync.status, SyncStatus.idle);
      expect(asked, greaterThan(0));

      // Not asked again in a loop.
      final refused = server.refusals
          .where((r) => r == deviceWaitingCode)
          .length;
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await settle(server);
      expect(
        server.refusals.where((r) => r == deviceWaitingCode),
        hasLength(refused),
      );

      // Writing still works; it waits, unsent.
      device.notes.updateBody(note.id, 'Written while waiting');
      await settle(server);
      expect(device.notes.byId(note.id)!.isDirty, isTrue);
      device.dispose();
    });

    test('a place freed elsewhere syncs what was written while '
        'waiting', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      await device.goLive();
      final note = device.notes.create(body: 'Before');
      await settle(server);
      server.holdCode = deviceWaitingCode;
      server.needsPro.add(device.personalId);
      server.announceUsers([device.api.userId]);
      await settle(server);
      device.notes.updateBody(note.id, 'Written while waiting');
      await settle(server);
      var asked = 0;
      device.sync.onPlacesMayHaveChanged = () => asked++;

      // Another device signed out: the server announces it.
      server.needsPro.clear();
      server.announceUsers([device.api.userId]);
      await settle(server);

      expect(asked, 1);
      expect(device.sync.waitingForPlace, isFalse);
      expect(device.sync.holdsForPlace, isFalse);
      expect(device.notes.byId(note.id)!.isDirty, isFalse);
      final other = Device(server, name: 'b');
      await other.boot();
      await other.goLive();
      expect(other.bodyOf(note.id), 'Written while waiting');
      device.dispose();
      other.dispose();
    });

    test('the first refusal asks once whether a place came free, not at '
        'every refusal after it', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      device.notes.create(body: 'Kept here');
      var asked = 0;
      device.sync.onPlacesMayHaveChanged = () => asked++;
      server.holdCode = deviceWaitingCode;
      server.needsPro.add(device.personalId);

      await device.sync.syncNow();
      expect(device.sync.waitingForPlace, isTrue);
      expect(asked, 1);

      // Asked about again and refused again: still the one question.
      device.sync.recheckCoverage();
      await settle(server);
      expect(device.sync.waitingForPlace, isTrue);
      expect(asked, 1);
      device.dispose();
    });

    test('over HTTP the refusal holds the space too', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      device.notes.create(body: 'Kept here');
      server.holdCode = deviceWaitingCode;
      server.needsPro.add(device.personalId);
      await device.sync.syncNow();
      expect(device.sync.waitingForPlace, isTrue);
      expect(device.sync.status, isNot(SyncStatus.failed));
      device.dispose();
    });
  });

  group('a space that needs Pro', () {
    // The builds before this one answered the refusal by resubscribing at
    // once, and the server answered that with the refusal again.
    int refusals() => server.refusals.where((r) => r == 'pro-required').length;

    test('is asked about once over the socket, not in a loop', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      await device.goLive();
      final note = device.notes.create(body: 'Before');
      await settle(server);

      server.needsPro.add(device.personalId);
      server.announceUsers([device.api.userId]);
      await settle(server);

      expect(device.sync.personalNeedsPro, isTrue);
      expect(device.sync.spacesNeedingPro, {device.personalId});
      // Held, not failed: nothing is wrong with the notes.
      expect(device.sync.status, SyncStatus.idle);
      expect(device.isConnected, isTrue);

      final refused = refusals();
      final subscribed = server.calls.where((c) => c == 'ws:sub').length;
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await settle(server);
      expect(refusals(), refused);
      expect(server.calls.where((c) => c == 'ws:sub'), hasLength(subscribed));

      // Writing is still writing; it waits, unsent and undiffed.
      device.notes.updateBody(note.id, 'Written while held');
      final pushes = server.calls.where((c) => c == 'ws:push').length;
      await settle(server);
      expect(server.calls.where((c) => c == 'ws:push'), hasLength(pushes));
      expect(device.notes.byId(note.id)!.isDirty, isTrue);
      expect(device.sync.pendingCount, 0);
      device.dispose();
    });

    test('what was written while held goes up once Pro arrives', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      await device.goLive();
      final note = device.notes.create(body: 'Before');
      await settle(server);
      server.needsPro.add(device.personalId);
      server.announceUsers([device.api.userId]);
      await settle(server);
      device.notes.updateBody(note.id, 'Written while held');
      await settle(server);

      // Bought here: the app hears it from billing, not from the socket.
      server.needsPro.clear();
      device.sync.recheckCoverage();
      await settle(server);

      expect(device.sync.personalNeedsPro, isFalse);
      expect(device.notes.byId(note.id)!.isDirty, isFalse);

      final other = Device(server, name: 'b');
      await other.boot();
      await other.goLive();
      expect(other.bodyOf(note.id), 'Written while held');
      device.dispose();
      other.dispose();
    });

    test(
      'the server saying the spaces changed is enough to ask again',
      () async {
        final device = Device(server, name: 'a');
        await device.boot();
        await device.goLive();
        device.notes.create(body: 'Held');
        await settle(server);
        server.needsPro.add(device.personalId);
        server.announceUsers([device.api.userId]);
        await settle(server);
        expect(device.sync.personalNeedsPro, isTrue);

        // Bought on another device: the server announces it.
        server.needsPro.clear();
        server.announceUsers([device.api.userId]);
        await settle(server);

        expect(device.sync.personalNeedsPro, isFalse);
        expect(device.notes.notes.single.isDirty, isFalse);
        device.dispose();
      },
    );

    test('over HTTP it is refused once per pass it is asked in', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      device.notes.create(body: 'Kept here');
      await device.sync.syncNow();
      server.needsPro.add(device.personalId);

      // The first pass meets the refusal; the ones after do not ask.
      await device.sync.syncNow();
      expect(device.sync.personalNeedsPro, isTrue);
      expect(device.sync.status, SyncStatus.idle);
      final pulls = server.calls.where((c) => c.startsWith('pullOps')).length;
      await device.sync.syncNow();
      await device.sync.syncNow();
      expect(
        server.calls.where((c) => c.startsWith('pullOps')),
        hasLength(pulls),
      );

      server.needsPro.clear();
      device.sync.recheckCoverage();
      await settle(server);
      expect(device.sync.personalNeedsPro, isFalse);
      device.dispose();
    });

    test('signing out forgets it', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      device.notes.create(body: 'Kept here');
      await device.sync.syncNow();
      server.needsPro.add(device.personalId);
      await device.sync.syncNow();
      expect(device.sync.personalNeedsPro, isTrue);

      device.sync.lock();
      expect(device.sync.spacesNeedingPro, isEmpty);
      device.dispose();
    });
  });

  group('one pass at a time', () {
    /// A booted device that has synced once, and the calls one pass makes.
    Future<(Device, List<String>)> synced() async {
      final device = Device(server, name: 'a');
      addTearDown(device.dispose);
      await device.boot();
      await device.sync.syncNow();
      final from = server.calls.length;
      await device.sync.syncNow();
      return (device, server.calls.sublist(from));
    }

    test('a pass asked for as one ends joins the follow-up already asked '
        'for, and every caller is answered', () async {
      final (device, one) = await synced();
      final from = server.calls.length;
      final first = device.sync.syncNow();
      // A caller waiting on the pass asks again the moment it ends.
      final asked = first.then((_) => device.sync.syncNow());
      final midway = device.sync.syncNow();
      await Future.wait([
        first,
        asked,
        midway,
      ]).timeout(const Duration(seconds: 5));
      expect(server.calls.sublist(from), [...one, ...one]);
    });

    test('many asks mid-pass get one follow-up, and a follow-up that asks '
        'again, as a refused push does, ends', () async {
      final (device, one) = await synced();
      final from = server.calls.length;
      var starts = 0;
      final asks = <Future<void>>[];
      void onChange() {
        if (device.sync.status != SyncStatus.syncing) return;
        if (++starts == 2) {
          scheduleMicrotask(() => asks.add(device.sync.syncNow()));
        }
      }

      device.sync.addListener(onChange);
      asks.add(device.sync.syncNow());
      for (var i = 0; i < 5; i++) {
        asks.add(device.sync.syncNow());
      }
      await Future.wait(asks).timeout(const Duration(seconds: 5));
      device.sync.removeListener(onChange);
      expect(asks, hasLength(7), reason: 'asked during the follow-up');
      await asks.last.timeout(const Duration(seconds: 5));
      await settle(server);
      expect(server.calls.sublist(from), [...one, ...one]);
    });
  });

  group('a large paste into a note that has synced', () {
    // The server's limit on one sealed op, `OP_MAX_BYTES`.
    const opMax = 64 * 1024;

    /// Pastes [paste] between [before] and [after] in a note both devices
    /// already hold, and checks it reaches the other device as ops the
    /// server takes, with nothing shown as wrong.
    Future<void> pasteGoesUp(
      String paste, {
      String before = 'Shopping\n',
      String after = '\nThe end',
    }) async {
      final one = Device(server, name: 'one');
      final two = Device(server, name: 'two');
      await one.boot();
      await two.boot();
      final note = one.notes.create(body: '$before$after');
      await one.sync.syncNow();
      await two.sync.syncNow();
      final opsBefore = server.opsIn(one.personalId).length;
      final snapshotsBefore = server.snapshotsIn(one.personalId).length;

      one.notes.updateBody(note.id, '$before$paste$after');
      await one.sync.syncNow();
      // One entry goes per send; the rest follow on their own, each sealed
      // first, which a busy machine can make longer than settle's calm.
      for (var i = 0; i < 50 && one.sync.pendingCount > 0; i++) {
        await settle(server);
      }

      expect(server.refusals, isEmpty);
      expect(one.sync.lastError, isNull);
      expect(one.sync.status, SyncStatus.idle);
      expect(one.sync.pendingCount, 0);
      final ops = server.opsIn(one.personalId);
      expect(ops.length, greaterThan(opsBefore), reason: 'went up as ops');
      expect(server.snapshotsIn(one.personalId), hasLength(snapshotsBefore));
      for (final op in ops) {
        expect(op.payload.cipherText.length, lessThanOrEqualTo(opMax));
      }

      await two.sync.syncNow();
      expect(two.bodyOf(note.id), '$before$paste$after');
      one.dispose();
      two.dispose();
    }

    String ascii(int length) {
      final line = StringBuffer();
      for (var i = 0; line.length < length; i++) {
        line.write('Line $i of the pasted block.\n');
      }
      return line.toString().substring(0, length);
    }

    test('200 KB mid-note goes up in ops under the limit, quietly', () async {
      await pasteGoesUp(ascii(200 * 1024));
    });

    test('just under, at and just over the limit', () async {
      for (final size in [opMax - 1, opMax, opMax + 1]) {
        server = FakeServer();
        await pasteGoesUp(ascii(size));
      }
    });

    test('text that takes several bytes a character', () async {
      // Three bytes each, and four for a pair of code units that a cut
      // could fall between.
      await pasteGoesUp('漢字' * (opMax ~/ 3));
      server = FakeServer();
      await pasteGoesUp('😀a' * (opMax ~/ 3));
    });

    test('at the start and at the end of a note', () async {
      await pasteGoesUp(ascii(100 * 1024), before: '');
      server = FakeServer();
      await pasteGoesUp(ascii(100 * 1024), after: '');
    });

    test(
      'formatting too long for one op sends the whole note, quietly',
      () async {
        final one = Device(server, name: 'one');
        final two = Device(server, name: 'two');
        await one.boot();
        await two.boot();
        final note = one.notes.create(body: 'Shopping');
        await one.sync.syncNow();
        await two.sync.syncNow();
        final seeded = server.snapshotsIn(one.personalId).values.single.seq;

        // Every other word bold: one register the size of the whole list.
        final body = 'word ' * 8000;
        one.notes.updateDocument(note.id, body, [
          for (var i = 0; i < 8000; i += 2)
            NoteFormatRange(
              start: i * 5,
              end: i * 5 + 4,
              format: NoteFormat.bold,
            ),
        ]);
        await one.sync.syncNow();
        await settle(server);

        expect(server.refusals, isEmpty);
        expect(one.sync.lastError, isNull);
        expect(one.sync.status, SyncStatus.idle);
        expect(one.sync.pendingCount, 0);
        expect(
          server.opsIn(one.personalId).where((op) => op.seq > seeded),
          isEmpty,
        );
        expect(
          server.snapshotsIn(one.personalId).values.single.seq,
          greaterThan(seeded),
          reason: 'a snapshot replaced the seed',
        );

        await two.sync.syncNow();
        expect(two.bodyOf(note.id), body);
        expect(two.notes.byId(note.id)!.formats, hasLength(4000));
        one.dispose();
        two.dispose();
      },
    );
  });

  group('status', () {
    test('an auth failure signs out and keeps the outbox', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      await device.sync.syncNow();
      device.notes.create(body: 'Not sent');
      server.failNext = const SyncAuthException('token rejected');

      await device.sync.syncNow();

      expect(device.sync.status, SyncStatus.signedOut);
      expect(device.sync.pendingCount, 1);
      expect(server.rows, isEmpty);
      device.dispose();
    });

    test(
      'a refused push shows as failed and waits for the next edit',
      () async {
        final device = Device(server, name: 'a');
        await device.boot();
        await device.sync.syncNow();
        final note = device.notes.create(body: 'Too big to go');
        server.refusePushes = 'snapshot too large';

        await device.sync.syncNow();
        expect(device.sync.status, SyncStatus.failed, reason: 'not "synced"');
        expect(device.sync.lastError, contains('too large to sync'));
        final refused = server.refusals.length;

        await device.sync.syncNow();
        expect(server.refusals, hasLength(refused), reason: 'not sent again');
        expect(device.sync.status, SyncStatus.failed);

        server.refusePushes = null;
        device.notes.updateBody(note.id, 'Short now');
        await device.sync.syncNow();
        expect(device.sync.status, SyncStatus.idle);
        expect(device.sync.lastError, isNull);
        expect(server.rows, hasLength(1));
        device.dispose();
      },
    );

    test('a server that refuses, times out or answers 5xx while the network '
        'is up is not "offline": it says so, and retries later', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      await device.sync.syncNow();
      for (final down in const [
        SyncTransientException('Connection refused'),
        SyncTransientException('timed out'),
        SyncTransientException('server returned 503', answered: true),
      ]) {
        device.notes.create(body: 'Held back ${down.message}');
        server.failNext = down;
        await device.sync.syncNow();
        expect(
          device.sync.status,
          SyncStatus.unreachable,
          reason: down.message,
        );
        expect(device.sync.pendingCount, greaterThan(0));

        await device.sync.syncNow();
        expect(device.sync.status, SyncStatus.idle);
        expect(device.sync.pendingCount, 0);
      }
      expect(server.rows, hasLength(3));
      device.dispose();
    });

    test('a network failure goes offline and retries later', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      await device.sync.syncNow();
      device.notes.create(body: 'Held back');
      server.failNext = const SyncTransientException(
        'no route to host',
        offline: true,
      );

      await device.sync.syncNow();
      expect(device.sync.status, SyncStatus.offline);
      expect(device.sync.pendingCount, 1);

      // The next attempt succeeds and the note goes up unchanged.
      await device.sync.syncNow();
      expect(device.sync.status, SyncStatus.idle);
      expect(server.rows, hasLength(1));
      device.dispose();
    });

    test('a locked vault does not touch the network', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      device.notes.create(body: 'Sealed away');
      device.sync.lock();

      await device.sync.syncNow();

      expect(device.sync.status, SyncStatus.locked);
      expect(server.calls, isEmpty);
      device.dispose();
    });

    test(
      'a build the server no longer serves stops, and closes its socket',
      () async {
        final device = Device(server, name: 'a');
        await device.boot();
        await device.goLive();
        expect(device.isConnected, isTrue);
        device.notes.create(body: 'Held');
        await settle(server);

        server.minProtocol = protocolVersion + 1;
        await device.sync.syncNow();

        expect(device.sync.status, SyncStatus.outdated);
        expect(device.sync.lastError, contains('update'));
        expect(device.isConnected, isFalse);
        expect(device.sync.isLive, isFalse);

        // No retry is scheduled and further requests are not made.
        device.notes.create(body: 'Also held');
        device.sync.requestSync();
        final before = server.calls.length;
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(server.calls.length, before);
        expect(device.isConnected, isFalse);
        device.dispose();
      },
    );

    test('two concurrent passes collapse into one', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      await device.sync.syncNow();
      device.notes.create(body: 'Once only');

      await Future.wait([device.sync.syncNow(), device.sync.syncNow()]);

      expect(server.calls.where((c) => c == 'pushOps'), hasLength(1));
      device.dispose();
    });
  });

  group('the socket lifecycle', () {
    test('backgrounding closes the socket, resuming reopens it', () async {
      final device = Device(server, name: 'a');
      await device.boot();

      await device.goLive();
      expect(device.isConnected, isTrue);
      expect(device.sync.isLive, isTrue);

      device.sync.pause();
      await settle(server);
      expect(device.isConnected, isFalse);
      expect(device.sync.isLive, isFalse);

      await device.goLive();
      expect(device.isConnected, isTrue);
      device.dispose();
    });

    test('disposing lets go of the socket', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      await device.goLive();

      device.dispose();
      await settle(server);

      expect(server.sockets, isEmpty);
    });

    test('a socket that drops comes back on its own', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      await device.goLive();

      // Down for a few milliseconds only, so watched for rather than polled.
      var wentDown = false;
      void watch() => wentDown |= !device.sync.isLive;
      device.sync.addListener(watch);
      server.dropSockets();
      await until(() => wentDown, reason: 'never noticed the drop');
      await until(() => device.sync.isLive, reason: 'never reconnected');
      device.sync.removeListener(watch);
      expect(device.isConnected, isTrue);
      device.dispose();
    });
  });
  group("the day's question's entry, never written in", () {
    Note entry(Device device) =>
        device.notes.create(body: Note.dayEntryBody, authored: false);

    test('opened and left sends nothing: no note and no tombstone', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      await device.goLive();

      final note = entry(device);
      await device.sync.syncNow();
      await settle(server);
      expect(server.rows, isEmpty, reason: 'a bare My day was sent');

      device.notes.deleteAll([note.id]);
      await device.sync.syncNow();
      await settle(server);

      expect(server.rows, isEmpty);
      expect(server.opsIn(device.personalId), isEmpty);
      expect(device.notes.dirtyTombstones, isEmpty);
      device.dispose();
    });

    test(
      'one a quit left behind is gone after relaunch, and never sent',
      () async {
        final device = Device(server, name: 'a');
        await device.boot();
        await device.goLive();

        final left = entry(device);

        // Killed with the entry open: nothing ran that deletes it on the way out.
        await device.relaunch(notesFromDisk: true);

        expect(
          device.notes.byId(left.id),
          isNull,
          reason: 'a bare My day stays',
        );

        await device.goLive();
        await device.sync.syncNow();
        await settle(server);
        expect(server.rows, isEmpty);
        device.dispose();
      },
    );
  });

  group('a blank new note', () {
    Note blank(Device device) =>
        device.notes.create(body: Note.blankBody, authored: false);

    Iterable<WireStoredOp> opsOf(Device device, String noteId) =>
        server.opsIn(device.personalId).where((op) => op.noteId == noteId);

    test('opened and left sends nothing: no note and no tombstone', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      await device.goLive();

      final note = blank(device);
      await device.sync.syncNow();
      await settle(server);
      expect(server.rows, isEmpty);

      // What the page does with a new note left without a word in it.
      device.notes.deleteAll([note.id]);
      await device.sync.syncNow();
      await settle(server);

      expect(server.rows, isEmpty);
      expect(server.opsIn(device.personalId), isEmpty);
      expect(device.notes.dirtyTombstones, isEmpty);
      expect(device.docs.get(note.id), isNull);
      expect(device.sync.pendingCount, 0);
      device.dispose();
    });

    test('its first letter sends it, once', () async {
      final one = Device(server, name: 'one');
      final two = Device(server, name: 'two');
      await one.boot();
      await two.boot();
      await one.goLive();
      await two.goLive();

      final note = blank(one);
      await settle(server);
      expect(server.rows, isEmpty);

      one.notes.updateBody(note.id, '${Note.blankBody}M');
      await until(() => two.bodyOf(note.id) == '${Note.blankBody}M');

      // One seed holding the letter, not an empty one with an edit after it.
      expect(server.rows.keys, [note.id]);
      expect(server.snapshotsIn(one.personalId).keys, [note.id]);
      expect(opsOf(one, note.id), isEmpty);
      expect(one.notes.byId(note.id)!.isDirty, isFalse);
      one.dispose();
      two.dispose();
    });

    test(
      'a synced note emptied still sends the clear, and its delete',
      () async {
        final one = Device(server, name: 'one');
        final two = Device(server, name: 'two');
        await one.boot();
        await two.boot();
        await one.goLive();
        await two.goLive();

        final note = one.notes.create(body: 'Groceries');
        await until(() => two.bodyOf(note.id) == 'Groceries');

        one.notes.updateBody(note.id, Note.blankBody);
        await until(
          () => two.bodyOf(note.id) == Note.blankBody,
          reason: 'the clear never reached two',
        );
        expect(one.notes.byId(note.id)!.isDirty, isFalse);

        one.notes.delete(note.id);
        await until(
          () => two.notes.byId(note.id) == null,
          reason: 'the delete never reached two',
        );
        expect(server.rows[note.id]!.isTombstone, isTrue);
        one.dispose();
        two.dispose();
      },
    );

    test('one with a picture, or a drawing, is sent', () async {
      final device = Device(server, name: 'a');
      await device.boot();
      await device.goLive();

      final picture = blank(device);
      device.notes.updateDocument(
        picture.id,
        '${Note.blankBody}${NoteAttachmentRef.placeholder}',
        const [],
        [
          NoteImageRef(
            offset: Note.blankBody.length,
            hash: 'a' * 64,
            key: randomKey(),
            mime: 'image/png',
            width: 64,
            height: 64,
            bytes: 100,
          ),
        ],
      );
      final drawing = device.notes.create(drawing: true, authored: false);
      await device.sync.syncNow();
      await settle(server);

      expect(server.rows.keys.toSet(), {picture.id, drawing.id});
      expect(device.notes.dirtyNotes, isEmpty);
      device.dispose();
    });

    test(
      'one a quit left behind is gone after relaunch, and never sent',
      () async {
        final device = Device(server, name: 'a');
        await device.boot();
        await device.goLive();

        final left = blank(device);
        final emptied = device.notes.create(body: 'Groceries');
        await device.sync.syncNow();
        await settle(server);
        device.notes.updateBody(emptied.id, Note.blankBody);
        await device.sync.syncNow();
        await settle(server);

        // Killed: nothing ran that deletes a blank on the way out.
        await device.relaunch(notesFromDisk: true);

        expect(device.notes.byId(left.id), isNull);
        expect(device.notes.byId(emptied.id)!.body, Note.blankBody);

        await device.goLive();
        await device.sync.syncNow();
        await settle(server);

        expect(server.rows.keys, [emptied.id]);
        expect(server.rows[emptied.id]!.isTombstone, isFalse);
        expect(opsOf(device, left.id), isEmpty);
        expect(device.notes.dirtyTombstones, isEmpty);
        device.dispose();
      },
    );

    test(
      'one killed while open is gone after relaunch, the page opens another, '
      'and nothing is sent',
      () async {
        final device = Device(server, name: 'a');
        await device.boot();
        await device.goLive();

        final written = device.notes.create(body: 'Kept');
        final draft = blank(device);
        device.store.data[EditorWorkspace.storeKey] = {
          'panes': [draft.id],
          'weights': [1.0],
          'active': draft.id,
        };
        await device.sync.syncNow();
        await settle(server);

        await device.relaunch(notesFromDisk: true);

        expect(device.notes.byId(draft.id), isNull);
        expect(device.notes.notes.map((note) => note.id), [written.id]);
        // What the page restores on launch, with the draft gone from the list.
        final workspace = EditorWorkspace(device.store)
          ..load(availableNoteIds: device.notes.notes.map((note) => note.id))
          ..showDay(
            WritingStreak.dayOf(device.notes.now()),
            notes: () => device.notes.notes.map((note) => note.id),
          );
        expect(workspace.openNoteIds, {written.id});
        expect(workspace.selectedNoteId, written.id);

        await device.goLive();
        await device.sync.syncNow();
        await settle(server);

        expect(server.rows.keys, [written.id]);
        expect(server.snapshotsIn(device.personalId).keys, [written.id]);
        expect(opsOf(device, draft.id), isEmpty);
        expect(device.notes.dirtyTombstones, isEmpty);
        device.dispose();
      },
    );
  });
  group('a delete held for Undo', () {
    test('sends nothing until it is let go, and then the tombstone', () async {
      final one = Device(server, name: 'one');
      final two = Device(server, name: 'two');
      await one.boot();
      await two.boot();
      await one.goLive();
      await two.goLive();
      final note = one.notes.create(body: 'Groceries');
      await until(() => two.notes.byId(note.id) != null);
      final ops = server.opsIn(one.personalId).length;

      one.notes.holdDelete([note.id]);
      await one.sync.syncNow();
      await settle(server);

      expect(server.rows[note.id]!.isTombstone, isFalse);
      expect(server.opsIn(one.personalId), hasLength(ops));
      expect(two.bodyOf(note.id), 'Groceries');

      one.notes.deleteAll([note.id]);
      await until(
        () => two.notes.byId(note.id) == null,
        reason: 'the delete never reached two',
      );
      expect(server.rows[note.id]!.isTombstone, isTrue);
      one.dispose();
      two.dispose();
    });

    test(
      'Undo sends nothing, and the note stays as it was everywhere',
      () async {
        final one = Device(server, name: 'one');
        final two = Device(server, name: 'two');
        await one.boot();
        await two.boot();
        await one.goLive();
        await two.goLive();
        final note = one.notes.create(body: 'Groceries');
        await until(() => two.notes.byId(note.id) != null);
        await settle(server);
        final row = server.rows[note.id]!;
        final ops = server.opsIn(one.personalId).length;
        final before = one.notes.byId(note.id);

        one.notes.holdDelete([note.id]);
        await one.sync.syncNow();
        one.notes.undoDelete([note.id]);
        await one.sync.syncNow();
        await settle(server);

        expect(server.opsIn(one.personalId), hasLength(ops));
        expect(server.rows[note.id]!.updatedAt, row.updatedAt);
        expect(server.rows[note.id]!.isTombstone, isFalse);
        expect(one.notes.notes.single, same(before));
        expect(two.bodyOf(note.id), 'Groceries');
        one.dispose();
        two.dispose();
      },
    );

    test(
      "another device's edit reaches the held note, and Undo shows it",
      () async {
        final one = Device(server, name: 'one');
        final two = Device(server, name: 'two');
        await one.boot();
        await two.boot();
        await one.goLive();
        await two.goLive();
        final note = one.notes.create(body: 'Groceries');
        await until(() => two.notes.byId(note.id) != null);

        one.notes.holdDelete([note.id]);
        two.notes.updateBody(note.id, 'Groceries\nMilk');
        await until(
          () => one.bodyOf(note.id) == 'Groceries\nMilk',
          reason: "two's edit never reached the held note",
        );
        expect(one.notes.notes, isEmpty);

        one.notes.undoDelete([note.id]);
        expect(one.notes.notes.single.body, 'Groceries\nMilk');
        one.dispose();
        two.dispose();
      },
    );

    test(
      'a quit while it is held keeps the note, here and everywhere',
      () async {
        final one = Device(server, name: 'one');
        await one.boot();
        await one.goLive();
        final note = one.notes.create(body: 'Groceries');
        await one.sync.syncNow();
        await settle(server);

        one.notes.holdDelete([note.id]);
        await one.relaunch(notesFromDisk: true);
        await one.goLive();
        await one.sync.syncNow();
        await settle(server);

        expect(one.notes.notes.single.id, note.id);
        expect(one.notes.tombstones, isEmpty);
        expect(server.rows[note.id]!.isTombstone, isFalse);
        one.dispose();
      },
    );
  });
}
