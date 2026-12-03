import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/import/import_writer.dart';
import 'package:kapy_notes/sync/account.dart';

import '../sync/account_test.dart' show Device;
import '../sync/fake_server.dart';

void main() {
  test('an imported file the server refuses stays in its note, here', () async {
    final server = FakeServer();
    final dir = await Directory.systemTemp.createTemp('import-storage');
    addTearDown(() => dir.delete(recursive: true));
    final d = Device(server, blobs: BlobStore(directory: dir));
    addTearDown(d.dispose);
    await d.boot();
    await d.account.signIn(email: 'a@b.co', password: 'x');
    await d.account.createPassphrase('a good passphrase');
    expect(d.account.state, AccountState.ready);

    final bytes = Uint8List.fromList(List.generate(512, (i) => i & 0xFF));
    final note = ImportedNote(
      key: 'with-file',
      content: ImportedContent(
        text: 'Receipt \uFFFC',
        files: [
          ImportedFilePlace(
            8,
            ImportedFile(
              name: 'receipt.pdf',
              mime: 'application/pdf',
              size: bytes.length,
              read: () async => bytes,
            ),
          ),
        ],
      ),
      createdAt: DateTime.utc(2024),
      updatedAt: DateTime.utc(2024, 2),
    );
    final plan = ImportPlan.of(
      ImportRead(app: ImportApp.other, notes: [note]),
      d.notes,
      maxFileBytes: 1 << 20,
    );

    server.storageQuota = 8;
    await writeImport(plan, notes: d.notes);
    await d.account.sync!.syncNow();
    await settle(server);

    final id = d.notes.importedId('with-file');
    final held = d.notes.byId(id)!;
    expect(held.body, 'Receipt \uFFFC', reason: 'the note is intact');
    expect(held.attachments, hasLength(1));
    expect(held.attachments.single.isUploaded, isFalse);
    expect(
      held.isDirty,
      isTrue,
      reason: 'it waits for room, and is not dropped',
    );
    expect(await d.notes.blobs.has(held.attachments.single.hash), isTrue);
    expect(await d.notes.blobs.read(held.attachments.single.hash), bytes);
    expect(server.blobs, isEmpty);
    expect(server.rows, isEmpty);
    expect(
      d.account.storageFull,
      isA<NoteFileRef>(),
      reason: 'the storage notice is queued for the home page to show',
    );

    server.storageQuota = 1 << 20;
    await d.account.sync!.syncNow();
    await settle(server);
    final sent = d.notes.byId(id)!;
    expect(sent.attachments.single.isUploaded, isTrue);
    expect(sent.isDirty, isFalse);
    expect(server.blobs, hasLength(1));
    expect(await d.notes.blobs.has(sent.attachments.single.hash), isTrue);
  });
}
