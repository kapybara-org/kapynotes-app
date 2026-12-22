import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/audio/recording_file.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/sync/aead.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/image_sync.dart';
import 'package:kapy_notes/sync/space_keyring.dart';
import 'package:kapy_notes/sync/sync_api.dart';
import 'package:kapy_notes/sync/sync_service.dart';
import 'package:kapy_notes/sync/sync_state.dart';
import 'package:kapy_notes/sync/trust.dart';

import 'fake_server.dart';

const anchor = NoteAttachmentRef.placeholder;

class MemoryStore extends LocalStore {
  MemoryStore() : super(fileName: 'image-sync-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

class FailsSecondAttachmentOnce extends FakeApi {
  FailsSecondAttachmentOnce(super.server, {required super.device});

  var creates = 0;

  @override
  Future<AttachmentSlot> createAttachment({
    required String noteId,
    String? spaceId,
    required int bytes,
  }) {
    creates++;
    if (creates == 2) {
      throw const SyncTransientException('thumbnail upload interrupted');
    }
    return super.createAttachment(
      noteId: noteId,
      spaceId: spaceId,
      bytes: bytes,
    );
  }
}

class FailsFirstDownloadOnce extends FakeApi {
  FailsFirstDownloadOnce(super.server, {required super.device});

  var attempts = 0;

  @override
  Future<Map<String, Uri>> attachmentUrls(List<String> ids) {
    attempts++;
    if (attempts == 1) {
      throw const SyncTransientException('phone changed networks');
    }
    return super.attachmentUrls(ids);
  }
}

/// Loses the connection partway through the first PUT, as a phone leaving
/// wifi does.
class DropsFirstPut extends FakeApi {
  DropsFirstPut(super.server, {required super.device});

  var puts = 0;
  var creates = 0;

  @override
  Future<AttachmentSlot> createAttachment({
    required String noteId,
    String? spaceId,
    required int bytes,
  }) {
    creates++;
    return super.createAttachment(
      noteId: noteId,
      spaceId: spaceId,
      bytes: bytes,
    );
  }

  @override
  Future<void> putBlob(
    Uri url,
    Uint8List bytes, {
    void Function(double progress)? onProgress,
  }) {
    puts++;
    if (puts == 1) {
      onProgress?.call(0.4);
      throw const SyncTransientException('upload stalled');
    }
    return super.putBlob(url, bytes, onProgress: onProgress);
  }
}

/// The bytes land, and the answer to the confirmation never comes back.
class LosesFirstConfirmation extends FakeApi {
  LosesFirstConfirmation(super.server, {required super.device});

  var puts = 0;
  var confirms = 0;

  @override
  Future<void> putBlob(
    Uri url,
    Uint8List bytes, {
    void Function(double progress)? onProgress,
  }) {
    puts++;
    return super.putBlob(url, bytes, onProgress: onProgress);
  }

  @override
  Future<void> completeAttachment(String id) async {
    confirms++;
    if (confirms == 1) throw const SyncTransientException('timed out');
    return super.completeAttachment(id);
  }
}

/// Object storage refuses the PUT outright, as it does an expired URL.
class RefusesPut extends FakeApi {
  RefusesPut(super.server, {required super.device});

  @override
  Future<void> putBlob(
    Uri url,
    Uint8List bytes, {
    void Function(double progress)? onProgress,
  }) async => throw const SyncRefusedException(403, 'expired', {});
}

/// Hands out reservations whose URL is already about to expire.
class ShortLivedSlots extends DropsFirstPut {
  ShortLivedSlots(super.server, {required super.device});

  @override
  Future<AttachmentSlot> createAttachment({
    required String noteId,
    String? spaceId,
    required int bytes,
  }) async {
    final slot = await super.createAttachment(
      noteId: noteId,
      spaceId: spaceId,
      bytes: bytes,
    );
    return AttachmentSlot(
      id: slot.id,
      uploadUrl: slot.uploadUrl,
      expiresAt: DateTime.now().add(const Duration(seconds: 30)),
    );
  }
}

/// One device, with its own disk for pictures.
class Device {
  Device(
    this.server, {
    required this.name,
    required Directory dir,
    FakeApi Function(FakeServer server, String device)? apiFor,
  }) {
    store = MemoryStore();
    images = BlobStore(directory: dir);
    notes = NotesStore(store, now: () => clock, blobs: images);
    state = SyncState(store);
    api = apiFor?.call(server, name) ?? FakeApi(server, device: name);
    server.seedBundle(api.userId);
    keyring = SpaceKeyring(
      userId: api.userId,
      store: store,
      trust: TrustStore(store),
    );
    imageSync = ImageSync(api: api, store: images, notes: notes);
    docs = DocStore(MemoryDocStorage(), replica: name);
    sync = SyncService(
      notes: notes,
      state: state,
      api: api,
      keyring: keyring,
      docs: docs,
      images: imageSync,
      vault: sharedVault(),
      now: () => clock,
      sendDelay: const Duration(milliseconds: 1),
    );
  }

  final FakeServer server;
  final String name;
  DateTime clock = DateTime.utc(2026, 9, 1);

  late final MemoryStore store;
  late final BlobStore images;
  late final NotesStore notes;
  late final SyncState state;
  late final FakeApi api;
  late final SpaceKeyring keyring;
  late final ImageSync imageSync;
  late final DocStore docs;
  late final SyncService sync;

  Future<void> boot() async {
    await notes.load();
    state.load();
    await docs.load();
  }

  void dispose() {
    sync.dispose();
    imageSync.dispose();
  }
}

/// Bytes that compress badly, so a test asserting on sizes is not measuring
/// the compressor's luck.
Uint8List picture(int seed) =>
    Uint8List.fromList(List.generate(4096, (i) => (i * 31 + seed) & 0xFF));

void main() {
  late FakeServer server;
  late Directory root;

  setUp(() async {
    server = FakeServer();
    root = await Directory.systemTemp.createTemp('kapy-image-sync');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<Directory> dirFor(String name) =>
      Directory('${root.path}/$name').create(recursive: true);

  NoteFileRef fileRef(
    String hash,
    int bytes, {
    String name = 'Q3 report.pdf',
  }) => NoteFileRef(
    offset: 0,
    hash: hash,
    key: randomKey(),
    mime: 'application/pdf',
    bytes: bytes,
    name: name,
  );

  group('files', () {
    test(
      'a file reaches the other device with its name and extension',
      () async {
        final one = Device(server, name: 'one', dir: await dirFor('one'));
        final two = Device(server, name: 'two', dir: await dirFor('two'));
        addTearDown(one.dispose);
        addTearDown(two.dispose);
        await one.boot();
        await two.boot();

        final bytes = picture(21);
        final hash = await one.images.put(bytes, extension: '.pdf');
        final note = one.notes.create();
        one.notes.updateDocument(note.id, anchor, const [], [
          fileRef(hash, bytes.length),
        ]);

        await one.sync.syncNow();
        await settle(server);
        await two.sync.syncNow();

        final arrived =
            two.notes.notes.single.attachments.single as NoteFileRef;
        expect(arrived.name, 'Q3 report.pdf');
        expect(arrived.bytes, bytes.length);
        expect(arrived.attachmentId, isNotNull);
        expect(server.pendingBlobs, isEmpty);
        expect(await two.imageSync.fetch(hash), bytes);
        expect((await two.images.fileFor(hash))!.path, endsWith('.pdf'));
      },
    );

    test('an upload cut off mid-transfer resumes its reservation', () async {
      late DropsFirstPut api;
      final one = Device(
        server,
        name: 'one',
        dir: await dirFor('one'),
        apiFor: (server, device) => api = DropsFirstPut(server, device: device),
      );
      addTearDown(one.dispose);
      await one.boot();

      final bytes = picture(22);
      final hash = await one.images.put(bytes, extension: '.pdf');
      final note = one.notes.create();
      one.notes.updateDocument(note.id, anchor, const [], [
        fileRef(hash, bytes.length),
      ]);

      final first = await one.imageSync.upload(one.notes.byId(note.id)!);
      expect(first.attachments.single.isUploaded, isFalse);
      expect(server.attachments, hasLength(1));

      final second = await one.imageSync.upload(one.notes.byId(note.id)!);
      expect(second.attachments.single.isUploaded, isTrue);
      // The same reservation, confirmed; not a second one beside a stray.
      expect(api.creates, 1);
      expect(server.attachments, hasLength(1));
      expect(server.pendingBlobs, isEmpty);
    });

    test(
      'a lost confirmation is finished without sending the bytes again',
      () async {
        late LosesFirstConfirmation api;
        final one = Device(
          server,
          name: 'one',
          dir: await dirFor('one'),
          apiFor: (server, device) =>
              api = LosesFirstConfirmation(server, device: device),
        );
        addTearDown(one.dispose);
        await one.boot();

        final bytes = picture(23);
        final hash = await one.images.put(bytes, extension: '.pdf');
        final note = one.notes.create();
        one.notes.updateDocument(note.id, anchor, const [], [
          fileRef(hash, bytes.length),
        ]);

        await one.imageSync.upload(one.notes.byId(note.id)!);
        final done = await one.imageSync.upload(one.notes.byId(note.id)!);

        expect(done.attachments.single.isUploaded, isTrue);
        expect(api.puts, 1);
        expect(server.attachments, hasLength(1));
        expect(server.pendingBlobs, isEmpty);
        expect(server.storageUsed[one.api.userId], greaterThan(bytes.length));
      },
    );

    test('a refused upload gives its reservation straight back', () async {
      final one = Device(
        server,
        name: 'one',
        dir: await dirFor('one'),
        apiFor: (server, device) => RefusesPut(server, device: device),
      );
      addTearDown(one.dispose);
      await one.boot();

      final bytes = picture(24);
      final hash = await one.images.put(bytes, extension: '.pdf');
      final note = one.notes.create();
      one.notes.updateDocument(note.id, anchor, const [], [
        fileRef(hash, bytes.length),
      ]);

      final result = await one.imageSync.upload(one.notes.byId(note.id)!);
      await pumpEventQueue();

      expect(result.attachments.single.isUploaded, isFalse);
      expect(server.attachments, hasLength(1));
      expect(server.attachments.values.single.deleted, isTrue);
      expect(server.pendingBlobs, isEmpty);
    });

    test(
      'a note deleted before its file reaches the server is not uploaded',
      () async {
        final one = Device(server, name: 'one', dir: await dirFor('one'));
        addTearDown(one.dispose);
        await one.boot();

        final bytes = picture(26);
        final hash = await one.images.put(bytes, extension: '.pdf');
        final note = one.notes.create();
        one.notes.updateDocument(note.id, anchor, const [], [
          fileRef(hash, bytes.length),
        ]);

        // Deleted while the upload is still reading and sealing the file.
        final uploading = one.imageSync.upload(one.notes.byId(note.id)!);
        one.notes.delete(note.id);
        final result = await uploading;

        expect(result.attachments.single.isUploaded, isFalse);
        expect(server.attachments, isEmpty);
        expect(server.pendingBlobs, isEmpty);
        expect(server.storageUsed[one.api.userId] ?? 0, 0);
      },
    );

    test(
      'a file taken out of its note before it goes up is not uploaded',
      () async {
        final one = Device(server, name: 'one', dir: await dirFor('one'));
        addTearDown(one.dispose);
        await one.boot();

        final bytes = picture(27);
        final hash = await one.images.put(bytes, extension: '.pdf');
        final note = one.notes.create();
        one.notes.updateDocument(note.id, anchor, const [], [
          fileRef(hash, bytes.length),
        ]);

        final uploading = one.imageSync.upload(one.notes.byId(note.id)!);
        one.notes.updateDocument(
          note.id,
          'Nothing attached',
          const [],
          const [],
        );
        final result = await uploading;

        expect(result.attachments.single.isUploaded, isFalse);
        expect(server.attachments, isEmpty);
      },
    );

    test('a note in Recently deleted still uploads its file', () async {
      final one = Device(server, name: 'one', dir: await dirFor('one'));
      addTearDown(one.dispose);
      await one.boot();

      final bytes = picture(28);
      final hash = await one.images.put(bytes, extension: '.pdf');
      final note = one.notes.create();
      one.notes.updateDocument(note.id, anchor, const [], [
        fileRef(hash, bytes.length),
      ]);

      final uploading = one.imageSync.upload(one.notes.byId(note.id)!);
      one.notes.trashAll([note.id]);
      final result = await uploading;

      expect(result.attachments.single.isUploaded, isTrue);
      expect(server.attachments, hasLength(1));
    });

    test('a reservation whose URL expired is released and replaced', () async {
      late ShortLivedSlots api;
      final one = Device(
        server,
        name: 'one',
        dir: await dirFor('one'),
        apiFor: (server, device) =>
            api = ShortLivedSlots(server, device: device),
      );
      addTearDown(one.dispose);
      await one.boot();

      final bytes = picture(25);
      final hash = await one.images.put(bytes, extension: '.pdf');
      final note = one.notes.create();
      one.notes.updateDocument(note.id, anchor, const [], [
        fileRef(hash, bytes.length),
      ]);

      await one.imageSync.upload(one.notes.byId(note.id)!);
      final done = await one.imageSync.upload(one.notes.byId(note.id)!);
      await pumpEventQueue();

      expect(done.attachments.single.isUploaded, isTrue);
      expect(api.creates, 2);
      final rows = server.attachments.values.toList();
      expect(rows.where((row) => row.deleted), hasLength(1));
      expect(rows.where((row) => row.ready), hasLength(1));
      expect(server.pendingBlobs, isEmpty);
    });
  });

  test('an image reaches the other device, and opens there', () async {
    final one = Device(server, name: 'one', dir: await dirFor('one'));
    final two = Device(server, name: 'two', dir: await dirFor('two'));
    addTearDown(one.dispose);
    addTearDown(two.dispose);
    await one.boot();
    await two.boot();

    final bytes = picture(1);
    final hash = await one.images.put(bytes);
    final key = randomKey();

    final id = one.notes.create().id;
    one.notes.updateDocument(id, 'look at this\n$anchor', const [], [
      NoteImageRef(
        offset: 13,
        hash: hash,
        key: key,
        mime: 'image/png',
        width: 64,
        height: 64,
        bytes: bytes.length,
      ),
    ]);
    await one.sync.syncNow();
    // The picture goes up first and the words follow, on their own timers.
    await settle(server);

    // The picture went up, and was billed on what actually landed.
    expect(server.blobs, hasLength(1));
    expect(server.pendingBlobs, isEmpty);
    expect(server.storageUsed[one.api.userId], greaterThan(bytes.length));
    // Ciphertext, not the picture: the server holds bytes it cannot read.
    expect(server.blobs.values.single, isNot(bytes));

    // The id is recorded locally, and recording it did not dirty the note.
    final uploaded = one.notes.notes.single.attachments.single;
    expect(uploaded.isUploaded, isTrue);
    expect(one.notes.notes.single.isDirty, isFalse);
    await two.sync.syncNow();
    final arrived = two.notes.notes.single.attachments.single;
    expect(arrived.hash, hash);
    expect(arrived.attachmentId, uploaded.attachmentId);
    expect(arrived.key, key);

    // The second device does not have the bytes yet, and can get them.
    expect(await two.images.has(hash), isFalse);
    final fetched = await two.imageSync.fetch(hash);
    expect(fetched, bytes);
    // Cached on the way through, so opening the note again costs nothing.
    expect(await two.images.read(hash), bytes);
  });

  group('after a reset', () {
    Future<(Device, Device, String, String, Uint8List)> shared() async {
      final one = Device(server, name: 'one', dir: await dirFor('one'));
      final two = Device(server, name: 'two', dir: await dirFor('two'));
      addTearDown(one.dispose);
      addTearDown(two.dispose);
      await one.boot();
      await two.boot();
      final bytes = picture(7);
      final hash = await one.images.put(bytes);
      final id = one.notes.create().id;
      one.notes.updateDocument(id, 'kept\n$anchor', const [], [
        NoteImageRef(
          offset: 5,
          hash: hash,
          key: randomKey(),
          mime: 'image/png',
          width: 64,
          height: 64,
          bytes: bytes.length,
        ),
      ]);
      await one.sync.syncNow();
      await settle(server);
      await two.sync.syncNow();
      await settle(server);
      final swept = one.notes.byId(id)!.attachments.single.attachmentId!;
      expect(two.notes.byId(id)!.attachments.single.attachmentId, swept);
      // Thirty days on, no device had brought the note back, and the sweep
      // took its picture.
      server.blobs.remove(swept);
      return (one, two, id, swept, bytes);
    }

    test('a rejoin uploads a swept picture again, and the other device '
        'gets it', () async {
      final (one, two, id, swept, bytes) = await shared();
      final hash = one.notes.byId(id)!.attachments.single.hash;

      one.clock = one.clock.add(const Duration(days: 31));
      one.state.beginRejoin(2);
      await one.sync.syncNow();
      await settle(server);
      await one.sync.syncNow();
      await settle(server);

      final again = one.notes.byId(id)!.attachments.single;
      expect(again.isUploaded, isTrue);
      expect(again.attachmentId, isNot(swept));
      expect(server.blobs.containsKey(again.attachmentId), isTrue);
      expect(one.state.owesRejoin, isFalse);

      await two.sync.syncNow();
      await settle(server);
      final arrived = two.notes.byId(id)!.attachments.single;
      expect(arrived.attachmentId, again.attachmentId);
      expect(await two.imageSync.fetch(hash), bytes);
    });

    test('a rejoin keeps a swept picture this device never held, and still '
        'sends its notes up', () async {
      final (_, two, id, swept, _) = await shared();
      final written = two.notes.create(body: 'Written on two').id;

      two.state.beginRejoin(2);
      await two.sync.syncNow();
      await settle(server);

      expect(two.notes.byId(id)!.attachments.single.attachmentId, swept);
      expect(two.state.owesRejoin, isFalse);
      expect(two.sync.status, isNot(SyncStatus.failed));
      expect(server.rows.containsKey(written), isTrue);
    });

    test('a rejoin asks about attachments a hundred at a time', () async {
      final one = Device(server, name: 'one', dir: await dirFor('one'));
      addTearDown(one.dispose);
      await one.boot();
      final id = one.notes.create().id;
      final refs = [
        for (var i = 0; i < 250; i++)
          fileRef(
            i.toRadixString(16).padLeft(64, '0'),
            10,
          ).copyWith(offset: i, attachmentId: 'gone-$i'),
      ];
      one.notes.updateDocument(id, anchor * 250, const [], refs);

      expect(await one.imageSync.forgetSwept(one.notes.notes), isTrue);
      expect(server.urlBatches, [100, 100, 50]);
      expect(one.notes.byId(id)!.attachments.map((ref) => ref.attachmentId), [
        for (var i = 0; i < 250; i++) 'gone-$i',
      ]);
    });
  });

  test('a video uses the same encrypted quota and sync path', () async {
    final one = Device(server, name: 'one', dir: await dirFor('one'));
    final two = Device(server, name: 'two', dir: await dirFor('two'));
    addTearDown(one.dispose);
    addTearDown(two.dispose);
    await one.boot();
    await two.boot();

    final bytes = picture(9);
    final hash = await one.images.put(bytes, extension: '.mp4');
    final note = one.notes.create();
    one.notes.updateDocument(note.id, anchor, const [], [
      NoteVideoRef(
        offset: 0,
        hash: hash,
        key: randomKey(),
        mime: 'video/mp4',
        bytes: bytes.length,
        width: 1920,
        height: 1080,
        durationMs: 95000,
      ),
    ]);

    await one.sync.syncNow();
    await settle(server);
    await two.sync.syncNow();

    final arrived = two.notes.notes.single.attachments.single as NoteVideoRef;
    expect(arrived.attachmentId, isNotNull);
    expect(server.storageUsed[one.api.userId], greaterThan(bytes.length));
    expect(await two.imageSync.fetch(hash), bytes);
    expect((await two.images.fileFor(hash))!.path, endsWith('.mp4'));
  });

  test('a recording reaches the other device, and plays there', () async {
    // What was broken: a recording made on the phone synced to the desktop as
    // a chip whose play button did nothing, because nothing ever asked for
    // its audio. The ref arrived; the bytes never followed.
    final one = Device(server, name: 'one', dir: await dirFor('one'));
    final two = Device(server, name: 'two', dir: await dirFor('two'));
    addTearDown(one.dispose);
    addTearDown(two.dispose);
    await one.boot();
    await two.boot();

    final bytes = picture(12);
    final hash = await one.images.put(
      bytes,
      extension: NoteVoiceRef.voiceExtension,
    );
    final note = one.notes.create();
    one.notes.updateDocument(note.id, anchor, const [], [
      NoteVoiceRef(
        offset: 0,
        hash: hash,
        key: randomKey(),
        bytes: bytes.length,
        durationMs: 4736,
      ),
    ]);

    await one.sync.syncNow();
    await settle(server);
    await two.sync.syncNow();

    final arrived = two.notes.notes.single.attachments.single as NoteVoiceRef;
    expect(arrived.attachmentId, isNotNull);
    expect(await two.images.has(hash), isFalse);

    final file = await openRecording(
      hash,
      blobs: two.images,
      fetch: two.imageSync.fetch,
    );
    // Kept as .m4a, or iOS holds a file it will not decode.
    expect(file!.path, endsWith('.m4a'));
    expect(await file.readAsBytes(), bytes);
  });

  test('reports attachment upload progress to the media tile', () async {
    final one = Device(server, name: 'one', dir: await dirFor('one'));
    addTearDown(one.dispose);
    await one.boot();

    final bytes = picture(10);
    final hash = await one.images.put(bytes);
    final note = one.notes.create();
    one.notes.updateDocument(note.id, anchor, const [], [
      NoteImageRef(
        offset: 0,
        hash: hash,
        key: randomKey(),
        mime: 'image/png',
        width: 64,
        height: 64,
        bytes: bytes.length,
      ),
    ]);
    final progress = one.imageSync.progressFor(hash);
    final values = <double?>[];
    progress.addListener(() => values.add(progress.value));

    final uploaded = await one.imageSync.upload(one.notes.byId(note.id)!);

    expect(values, isNotEmpty);
    expect(values.first, 0);
    expect(values.last, 1);
    expect(uploaded.attachments.single.isUploaded, isTrue);
  });

  test(
    'a preparing image is never uploaded as the finished attachment',
    () async {
      final one = Device(server, name: 'one', dir: await dirFor('one'));
      addTearDown(one.dispose);
      await one.boot();

      final bytes = picture(11);
      final hash = await one.images.put(bytes);
      final note = one.notes.create();
      one.notes.updateDocument(note.id, anchor, const [], [
        NoteImageRef(
          offset: 0,
          hash: hash,
          key: randomKey(),
          mime: 'image/png',
          width: 64,
          height: 64,
          bytes: bytes.length,
          isPreparing: true,
          previewBytes: bytes,
        ),
      ]);

      final pending = one.notes.byId(note.id)!;
      final uploaded = await one.imageSync.upload(pending);

      expect(identical(uploaded, pending), isTrue);
      expect(server.blobs, isEmpty);
      expect(server.attachments, isEmpty);
      expect(one.imageSync.progressFor(hash).value, isNull);
    },
  );

  test('a note still syncs when its picture will not fit', () async {
    server.storageQuota = 8;
    final one = Device(server, name: 'one', dir: await dirFor('one'));
    addTearDown(one.dispose);
    await one.boot();

    final bytes = picture(2);
    final hash = await one.images.put(bytes);
    final id = one.notes.create().id;
    one.notes.updateDocument(id, 'over quota\n$anchor', const [], [
      NoteImageRef(
        offset: 11,
        hash: hash,
        key: randomKey(),
        mime: 'image/png',
        width: 64,
        height: 64,
        bytes: bytes.length,
      ),
    ]);

    await one.sync.syncNow();
    await settle(server);

    // The words wait for the picture: an op that described a picture nobody
    // could ask for would be worse than a note that is late. Nothing is
    // lost — the note is still here, still dirty, still on disk.
    expect(one.notes.notes.single.isDirty, isTrue);
    expect(server.blobs, isEmpty);
    expect(server.rows, isEmpty);
    expect(one.notes.notes.single.attachments.single.isUploaded, isFalse);

    // And both go up on the next pass once there is room. The edit is made
    // after the anchor so its offset is unchanged: moving a placeholder
    // without rebasing the refs is what deleting an image looks like.
    server.storageQuota = 1 << 20;
    one.clock = one.clock.add(const Duration(minutes: 1));
    one.notes.updateDocument(id, 'over quota\n$anchor and then not', const []);
    await one.sync.syncNow();
    await settle(server);
    expect(server.blobs, hasLength(1));
    expect(one.notes.notes.single.attachments.single.isUploaded, isTrue);
    expect(one.notes.notes.single.isDirty, isFalse);
    expect(server.rows, hasLength(1));
  });

  test('a note waits to sync while a pasted picture is downloading', () async {
    final one = Device(server, name: 'one', dir: await dirFor('one'));
    addTearDown(one.dispose);
    await one.boot();

    final id = one.notes.create().id;
    final key = randomKey();
    one.notes.updateDocument(id, 'photo\n$anchor', const [], [
      NoteImageRef(
        offset: 6,
        hash: BlobStore.hashOf(
          Uint8List.fromList('https://example.com/p.png'.codeUnits),
        ),
        key: key,
        mime: 'image/png',
        width: 4,
        height: 3,
        bytes: 0,
        isPreparing: true,
        src: 'https://example.com/p.png',
      ),
    ]);

    await one.sync.syncNow();
    await settle(server);

    final waiting = one.notes.notes.single;
    expect(waiting.isDirty, isTrue);
    expect((waiting.attachments.single as NoteImageRef).src, isNotNull);
    expect(server.rows, isEmpty);
    expect(server.blobs, isEmpty);

    final bytes = picture(5);
    final hash = await one.images.put(bytes);
    one.clock = one.clock.add(const Duration(minutes: 1));
    one.notes.updateDocument(id, 'photo\n$anchor arrived', const [], [
      NoteImageRef(
        offset: 6,
        hash: hash,
        key: key,
        mime: 'image/png',
        width: 64,
        height: 64,
        bytes: bytes.length,
      ),
    ]);
    await one.sync.syncNow();
    await settle(server);

    expect(server.blobs, hasLength(1));
    expect(server.rows, hasLength(1));
    expect(one.notes.notes.single.isDirty, isFalse);
    expect(one.notes.notes.single.attachments.single.isUploaded, isTrue);
  });

  test('a pasted picture that could not be fetched syncs as its address, and '
      'the device that fetches it later uploads it for all of them', () async {
    final one = Device(server, name: 'one', dir: await dirFor('one'));
    final two = Device(server, name: 'two', dir: await dirFor('two'));
    addTearDown(one.dispose);
    addTearDown(two.dispose);
    await one.boot();
    await two.boot();

    const address = 'https://example.com/p.png';
    final id = one.notes.create().id;
    final key = randomKey();
    one.notes.updateDocument(id, 'photo\n$anchor', const [], [
      NoteImageRef(
        offset: 6,
        hash: BlobStore.hashOf(Uint8List.fromList(address.codeUnits)),
        key: key,
        mime: 'image/png',
        width: 360,
        height: 240,
        bytes: 0,
        src: address,
      ),
    ]);
    await one.sync.syncNow();
    await settle(server);

    // The words go at once, and nothing is uploaded: there is nothing yet.
    expect(one.notes.notes.single.isDirty, isFalse);
    expect(server.rows, hasLength(1));
    expect(server.blobs, isEmpty);

    await two.sync.syncNow();
    final arrived = two.notes.notes.single.attachments.single as NoteImageRef;
    expect(arrived.src, address);
    expect(arrived.attachmentId, isNull);
    expect((arrived.width, arrived.height), (360, 240));

    // What Retry publishes there once the download works: the picture as
    // the note's own, under the same key.
    final bytes = picture(7);
    final hash = await two.images.put(bytes);
    two.clock = two.clock.add(const Duration(minutes: 1));
    two.notes.updateAttachment(
      id,
      arrived.hash,
      (current) => NoteImageRef(
        offset: current.offset,
        hash: hash,
        key: key,
        mime: 'image/png',
        width: 64,
        height: 64,
        bytes: bytes.length,
      ),
      key: key,
      touch: true,
    );
    await two.sync.syncNow();
    await settle(server);
    expect(server.blobs, hasLength(1));
    expect(two.notes.notes.single.isDirty, isFalse);

    await one.sync.syncNow();
    final fetched = one.notes.notes.single.attachments.single as NoteImageRef;
    expect(fetched.src, isNull);
    expect(fetched.hash, hash);
    expect(fetched.isUploaded, isTrue);
    expect(await one.imageSync.fetch(hash), bytes);
  });

  test('one picture in two notes is downloaded once', () async {
    final one = Device(server, name: 'one', dir: await dirFor('one'));
    final two = Device(server, name: 'two', dir: await dirFor('two'));
    addTearDown(one.dispose);
    addTearDown(two.dispose);
    await one.boot();
    await two.boot();

    final bytes = picture(3);
    final hash = await one.images.put(bytes);
    final key = randomKey();
    NoteAttachmentRef ref(int offset) => NoteImageRef(
      offset: offset,
      hash: hash,
      key: key,
      mime: 'image/png',
      width: 64,
      height: 64,
      bytes: bytes.length,
    );

    for (final title in ['first', 'second']) {
      final id = one.notes.create().id;
      one.notes.updateDocument(id, '$title\n$anchor', const [], [
        ref(title.length + 1),
      ]);
    }
    await one.sync.syncNow();
    await settle(server);
    await two.sync.syncNow();

    final before = server.blobs.length;
    final results = await Future.wait([
      two.imageSync.fetch(hash),
      two.imageSync.fetch(hash),
    ]);
    expect(results, [bytes, bytes]);
    expect(server.blobs.length, before);
  });

  test(
    'a transient mobile download retries inside the same image load',
    () async {
      final one = Device(server, name: 'one', dir: await dirFor('one'));
      final two = Device(
        server,
        name: 'two',
        dir: await dirFor('two'),
        apiFor: (server, device) =>
            FailsFirstDownloadOnce(server, device: device),
      );
      addTearDown(one.dispose);
      addTearDown(two.dispose);
      await one.boot();
      await two.boot();

      final bytes = picture(6);
      final hash = await one.images.put(bytes);
      final note = one.notes.create();
      one.notes.updateDocument(note.id, anchor, const [], [
        NoteImageRef(
          offset: 0,
          hash: hash,
          key: randomKey(),
          mime: 'image/png',
          width: 900,
          height: 600,
          bytes: bytes.length,
        ),
      ]);
      await one.sync.syncNow();
      await settle(server);
      await two.sync.syncNow();

      expect(await two.imageSync.fetch(hash), bytes);
      expect((two.api as FailsFirstDownloadOnce).attempts, 2);
    },
  );

  test(
    'a failed thumbnail resumes without uploading the full image twice',
    () async {
      final one = Device(
        server,
        name: 'one',
        dir: await dirFor('one'),
        apiFor: (server, device) =>
            FailsSecondAttachmentOnce(server, device: device),
      );
      addTearDown(one.dispose);
      await one.boot();

      final full = picture(4);
      final thumbnail = picture(5);
      final fullHash = await one.images.put(full);
      final thumbHash = await one.images.put(thumbnail);
      final note = one.notes.create();
      one.notes.updateDocument(note.id, anchor, const [], [
        NoteImageRef(
          offset: 0,
          hash: fullHash,
          thumbHash: thumbHash,
          key: randomKey(),
          mime: 'image/png',
          width: 1200,
          height: 800,
          bytes: full.length,
        ),
      ]);

      final first = await one.imageSync.upload(one.notes.byId(note.id)!);
      final partial = first.attachments.single as NoteImageRef;
      expect(partial.attachmentId, isNotNull);
      expect(partial.thumbId, isNull);
      expect(server.attachments, hasLength(1));

      final second = await one.imageSync.upload(first);
      final complete = second.attachments.single as NoteImageRef;
      expect(complete.attachmentId, partial.attachmentId);
      expect(complete.thumbId, isNotNull);
      expect(server.attachments, hasLength(2));
    },
  );
}
