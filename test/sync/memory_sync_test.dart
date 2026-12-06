import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/sync/sync_api.dart';

import 'fake_server.dart';
import 'record_device.dart';

void main() {
  late FakeServer server;

  setUp(() => server = FakeServer());

  Map<String, ({WireTaskRecord record, int seq})> stored() =>
      server.tasks['user-1'] ?? {};

  Future<void> passes(List<Device> devices) async {
    for (final d in devices) {
      await d.pass();
    }
  }

  void later(Device d) => d.clock = d.clock.add(const Duration(seconds: 1));

  List<String> remembered(Device d) => [
    for (final memory in d.memories.all) memory.text.v,
  ];

  test('a memory, an edit and a forget reach the other device', () async {
    final laptop = Device(server, name: 'laptop');
    final phone = Device(server, name: 'phone');
    await laptop.boot();
    await phone.boot();

    final saved = laptop.memories.remember('Gunjan is my colleague').saved!;
    await passes([laptop, phone]);
    expect(remembered(phone), ['Gunjan is my colleague']);
    final row = stored()[saved.id]!;
    expect(row.record.payload, isNotNull);
    expect(
      String.fromCharCodes(row.record.payload!.cipherText),
      isNot(contains('Gunjan')),
      reason: 'sealed: the server cannot read it',
    );

    later(phone);
    phone.memories.edit(saved.id, 'Gunjan is my manager');
    await passes([phone, laptop]);
    expect(remembered(laptop), ['Gunjan is my manager']);

    later(laptop);
    laptop.memories.forget([saved.id]);
    await passes([laptop, phone]);
    expect(phone.memories.all, isEmpty);
    expect(stored()[saved.id]!.record.deletedAt, isNotNull);

    laptop.dispose();
    phone.dispose();
  });

  test(
    'two devices editing the same memory settle on the later edit',
    () async {
      final laptop = Device(server, name: 'laptop');
      final phone = Device(server, name: 'phone');
      await laptop.boot();
      await phone.boot();
      final saved = laptop.memories.remember('I live in Pune').saved!;
      await passes([laptop, phone]);

      later(laptop);
      laptop.memories.edit(saved.id, 'I live in Mumbai');
      later(phone);
      later(phone);
      phone.memories.edit(saved.id, 'I live in Dehradun');
      await passes([laptop, phone, laptop]);
      expect(remembered(laptop), ['I live in Dehradun']);
      expect(remembered(phone), ['I live in Dehradun']);
      laptop.dispose();
      phone.dispose();
    },
  );

  test('Forget everything forgets on every device', () async {
    final laptop = Device(server, name: 'laptop');
    final phone = Device(server, name: 'phone');
    await laptop.boot();
    await phone.boot();
    laptop.memories
      ..remember('Keep answers short')
      ..remember('Gunjan is my colleague');
    await passes([laptop, phone]);
    expect(phone.memories.all, hasLength(2));
    later(phone);
    phone.memories.forgetAll();
    await passes([phone, laptop]);
    expect(laptop.memories.all, isEmpty);
    laptop.dispose();
    phone.dispose();
  });

  test(
    'a build from before memories shows nothing and never sends one',
    () async {
      final newer = Device(server, name: 'laptop');
      final older = Device(server, name: 'phone', withMemories: false);
      await newer.boot();
      await older.boot();
      final saved = newer.memories.remember('Keep answers short').saved!;
      final note = newer.notes.create(body: 'Rooftop plan\n- [ ] Order panels');
      await passes([newer, older]);
      expect(older.notes.byId(note.id), isNotNull);
      expect(older.memories.all, isEmpty, reason: 'not read by an older build');
      final kept = (older.store.data['tags.v1'] as Map)['unknown'] as List;
      expect(
        {for (final entry in kept) (entry as Map)['id']},
        contains(saved.id),
        reason: 'kept by id and time alone',
      );

      final before = stored()[saved.id]!.seq;
      older.notes.create(body: 'Another note');
      server.taskPushes.clear();
      await older.pass();
      expect(server.taskPushes.expand((ids) => ids), isNot(contains(saved.id)));
      expect(stored()[saved.id]!.seq, before);
      newer.dispose();
      older.dispose();
    },
  );

  test('memories sync without the plan chats need, and say so', () async {
    final laptop = Device(server, name: 'laptop')..pro = false;
    final phone = Device(server, name: 'phone')..pro = false;
    await laptop.boot();
    await phone.boot();
    expect(laptop.memories.syncing, isTrue);

    laptop.memories.remember('Keep answers short');
    await passes([laptop, phone]);
    expect(remembered(phone), ['Keep answers short']);

    laptop.dispose();
    phone.dispose();
    expect(laptop.memories.syncing, isFalse, reason: 'signed out');
  });

  test('a memory made while signed out goes up once signed in', () async {
    final laptop = Device(server, name: 'laptop');
    await laptop.boot();
    laptop.memories.remember('My name is Sanjay');
    expect(laptop.memories.owes, isTrue);
    await laptop.pass();
    expect(laptop.memories.owes, isFalse);
    expect(
      stored().values.where((row) => row.record.payload != null),
      isNotEmpty,
    );
    laptop.dispose();
  });
}
