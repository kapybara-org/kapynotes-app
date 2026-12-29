// The pages safety net as the app wires it (KAP-1080): an unlocked Account
// on the fake server switches a note's page off when the note is hidden,
// put in the trash or deleted, and, when that happened offline, as soon as
// sync is back.
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/pages/note_pages.dart';
import 'package:kapy_notes/pages/page_builder.dart';
import 'package:kapy_notes/pages/page_document.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/sync_api.dart';
import 'package:kapy_notes/sync/sync_service.dart';
import 'package:kapy_notes/sync/sync_state.dart';

import '../sync/fake_server.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'page-safety-net-test.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

/// One device whose network can be taken away: [api] is the one its
/// account talks through.
class _Device {
  _Device(this.server) {
    final store = _MemoryStore();
    notes = NotesStore(store);
    final state = SyncState(store);
    account = Account(
      auth: FakeAuth(),
      syncApi: (_) {
        final api = FakeApi(server, userId: 'user-1')
          ..keyGeneration = () => state.keyGeneration;
        apis.add(api);
        return api;
      },
      keys: KeyStore(InMemorySecureStore()),
      notes: notes,
      state: state,
      store: store,
      tags: TagStore(store),
      tasks: TaskLibrary(
        notes: notes,
        store: store,
        state: state,
        storage: MemoryDocStorage(),
      ),
    );
  }

  final FakeServer server;
  late final NotesStore notes;
  late final Account account;
  final List<FakeApi> apis = [];

  /// Takes this device's network away, or with null gives it back.
  set network(SyncException? down) {
    for (final api in apis) {
      api.failAll = down;
    }
  }

  NotePages get pages => account.pages!;

  Future<void> unlock() async {
    await notes.load();
    await account.restore();
    await account.signIn(email: 'a@b.co', password: 'x');
    await account.createPassphrase('a good passphrase');
    await settle(server);
  }

  /// Makes [note] a page the way Share does, and answers its id.
  Future<String> share(Note note) async {
    await pages.make(
      note,
      kind: PageKind.note,
      draft: ({required id, required update}) async => PageDraft(
        document: PageDocument(
          id: id,
          update: update,
          kind: PageKind.note,
          title: note.title,
          sender: 'Someone',
          updatedAt: DateTime.utc(2026, 12, 29, 12),
          meeting: null,
          blocks: [
            PageParagraph([PageRun(note.body)]),
          ],
          pictures: const [],
        ),
        pictures: const <PagePictureBytes>[],
        leftOut: PageLeftOut.none,
      ),
    );
    return pages.pageOf(note.id)!.id;
  }

  void dispose() => account.dispose();
}

void main() {
  late FakeServer server;
  late _Device d;

  setUp(() async {
    server = FakeServer();
    d = _Device(server);
    addTearDown(d.dispose);
    await d.unlock();
    expect(d.pages.loaded, isTrue);
  });

  bool off(String pageId) => server.pages[pageId]!.off;

  test('hiding a note switches its page off', () async {
    final note = d.notes.create(body: 'Lisbon trip');
    final kept = d.notes.create(body: 'Groceries');
    final page = await d.share(note);
    final keptPage = await d.share(kept);
    final went = d.pages.wentOff.first;

    d.notes.hide(note.id);
    await settle(server);

    expect(off(page), isTrue);
    expect(d.pages.pageOf(note.id), isNull);
    expect(await went, [(note.id, PageOffReason.hidden)]);
    expect(off(keptPage), isFalse);
  });

  test('moving a note to the trash switches its page off', () async {
    final note = d.notes.create(body: 'Lisbon trip');
    final page = await d.share(note);
    final went = d.pages.wentOff.first;

    d.notes.trashAll([note.id]);
    await settle(server);

    expect(off(page), isTrue);
    expect(d.pages.pageOf(note.id), isNull);
    expect(await went, [(note.id, PageOffReason.trashed)]);
  });

  test('deleting a note switches its page off', () async {
    final note = d.notes.create(body: 'Lisbon trip');
    final page = await d.share(note);
    final went = d.pages.wentOff.first;

    d.notes.delete(note.id);
    await settle(server);

    expect(off(page), isTrue);
    expect(d.pages.pageOf(note.id), isNull);
    expect(await went, [(note.id, PageOffReason.deleted)]);
  });

  test(
    'a note hidden offline has its page go off as soon as sync is back',
    () async {
      final note = d.notes.create(body: 'Lisbon trip');
      final page = await d.share(note);

      d.network = const SyncTransientException('offline');
      d.notes.hide(note.id);
      await d.account.sync!.syncNow();
      await settle(server);

      expect(d.account.sync!.status, isNot(SyncStatus.idle));
      expect(off(page), isFalse);
      expect(d.pages.pageOf(note.id), isNotNull);

      d.network = null;
      await d.account.sync!.syncNow();
      await settle(server);

      expect(off(page), isTrue);
      expect(d.pages.pageOf(note.id), isNull);
    },
  );

  test('a device signing in leaves a page alone before its notes arrive, '
      'and switches it off once it puts the note in the trash', () async {
    final note = d.notes.create(body: 'Lisbon trip');
    final page = await d.share(note);
    await d.account.sync!.syncNow();
    await settle(server);

    final other = _Device(server);
    addTearDown(other.dispose);
    await other.notes.load();
    await other.account.restore();
    await other.account.signIn(email: 'a@b.co', password: 'x');
    expect(await other.account.unlock('a good passphrase'), isTrue);
    await settle(server);
    expect(other.notes.byId(note.id), isNotNull);
    expect(other.pages.pageOf(note.id), isNotNull);
    expect(off(page), isFalse);

    other.notes.trashAll([note.id]);
    await settle(server);

    expect(off(page), isTrue);
  });
}
