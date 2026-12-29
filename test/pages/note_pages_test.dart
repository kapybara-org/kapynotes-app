import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/pages/note_pages.dart';
import 'package:kapy_notes/pages/page_box.dart';
import 'package:kapy_notes/pages/page_builder.dart';
import 'package:kapy_notes/pages/page_document.dart';
import 'package:kapy_notes/sync/sync_api.dart'
    show SyncRefusedException, SyncTransientException;

import '../support/sharing_devices.dart';
import '../sync/fake_server.dart';

void main() {
  late FakeServer server;
  late Device alice;
  late Device alicesPhone;
  late Device bob;

  setUp(() async {
    server = FakeServer();
    alice = Device(server, userId: 'user-1', device: 'a');
    alicesPhone = Device(server, userId: 'user-1', device: 'a2');
    bob = Device(server, userId: 'user-2', device: 'b');
    await alice.boot();
  });

  tearDown(() {
    alice.dispose();
    alicesPhone.dispose();
    bob.dispose();
  });

  /// A plain draft of [note], with one picture made of [picture]'s bytes.
  PageDraftMaker drafted(Note note, {List<int> picture = const [1, 2, 3]}) =>
      ({required id, required update}) async => PageDraft(
        document: PageDocument(
          id: id,
          update: update,
          kind: PageKind.note,
          title: note.title,
          sender: 'Alice',
          updatedAt: DateTime.utc(2026, 12, 29, 12, 10),
          meeting: null,
          blocks: [
            PageParagraph([PageRun(note.body)]),
            const PagePictureBlock(0),
          ],
          pictures: const [],
        ),
        pictures: [PagePictureBytes(Uint8List.fromList(picture), 8, 8)],
        leftOut: PageLeftOut.none,
      );

  /// What a reader's browser opens from [link]: the document, under the key
  /// after the #.
  Future<PageDocument?> read(Uri link) async {
    final id = link.pathSegments.last;
    final page = server.pages[id]!;
    return openPageDocument(
      page.document!,
      PageKey.fromLink(link.fragment)!,
      id: id,
    );
  }

  test(
    'a page is made when asked, sealed, and opens from its link alone',
    () async {
      final note = alice.notes.create(body: 'Lisbon trip\nPack light.');
      expect(server.pages, isEmpty);

      final link = await alice.pages.make(
        note,
        kind: PageKind.note,
        draft: drafted(note),
      );

      expect(link.host, 'kapynotes.com');
      expect(link.path, startsWith('/n/'));
      expect(link.fragment, hasLength(43));
      final page = server.pages[link.pathSegments.last]!;
      // The server holds sealed bytes and nothing it could read the note by.
      expect(
        utf8.decode(page.document!.cipherText, allowMalformed: true),
        isNot(contains('Lisbon')),
      );
      expect(page.pictures, hasLength(1));
      expect(page.noteId, note.id);
      final opened = await read(link);
      expect(opened!.title, 'Lisbon trip');
      expect(opened.pictures, hasLength(1));
      expect(
        await openPagePicture(
          page.pictures[0]!,
          PageKey.fromLink(link.fragment)!,
          sha256: opened.pictures[0].sha256,
        ),
        [1, 2, 3],
      );
      expect(alice.pages.pageOf(note.id)!.link, link);
    },
  );

  test('the account\'s other device copies the same link', () async {
    final note = alice.notes.create(body: 'Lisbon trip');
    final link = await alice.pages.make(
      note,
      kind: PageKind.note,
      draft: drafted(note),
    );
    await alicesPhone.pages.refresh();
    expect(alicesPhone.pages.pageOf(note.id)!.link, link);
  });

  test('a key the server moved to another page opens nothing', () async {
    final one = alice.notes.create(body: 'One');
    final two = alice.notes.create(body: 'Two');
    final first = await alice.pages.make(
      one,
      kind: PageKind.note,
      draft: drafted(one),
    );
    final second = await alice.pages.make(
      two,
      kind: PageKind.note,
      draft: drafted(two),
    );
    final a = server.pages[first.pathSegments.last]!;
    final b = server.pages[second.pathSegments.last]!;
    final swap = a.ownerKey;
    a.ownerKey = b.ownerKey;
    b.ownerKey = swap;
    await alicesPhone.pages.refresh();
    expect(alicesPhone.pages.pageOf(one.id)!.link, isNull);
    expect(alicesPhone.pages.pageOf(two.id)!.link, isNull);
  });

  test('a key moved from a switched-off page onto the same note\'s new page '
      'opens nothing', () async {
    final note = alice.notes.create(body: 'Lisbon trip');
    final first = await alice.pages.make(
      note,
      kind: PageKind.note,
      draft: drafted(note),
    );
    final old = server.pages[first.pathSegments.last]!.ownerKey;
    await alice.pages.switchOff(note.id);
    final second = await alice.pages.make(
      note,
      kind: PageKind.note,
      draft: drafted(note),
    );
    server.pages[second.pathSegments.last]!.ownerKey = old;
    await alicesPhone.pages.refresh();
    expect(alicesPhone.pages.pageOf(note.id)!.link, isNull);
  });

  test('a page the server files under another note opens nothing', () async {
    final one = alice.notes.create(body: 'One');
    final two = alice.notes.create(body: 'Two');
    final link = await alice.pages.make(
      one,
      kind: PageKind.note,
      draft: drafted(one),
    );
    final page = server.pages[link.pathSegments.last]!;
    server.pages[page.id] =
        FakePage(
            id: page.id,
            userId: page.userId,
            spaceId: page.spaceId,
            noteId: two.id,
            kind: page.kind,
            createdAt: page.createdAt,
          )
          ..updatedAt = page.updatedAt
          ..document = page.document
          ..ownerKey = page.ownerKey
          ..pictures = page.pictures;
    await alicesPhone.pages.refresh();
    expect(alicesPhone.pages.pageOf(two.id)!.link, isNull);
    expect(alicesPhone.pages.pageOf(one.id), isNull);
  });

  test('Update keeps the link and the key, counts one more, and sends only '
      'the pictures that changed', () async {
    final note = alice.notes.create(body: 'Quote\n£400');
    final link = await alice.pages.make(
      note,
      kind: PageKind.note,
      draft: drafted(note),
    );
    final pictures = server.calls.where((c) => c == 'pages.picture').length;

    await alice.pages.update(note, draft: drafted(note));
    var opened = await read(link);
    expect(opened!.update, 1);
    expect(
      server.calls.where((c) => c == 'pages.picture').length,
      pictures,
      reason: 'the same picture stays where it is',
    );
    expect(alice.pages.pageOf(note.id)!.link, link);

    await alice.pages.update(note, draft: drafted(note, picture: [9, 9]));
    opened = await read(link);
    expect(opened!.update, 2);
    expect(
      server.calls.where((c) => c == 'pages.picture').length,
      pictures + 1,
    );
  });

  test('a picture left by an Update that failed is never taken by the next '
      'one, on this device or another', () async {
    final note = alice.notes.create(body: 'Quote\n£400');
    final link = await alice.pages.make(
      note,
      kind: PageKind.note,
      draft: drafted(note),
    );
    server
      ..failNext = const SyncTransientException('offline')
      ..failAfter = 1;
    await expectLater(
      alice.pages.update(note, draft: drafted(note, picture: [9, 9])),
      throwsA(isA<SyncTransientException>()),
    );
    expect(await read(link), isNotNull, reason: 'the page is as it was');

    await alice.sync.syncNow();
    await alicesPhone.boot();
    await alicesPhone.pages.refresh();
    final same = alicesPhone.notes.byId(note.id)!;
    await alicesPhone.pages.update(same, draft: drafted(same));
    final opened = await read(link);
    expect(opened!.update, 1);
    final page = server.pages[link.pathSegments.last]!;
    expect(pagePictureHash(page.pictures[0]!), opened.pictures.single.sha256);
  });

  test('Switch off stops the link, and a new page is a new link', () async {
    final note = alice.notes.create(body: 'Lisbon trip');
    final first = await alice.pages.make(
      note,
      kind: PageKind.note,
      draft: drafted(note),
    );
    await alice.pages.switchOff(note.id);
    expect(alice.pages.pageOf(note.id), isNull);
    expect(server.pages[first.pathSegments.last]!.off, isTrue);
    expect(server.pages[first.pathSegments.last]!.document, isNull);

    final second = await alice.pages.make(
      note,
      kind: PageKind.note,
      draft: drafted(note),
    );
    expect(second.pathSegments.last, isNot(first.pathSegments.last));
    expect(second.fragment, isNot(first.fragment));
  });

  test('hidden or trashed notes are never made pages', () async {
    final note = alice.notes.create(body: 'Diary');
    alice.notes.hide(note.id);
    await expectLater(
      alice.pages.make(
        alice.notes.byId(note.id)!,
        kind: PageKind.note,
        draft: drafted(note),
      ),
      throwsA(isA<PageGone>()),
    );
    expect(server.pages, isEmpty);
  });

  test('the safety net switches off a page whose note is hidden, in the '
      'trash or gone, and says why', () async {
    final hidden = alice.notes.create(body: 'Hidden');
    final kept = alice.notes.create(body: 'Kept');
    final gone = alice.notes.create(body: 'Gone');
    for (final note in [hidden, kept, gone]) {
      await alice.pages.make(note, kind: PageKind.note, draft: drafted(note));
    }
    alice.notes.hide(hidden.id);
    alice.notes.delete(gone.id);

    final went = await alice.pages.switchOffStray(alice.notes);

    expect(
      went,
      containsAll([
        (hidden.id, PageOffReason.hidden),
        (gone.id, PageOffReason.deleted),
      ]),
    );
    expect(alice.pages.pageOf(kept.id), isNotNull);
    expect(alice.pages.pageOf(hidden.id), isNull);
    expect(
      server.pages.values.where((page) => !page.off).map((page) => page.noteId),
      [kept.id],
    );
  });

  test('what a toast adds when notes leave with their pages', () {
    String? line(int notes, int pages, {bool offline = false}) =>
        pagesOffLine(notes: notes, pages: pages, offline: offline);
    expect(line(1, 0), isNull);
    expect(line(3, 0), isNull);
    expect(line(1, 1), 'Its page is off now.');
    expect(
      line(1, 1, offline: true),
      'Its page goes off as soon as you’re online.',
    );
    expect(line(3, 1), '1 page is off now.');
    expect(line(3, 2), '2 pages are off now.');
    expect(
      line(3, 2, offline: true),
      '2 pages go off as soon as you’re online.',
    );
  });

  test('calls while a pass runs share one more look', () async {
    final hidden = alice.notes.create(body: 'Hidden');
    await alice.pages.make(hidden, kind: PageKind.note, draft: drafted(hidden));
    alice.notes.hide(hidden.id);

    final first = alice.pages.switchOffStray(alice.notes);
    final again = [
      for (var i = 0; i < 5; i++) alice.pages.switchOffStray(alice.notes),
    ];
    expect(again.every((call) => identical(call, again.first)), isTrue);
    expect(identical(first, again.first), isFalse);

    expect(await first, [(hidden.id, PageOffReason.hidden)]);
    expect(await again.first, isEmpty);
    expect(alice.pages.pageOf(hidden.id), isNull);
  });

  test(
    'pages switched off for everyone leave nothing made, and say so',
    () async {
      server.pagesOn = false;
      final note = alice.notes.create(body: 'Lisbon trip');
      await expectLater(
        alice.pages.make(note, kind: PageKind.note, draft: drafted(note)),
        throwsA(isA<PagesOff>()),
      );
      expect(alice.pages.on, isFalse);
      expect(alice.pages.limits!.allowed, isFalse);
      expect(server.pages, isEmpty);
    },
  );

  test('pages switched off between reading the limits and making one drop '
      'the row', () async {
    await alice.pages.refresh();
    expect(alice.pages.on, isTrue);
    server.pagesOn = false;
    final note = alice.notes.create(body: 'Lisbon trip');
    await expectLater(
      alice.pages.make(note, kind: PageKind.note, draft: drafted(note)),
      throwsA(isA<PagesOff>()),
    );
    expect(alice.pages.on, isFalse);
  });

  test(
    'a page already out can still be switched off while pages are off',
    () async {
      final note = alice.notes.create(body: 'Lisbon trip');
      await alice.pages.make(note, kind: PageKind.note, draft: drafted(note));
      server.pagesOn = false;
      await alice.pages.refresh();
      expect(alice.pages.on, isFalse);
      expect(alice.pages.pageOf(note.id), isNotNull);
      await alice.pages.switchOff(note.id);
      expect(alice.pages.pageOf(note.id), isNull);
    },
  );

  test('a limit says which, and how much is left', () async {
    server.pageRefusal = const SyncRefusedException(409, 'page-limit', {
      'error': 'page-limit',
      'limit': 'live',
      'max': 50,
      'left': 0,
    });
    final note = alice.notes.create(body: 'Lisbon trip');
    await expectLater(
      alice.pages.make(note, kind: PageKind.note, draft: drafted(note)),
      throwsA(
        isA<PageLimitReached>()
            .having((r) => r.limit, 'limit', 'live')
            .having((r) => r.max, 'max', 50),
      ),
    );
  });

  test('a note too big for a page is refused before anything leaves', () async {
    final note = alice.notes.create(body: 'Big');
    final calls = server.calls.length;
    await expectLater(
      alice.pages.make(
        note,
        kind: PageKind.note,
        draft: drafted(note, picture: List.filled(1600 * 1024, 7)),
      ),
      throwsA(isA<PageTooBig>()),
    );
    // Only the id was asked for, then let go: no bytes went.
    expect(
      server.calls
          .skip(calls)
          .where((c) => c != 'pages.create' && c != 'pages.delete'),
      isEmpty,
    );
    await pumpEventQueue();
    expect(server.pages.values.every((page) => page.off), isTrue);
    expect(alice.pages.pageOf(note.id), isNull);
  });

  test('someone else\'s page is not theirs to update or switch off', () async {
    final note = alice.notes.create(body: 'Lisbon trip');
    final link = await alice.pages.make(
      note,
      kind: PageKind.note,
      draft: drafted(note),
    );
    await bob.boot();
    await bob.pages.refresh();
    expect(bob.pages.pageOf(note.id), isNull);
    final api = FakeApi(server, userId: 'user-2');
    await expectLater(
      api.deletePage(link.pathSegments.last),
      throwsA(isA<SyncRefusedException>()),
    );
    expect(server.pages[link.pathSegments.last]!.off, isFalse);
  });
}
