import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart' as hashes;
import 'package:flutter/foundation.dart';

import '../data/note.dart';
import '../data/notes_store.dart';
import '../sync/sync_api.dart';
import '../sync/vault.dart';
import 'page_box.dart';
import 'page_builder.dart';
import 'page_document.dart';
import 'page_wire.dart';

/// A page that is out: the note it shows, its link, and what went on it.
class LivePage {
  const LivePage({
    required this.id,
    required this.noteId,
    required this.spaceId,
    required this.kind,
    required this.key,
    required this.updatedAt,
    required this.record,
  });

  final String id;
  final String noteId;
  final String spaceId;
  final PageKind kind;

  /// Null when this account's key can't open what the server keeps for it:
  /// the page can still be switched off, never copied or updated.
  final PageKey? key;

  /// When its document was last put: the "as it was at" of the link row.
  final DateTime? updatedAt;
  final PageRecord? record;

  Uri? get link => key == null ? null : pageLink(id, key!);
}

/// What the account keeps about a page, sealed under its master key as the
/// page's `ownerKey`, so its other devices can copy the link and update it:
/// the ids, the key, the update counter, the meeting's choices and each
/// picture, so an Update reuses what hasn't changed.
class PageRecord {
  const PageRecord({
    required this.pageId,
    required this.noteId,
    required this.key,
    required this.update,
    required this.parts,
    required this.pictures,
  });

  final String pageId;
  final String noteId;
  final PageKey key;
  final int update;
  final MeetingParts? parts;
  final List<PageRecordPicture> pictures;

  Map<String, Object?> toJson() => {
    'pageId': pageId,
    'noteId': noteId,
    'k': key.linkText,
    'update': update,
    if (parts case final parts?)
      'parts': {
        'summary': parts.summary,
        'decisions': parts.decisions,
        'todos': parts.todos,
        'said': parts.said,
      },
    'pictures': [for (final picture in pictures) picture.toJson()],
  };

  /// Null unless it is whole and names [pageId] and [noteId]: the server
  /// can't hand one page's key to another page.
  static PageRecord? fromJson(
    Object? raw, {
    required String pageId,
    required String noteId,
  }) {
    if (raw is! Map ||
        raw['pageId'] != pageId ||
        raw['noteId'] != noteId ||
        raw['k'] is! String) {
      return null;
    }
    final key = PageKey.fromLink(raw['k'] as String);
    final update = raw['update'];
    final parts = raw['parts'];
    final pictures = raw['pictures'];
    if (key == null || update is! int || update < 0 || pictures is! List) {
      return null;
    }
    final read = [for (final p in pictures) PageRecordPicture.fromJson(p)];
    if (read.contains(null)) return null;
    return PageRecord(
      pageId: pageId,
      noteId: noteId,
      key: key,
      update: update,
      parts: parts is Map
          ? MeetingParts(
              summary: parts['summary'] != false,
              decisions: parts['decisions'] != false,
              todos: parts['todos'] != false,
              said: parts['said'] == true,
            )
          : null,
      pictures: read.cast(),
    );
  }
}

/// A picture on a page: the SHA-256 of what it was made from, and what the
/// document names it by, so an Update can leave it where it is.
class PageRecordPicture {
  const PageRecordPicture({required this.source, required this.picture});

  final String source;
  final PagePicture picture;

  Map<String, Object?> toJson() => {'source': source, ...picture.toJson()};

  static PageRecordPicture? fromJson(Object? raw) {
    if (raw is! Map || raw['source'] is! String) return null;
    final picture = PagePicture.fromJson(raw);
    return picture == null
        ? null
        : PageRecordPicture(source: raw['source'] as String, picture: picture);
  }
}

/// Why a page couldn't be made or updated, for Share to say in words.
sealed class PageRefusal implements Exception {
  const PageRefusal();
}

/// Pages are off for everyone: Share leaves the page out.
class PagesOff extends PageRefusal {
  const PagesOff();
}

/// A takedown blocked this account from making pages.
class PagesBlocked extends PageRefusal {
  const PagesBlocked();
}

/// The server wants Pro for pages here.
class PagesNeedPro extends PageRefusal {
  const PagesNeedPro();
}

/// A limit refused: which, its size, and what is left of it.
class PageLimitReached extends PageRefusal {
  const PageLimitReached(this.limit, {required this.max, required this.left});

  /// `live`, `new-per-day`, `updates-per-day`, `page-size` or `pictures`.
  final String limit;
  final int max;
  final int left;
}

