import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/sync/sync_api.dart';

import 'fake_server.dart';
import 'record_device.dart';

void main() {
  test('a day tabs record an older build wrote is kept untouched, never sent '
      'and never undone by its deletion', () async {
    final server = FakeServer();
    final phone = Device(server, name: 'phone');
    await phone.boot();
    const id = '0195f0d0-aaaa-4bbb-8ccc-dddddddddddd';
    final note = phone.notes.create(body: 'Standup notes').id;
    server.pushTasks('user-1', 'older-build', [
      WireTaskRecord(
        id: id,
        updatedAt: DateTime.utc(2026, 11, 17, 9),
        payload: await sharedVault().sealRaw(
          utf8.encode(
            jsonEncode({
              'kind': 'dayTabs',
              'day': '2026-11-18',
              'tabs': {
                'v': {
                  'order': [note],
                  'pinned': 1,
                },
                'at': 1,
              },
            }),
          ),
          null,
        ),
      ),
    ]);
    final written = server.tasks['user-1']![id]!;
    server.taskPushes.clear();

    await phone.pass();

    final kept = server.tasks['user-1']![id]!;
    expect(kept.seq, written.seq);
    expect(kept.record.updatedAt, written.record.updatedAt);
    expect(kept.record.payload!.cipherText, written.record.payload!.cipherText);
    expect(kept.record.payload!.nonce, written.record.payload!.nonce);
    expect(
      server.taskPushes.expand((ids) => ids),
      isNot(contains(id)),
      reason: 'this build writes nothing for a record it does not know',
    );
    expect(jsonEncode(phone.store.data['tags.v1']), contains(id));
    expect(phone.tags.owed, isEmpty);
    expect(phone.tasks.entries, isEmpty);

    server.pushTasks('user-1', 'older-build', [
      WireTaskRecord(
        id: id,
        updatedAt: DateTime.utc(2026, 11, 17, 10),
        deletedAt: DateTime.utc(2026, 11, 17, 10),
      ),
    ]);
    final deleted = server.tasks['user-1']![id]!;
    server.taskPushes.clear();
    await phone.pass();

    expect(server.tasks['user-1']![id]!.seq, deleted.seq);
    expect(server.tasks['user-1']![id]!.record.deletedAt, isNotNull);
    expect(server.taskPushes.expand((ids) => ids), isNot(contains(id)));
    expect(jsonEncode(phone.store.data['tags.v1']), isNot(contains(id)));
    expect(phone.notes.byId(note), isNotNull);
    phone.dispose();
  });
}
