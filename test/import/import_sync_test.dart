import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/import/import_model.dart';
import 'package:kapy_notes/import/import_writer.dart';

import '../sync/fake_server.dart';
import '../sync/sync_service_test.dart' show Device;

/// What the server refuses, from `packages/contract/src/ops.ts`.
const _opMaxBytes = 64 * 1024;
const _snapshotMaxBytes = 4 * 1024 * 1024;
const _opsPushMax = 100;

String _body(int bytes) {
  final line = 'A line of an imported note, long enough to count. ';
  final out = StringBuffer();
  var i = 0;
  while (out.length < bytes) {
    out.write('${i++}: $line\n');
  }
  return out.toString();
}

void main() {
  late FakeServer server;

  setUp(() => server = FakeServer());

  test(
    'a note imported with a 200 KB body syncs whole, within the caps',
    () async {
      final big = _body(200 * 1024);
      final device = Device(server, name: 'a');
      await device.boot();
      await device.sync.syncNow();

      final read = ImportRead(
        app: ImportApp.other,
        notes: [
          ImportedNote(
            key: 'big',
            content: ImportedContent(text: big),
            createdAt: DateTime.utc(2024),
            updatedAt: DateTime.utc(2024, 2),
          ),
          ImportedNote(
            key: 'small',
            content: const ImportedContent(text: 'Small'),
            createdAt: DateTime.utc(2024),
            updatedAt: DateTime.utc(2024, 2),
          ),
        ],
      );
      final plan = ImportPlan.of(read, device.notes, maxFileBytes: 1 << 20);
      final result = await writeImport(plan, notes: device.notes);
      expect(result.made, hasLength(2));
      expect(device.notes.dirtyNotes, hasLength(2));

      await device.sync.syncNow();
      await settle(server);

      expect(server.refusals, isEmpty, reason: 'nothing was refused');
      expect(device.sync.lastError, isNull);
      expect(device.sync.pendingCount, 0, reason: 'nothing left queued');
      expect(device.notes.dirtyNotes, isEmpty, reason: 'nothing dropped');

      final space = device.personalId;
      final ops = server.opsIn(space).where((op) => !op.isMarker).toList();
      final snaps = server.snapshotsIn(space).values.toList();
      expect(ops.length, lessThanOrEqualTo(_opsPushMax));
      for (final op in ops) {
        expect(op.payload.cipherText.length, lessThanOrEqualTo(_opMaxBytes));
      }
      for (final snap in snaps) {
        expect(
          snap.payload.cipherText.length,
          lessThanOrEqualTo(_snapshotMaxBytes),
        );
      }
      expect(
        snaps,
        hasLength(2),
        reason: 'each new note is seeded as a snapshot',
      );
      expect(
        snaps
            .map((s) => s.payload.cipherText.length)
            .reduce((a, b) => a > b ? a : b),
        greaterThan(utf8.encode(big).length),
        reason:
            'the 200 KB body is in a snapshot, which has its own, larger cap',
      );

      final other = Device(server, name: 'b');
      await other.boot();
      await other.goLive();
      expect(other.bodies, contains(big));
      expect(other.bodies, contains('Small'));
      device.dispose();
      other.dispose();
    },
  );
}