/// The note is too big for a page, as this device measures it before
/// anything leaves.
class PageTooBig extends PageRefusal {
  const PageTooBig();
}

/// The page went while this was under way: switched off, taken down, or its
/// note deleted.
class PageGone extends PageRefusal {
  const PageGone({this.removed = false});

  /// Taken down after a report, rather than switched off or never there.
  final bool removed;
}

/// How a note is turned into a page: Share hands this the reading it already
/// has, with the picture bytes on this device.
typedef PageDraftMaker =
    Future<PageDraft> Function({required String id, required int update});

/// The account's pages (KAP-1080): which notes are out as a page, their
/// links, making one, Update and Switch off, and the safety net that
/// switches off any page whose note is hidden, in the trash or gone.
///
/// A page is made only when Copy link or the email is pressed, never by
/// opening Share. Nothing is sent by itself: an Update is pressed too.
class NotePages extends ChangeNotifier {
  NotePages({
    required SyncApi api,
    required Vault vault,
    required String? Function() personalSpace,
    DateTime Function()? now,
  }) : _api = api,
       _vault = vault,
       _personalSpace = personalSpace,
       _now = now ?? DateTime.now;

  final SyncApi _api;
  final Vault _vault;
  final String? Function() _personalSpace;
  final DateTime Function() _now;

  final Map<String, LivePage> _byNote = {};
  WirePageLimits? _limits;
  bool _loaded = false;
  Future<void>? _refreshing;

  /// Whether the list has been read from the server at least once.
  bool get loaded => _loaded;

  /// Null until the server has said; pages are left out until then.
  WirePageLimits? get limits => _limits;

  /// Whether Share offers making a page: the server says pages are on.
  bool get on => _limits?.on ?? false;

  LivePage? pageOf(String noteId) => _byNote[noteId];

  Iterable<LivePage> get all => _byNote.values;

  /// Reads the account's pages and limits again. One read at a time.
  Future<void> refresh() =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<void> _refresh() async {
    final (pages, limits) = await (
      _api.fetchPages(),
      _api.fetchPageLimits(),
    ).wait;
    final read = <String, LivePage>{};
    for (final page in pages) {
      final record = await _open(page);
      read[page.noteId] = LivePage(
        id: page.id,
        noteId: page.noteId,
        spaceId: page.spaceId,
        kind: page.kind,
        key: record?.key,
        updatedAt: page.updatedAt,
        record: record,
      );
    }
    _byNote
      ..clear()
      ..addAll(read);
    _limits = limits;
    _loaded = true;
    notifyListeners();
  }

  Future<PageRecord?> _open(WirePage page) async {
    final box = page.ownerKey;
    if (box == null) return null;
    final clear = await _vault.openRaw(box, null);
    if (clear == null) return null;
    try {
      return PageRecord.fromJson(
        jsonDecode(utf8.decode(clear)),
        pageId: page.id,
        noteId: page.noteId,
      );
    } on FormatException {
      return null;
    }
  }

  /// Makes [note] a page: a new id from the server, a new key here, then
  /// its pictures and its document, sealed. The link it answers is the one
  /// to hand out.
  Future<Uri> make(
    Note note, {
    required PageKind kind,
    required PageDraftMaker draft,
    MeetingParts? parts,
    Map<String, Uint8List> sources = const {},
  }) async {
    if (note.isHidden || note.isTrashed) throw const PageGone();
    final spaceId = note.spaceId ?? _personalSpace();
    if (spaceId == null) throw const PagesOff();
    final String id;
    try {
      id = await _api.createPage(kind: kind, spaceId: spaceId, noteId: note.id);
    } on SyncRefusedException catch (error) {
      throw await _refusal(error);
    }
    final key = PageKey.random();
    final PageRecord record;
    try {
      record = await _put(
        id: id,
        noteId: note.id,
        key: key,
        update: 0,
        parts: parts,
        draft: draft,
        before: const [],
      );
    } on Object {
      // A page that never got its document is no one's: let it go.
      unawaited(_api.deletePage(id).then((_) {}, onError: (Object _) {}));
      rethrow;
    }
    _byNote[note.id] = LivePage(
      id: id,
      noteId: note.id,
      spaceId: spaceId,
      kind: kind,
      key: key,
      updatedAt: _now().toUtc(),
      record: record,
    );
    notifyListeners();
    unawaited(_refreshLimitsQuietly());
    return pageLink(id, key);
  }

  /// Puts the note as it is now behind the same link and key, with the same
  /// choices unless [parts] changes them.
  Future<void> update(
    Note note, {
    required PageDraftMaker draft,
    MeetingParts? parts,
  }) async {
    final page = _byNote[note.id];
    final record = page?.record;
    if (page == null || record == null) throw const PageGone();
    if (note.isHidden || note.isTrashed) throw const PageGone();
    final PageRecord next;
    try {
      next = await _put(
        id: page.id,
        noteId: note.id,
        key: record.key,
        update: record.update + 1,
        parts: parts ?? record.parts,
        draft: draft,
        before: record.pictures,
      );
    } on PageGone {
      // Off already, from another device or a takedown: the next press
      // makes a new page.
      if (identical(_byNote[note.id], page)) {
        _byNote.remove(note.id);
        notifyListeners();
      }
      rethrow;
    }
    _byNote[note.id] = LivePage(
      id: page.id,
      noteId: note.id,
      spaceId: page.spaceId,
      kind: page.kind,
      key: record.key,
      updatedAt: _now().toUtc(),
      record: next,
    );
    notifyListeners();
  }

  /// Seals and uploads one version of a page: only the pictures that changed
  /// since [before], then the document that names them all.
  Future<PageRecord> _put({
    required String id,
    required String noteId,
    required PageKey key,
    required int update,
    required MeetingParts? parts,
    required PageDraftMaker draft,
    required List<PageRecordPicture> before,
  }) async {
    final made = await draft(id: id, update: update);
    final pictures = <PageRecordPicture>[];
    final uploads = <(int, Uint8List)>[];
    var total = 0;
    for (final (n, picture) in made.pictures.indexed) {
      final source = base64Url
          .encode(hashes.sha256.convert(picture.bytes).bytes)
          .replaceAll('=', '');
      if (n < before.length && before[n].source == source) {
        pictures.add(before[n]);
        continue;
      }
      final sealed = await sealPagePicture(picture.bytes, key);
      if (sealed.length > PageLimits.pictureBytes) throw const PageTooBig();
      total += sealed.length;
      uploads.add((n, sealed));
      pictures.add(
        PageRecordPicture(
          source: source,
          picture: PagePicture(
            sha256: pagePictureHash(sealed),
            width: picture.width,
            height: picture.height,
          ),
        ),
      );
    }
    final document = PageDocument(
      id: made.document.id,
      update: made.document.update,
      kind: made.document.kind,
      title: made.document.title,
      sender: made.document.sender,
      updatedAt: made.document.updatedAt,
      meeting: made.document.meeting,
      blocks: made.document.blocks,
      pictures: [for (final picture in pictures) picture.picture],
    );
    final sealedDocument = await sealPageDocument(document, key);
    if (sealedDocument.cipherText.length > PageLimits.documentBytes ||
        total + sealedDocument.cipherText.length > PageLimits.pageBytes) {
      throw const PageTooBig();
    }
    final record = PageRecord(
      pageId: id,
      noteId: noteId,
      key: key,
      update: update,
      parts: parts,
      pictures: pictures,
    );
    try {
      for (final (n, sealed) in uploads) {
        await _api.putPagePicture(id, n, sealed);
      }
      await _api.putPageDocument(
        id,
        document: sealedDocument,
        pictures: pictures.length,
        fresh: [for (final (n, _) in uploads) n],
        ownerKey: await _vault.sealRaw(
          utf8.encode(jsonEncode(record.toJson())),
          null,
        ),
      );
    } on SyncRefusedException catch (error) {
      throw await _refusal(error);
    }
    return record;
  }

  /// Switches [noteId]'s page off: its link stops opening for everyone, and
  /// the next one is a new link.
  Future<void> switchOff(String noteId) async {
    final page = _byNote[noteId];
    if (page == null) return;
    try {
      await _api.deletePage(page.id);
    } on SyncRefusedException catch (error) {
      // Gone already: off is what was asked.
      if (error.status != 404 && error.status != 410) rethrow;
    }
    _byNote.remove(noteId);
    notifyListeners();
    unawaited(_refreshLimitsQuietly());
  }

  /// The safety net, after a sync: every page whose note [notes] holds
  /// hidden or in the trash, or holds a tombstone for, is switched off.
  /// Answers what went off, and why, for Share to say once.
  ///
  /// A note [notes] knows nothing of is left alone: a device that hasn't
  /// pulled it yet must not take it as deleted.
  ///
  /// One pass at a time: a call while one runs waits for it, then looks
  /// again, and every call that comes meanwhile shares that one look, so a
  /// burst of changes while offline doesn't pile passes up.
  Future<List<(String noteId, PageOffReason reason)>> switchOffStray(
    NotesStore notes,
  ) {
    if (_strayAgain case final queued?) return queued;
    final running = _straying;
    if (running == null) return _strayPass(notes);
    return _strayAgain = () async {
      try {
        await running;
      } on Object {
        // Its own caller hears of it; this pass looks again regardless.
      }
      _strayAgain = null;
      return _strayPass(notes);
    }();
  }

  Future<List<(String, PageOffReason)>> _strayPass(NotesStore notes) async {
    final pass = _switchOffStray(notes);
    _straying = pass;
    try {
      final went = await pass;
      if (went.isNotEmpty) _wentOff.add(went);
      return went;
    } finally {
      if (identical(_straying, pass)) _straying = null;
    }
  }

  Future<List<(String, PageOffReason)>>? _straying;

  /// Notes with a page that this device hid, put in the trash or deleted,
  /// saying so as it did: the safety net doesn't say it again.
  final _saidHere = <String>{};

  /// [noteId]'s page going off is being said here, as its note leaves.
  void saidHere(String noteId) {
    if (pageOf(noteId) != null) _saidHere.add(noteId);
  }

  /// Whether [noteId]'s page going off was said here already; asked once.
  bool takeSaidHere(String noteId) => _saidHere.remove(noteId);
  Future<List<(String, PageOffReason)>>? _strayAgain;
  final _wentOff = StreamController<List<(String, PageOffReason)>>.broadcast();

  /// Each time the safety net switched pages off, which and why, for the
  /// app to say once.
  Stream<List<(String noteId, PageOffReason reason)>> get wentOff =>
      _wentOff.stream;

  /// Whether a page still waits to go off because its note is hidden, in the
  /// trash or gone, and this device was offline when it tried.
  bool strayOf(NotesStore notes) =>
      _byNote.values.any((page) => _reasonFor(notes, page.noteId) != null);

  static PageOffReason? _reasonFor(NotesStore notes, String noteId) =>
      switch (notes.byId(noteId)) {
        Note(isHidden: true) => PageOffReason.hidden,
        Note(isTrashed: true) => PageOffReason.trashed,
        Note() => null,
        null when notes.tombstones.any((stone) => stone.id == noteId) =>
          PageOffReason.deleted,
        null => null,
      };

  Future<List<(String, PageOffReason)>> _switchOffStray(
    NotesStore notes,
  ) async {
    final went = <(String, PageOffReason)>[];
    for (final page in [..._byNote.values]) {
      final reason = _reasonFor(notes, page.noteId);
      if (reason == null) continue;
      try {
        await switchOff(page.noteId);
        went.add((page.noteId, reason));
      } on Object {
        // Offline: the next sync tries again.
      }
    }
    return went;
  }

  @override
  void dispose() {
    unawaited(_wentOff.close());
    super.dispose();
  }

  Future<void> _refreshLimitsQuietly({WirePageLimits? failing}) async {
    try {
      _limits = await _api.fetchPageLimits();
    } on Object {
      // The limits are read again with the next refresh.
      if (failing == null) return;
      _limits = failing;
    }
    notifyListeners();
  }

  Future<PageRefusal> _refusal(SyncRefusedException error) async {
    final body = error.body;
    switch (error.code) {
      case pagesOffCode:
        await _refreshLimitsQuietly(failing: WirePageLimits.off);
        return const PagesOff();
      case pagesBlockedCode:
        return const PagesBlocked();
      case pageLimitCode:
        final max = body['max'];
        final left = body['left'];
        return PageLimitReached(
          '${body['limit']}',
          max: max is int ? max : 0,
          left: left is int ? left : 0,
        );
    }
    if (error.status == 402) return const PagesNeedPro();
    if (error.status == 404 || error.status == 410) {
      return PageGone(removed: body['state'] == 'removed');
    }
    throw error;
  }
}

/// Why the safety net switched a page off.
enum PageOffReason { hidden, trashed, deleted }

/// What hiding or deleting [notes] notes adds when [pages] of them had a
/// page: said at that moment, because the page goes off at once and an Undo
/// brings the note back without it. [offline]: it goes off once the device
/// is online. Null when none had a page.
String? pagesOffLine({
  required int notes,
  required int pages,
  required bool offline,
}) => switch (pages) {
  0 => null,
  _ when notes == 1 =>
    offline
        ? 'Its page goes off as soon as you’re online.'
        : 'Its page is off now.',
  1 =>
    offline
        ? '1 page goes off as soon as you’re online.'
        : '1 page is off now.',
  _ =>
    offline
        ? '$pages pages go off as soon as you’re online.'
        : '$pages pages are off now.',
};
