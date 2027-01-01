import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../core/network.dart';
import '../pages/page_document.dart' show PageKind, pageIdPattern;
import '../pages/page_wire.dart';
import 'identity.dart';
import 'key_bundle.dart';
import 'key_wrap.dart';
import 'sync_socket.dart';
import 'safety.dart';
import 'sealed_box.dart';
import 'spaces.dart';

/// A note's content key as it rides beside the note on the wire, wrapped
/// under the space key. Mirrors `NoteKey` in the contract.
class WireNoteKey {
  final WrappedKey wrapped;

  /// The space generation the wrap was made under; refused if not current.
  final int keyGeneration;

  /// Bumped when the content key itself is replaced.
  final int contentKeyEpoch;

  /// The generation the content key was minted under. Set by the server;
  /// null on the way up.
  final int? contentKeyGeneration;

  /// Only set by `GET /spaces/:id/keys`, where the key is not beside its note.
  final String? noteId;

  const WireNoteKey({
    required this.wrapped,
    required this.keyGeneration,
    required this.contentKeyEpoch,
    this.contentKeyGeneration,
    this.noteId,
  });

  Map<String, Object?> toJson() => {
    ...wrapped.toJson(),
    'keyGeneration': keyGeneration,
    'contentKeyEpoch': contentKeyEpoch,
  };

  static WireNoteKey? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final wrapped = WrappedKey.fromJson(raw);
    final generation = raw['keyGeneration'];
    final epoch = raw['contentKeyEpoch'];
    final minted = raw['contentKeyGeneration'];
    final noteId = raw['noteId'];
    if (wrapped == null || generation is! int || epoch is! int) return null;
    return WireNoteKey(
      wrapped: wrapped,
      keyGeneration: generation,
      contentKeyEpoch: epoch,
      contentKeyGeneration: minted is int ? minted : null,
      noteId: noteId is String ? noteId : null,
    );
  }
}

/// A note as it crosses the wire: everything the server is allowed to read,
/// which is only enough to order, page, resolve conflicts, and route.
class WireNote {
  final String id;

  /// Null on the way up means the personal space; always set on the way down.
  final String? spaceId;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  final SealedBox? payload;

  /// Present on a live note in a team space, absent otherwise.
  final WireNoteKey? key;

  const WireNote({
    required this.id,
    this.spaceId,
    required this.updatedAt,
    this.deletedAt,
    this.payload,
    this.key,
  });

  bool get isTombstone => deletedAt != null;

  Map<String, Object?> toJson() => {
    'id': id,
    if (spaceId != null) 'spaceId': spaceId,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'deletedAt': deletedAt?.toUtc().toIso8601String(),
    'payload': payload?.toJson(),
    if (key != null) 'key': key!.toJson(),
  };

  static WireNote? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final updatedAt = raw['updatedAt'];
    if (id is! String || updatedAt is! String) return null;
    final parsedUpdated = DateTime.tryParse(updatedAt);
    if (parsedUpdated == null) return null;

    final deletedAt = raw['deletedAt'];
    final parsedDeleted = deletedAt is String
        ? DateTime.tryParse(deletedAt)
        : null;
    final spaceId = raw['spaceId'];

    return WireNote(
      id: id,
      spaceId: spaceId is String ? spaceId : null,
      updatedAt: parsedUpdated.toLocal(),
      deletedAt: parsedDeleted?.toLocal(),
      payload: SealedBox.fromJson(raw['payload']),
      key: WireNoteKey.fromJson(raw['key']),
    );
  }
}

/// One op as this device sends it: a sealed delta, counted per (device,
/// note) so a retried push is a no-op rather than a duplicate. Mirrors
/// `NoteOp` in the contract.
class WireOp {
  final int deviceSeq;

  /// The content-key epoch the payload is sealed under.
  final int epoch;
  final String engine;
  final SealedBox payload;

  const WireOp({
    required this.deviceSeq,
    required this.epoch,
    required this.engine,
    required this.payload,
  });

  Map<String, Object?> toJson() => {
    'deviceSeq': deviceSeq,
    'epoch': epoch,
    'engine': engine,
    'payload': payload.toJson(),
  };
}

/// An op as the server stored and relayed it. Mirrors `StoredOp`.
class WireStoredOp {
  final int seq;
  final String spaceId;
  final String noteId;
  final String deviceId;
  final String authorId;
  final int deviceSeq;
  final int epoch;
  final String engine;

  /// Empty for a marker — the server's own record that the tombstone
  /// changed — which carries nothing to open.
  final SealedBox payload;

  /// The note's tombstone state after this op.
  final bool deleted;
  final DateTime at;

  const WireStoredOp({
    required this.seq,
    required this.spaceId,
    required this.noteId,
    required this.deviceId,
    required this.authorId,
    required this.deviceSeq,
    required this.epoch,
    required this.engine,
    required this.payload,
    required this.deleted,
    required this.at,
  });

  bool get isMarker => engine == markerEngine;

  Map<String, Object?> toJson() => {
    'seq': seq,
    'spaceId': spaceId,
    'noteId': noteId,
    'deviceId': deviceId,
    'authorId': authorId,
    'deviceSeq': deviceSeq,
    'epoch': epoch,
    'engine': engine,
    'payload': payload.toJson(),
    'deleted': deleted,
    'at': at.toUtc().toIso8601String(),
  };

  static WireStoredOp? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final seq = raw['seq'];
    final spaceId = raw['spaceId'];
    final noteId = raw['noteId'];
    final at = raw['at'];
    final payload = SealedBox.fromJson(raw['payload'], allowEmpty: true);
    if (seq is! int ||
        spaceId is! String ||
        noteId is! String ||
        at is! String ||
        payload == null) {
      return null;
    }
    final parsedAt = DateTime.tryParse(at);
    if (parsedAt == null) return null;
    return WireStoredOp(
      seq: seq,
      spaceId: spaceId,
      noteId: noteId,
      deviceId: raw['deviceId'] is String ? raw['deviceId'] as String : '',
      authorId: raw['authorId'] is String ? raw['authorId'] as String : '',
      deviceSeq: raw['deviceSeq'] is int ? raw['deviceSeq'] as int : 0,
      epoch: raw['epoch'] is int ? raw['epoch'] as int : 0,
      engine: raw['engine'] is String ? raw['engine'] as String : '',
      payload: payload,
      deleted: raw['deleted'] == true,
      at: parsedAt.toLocal(),
    );
  }
}

/// A snapshot as this device writes it: the whole note, sealed, and the
/// space cursor it had applied when it took it. Mirrors `SnapshotPut`
/// without the ids, which travel on the push.
class WireSnapshot {
  final int covers;
  final int epoch;
  final String engine;
  final SealedBox payload;

  const WireSnapshot({
    required this.covers,
    required this.epoch,
    required this.engine,
    required this.payload,
  });

  Map<String, Object?> toJson() => {
    'covers': covers,
    'epoch': epoch,
    'engine': engine,
    'payload': payload.toJson(),
  };
}

/// A snapshot as the server stored and relayed it. Mirrors `StoredSnapshot`.
class WireStoredSnapshot {
  final int seq;
  final String spaceId;
  final String noteId;
  final int covers;
  final String deviceId;
  final String authorId;
  final int epoch;
  final String engine;
  final SealedBox payload;
  final bool deleted;
  final DateTime at;

  const WireStoredSnapshot({
    required this.seq,
    required this.spaceId,
    required this.noteId,
    required this.covers,
    required this.deviceId,
    required this.authorId,
    required this.epoch,
    required this.engine,
    required this.payload,
    required this.deleted,
    required this.at,
  });

  Map<String, Object?> toJson() => {
    'seq': seq,
    'spaceId': spaceId,
    'noteId': noteId,
    'covers': covers,
    'deviceId': deviceId,
    'authorId': authorId,
    'epoch': epoch,
    'engine': engine,
    'payload': payload.toJson(),
    'deleted': deleted,
    'at': at.toUtc().toIso8601String(),
  };

  static WireStoredSnapshot? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final seq = raw['seq'];
    final spaceId = raw['spaceId'];
    final noteId = raw['noteId'];
    final covers = raw['covers'];
    final epoch = raw['epoch'];
    final engine = raw['engine'];
    final at = raw['at'];
    final payload = SealedBox.fromJson(raw['payload']);
    if (seq is! int ||
        spaceId is! String ||
        noteId is! String ||
        covers is! int ||
        epoch is! int ||
        engine is! String ||
        at is! String ||
        payload == null) {
      return null;
    }
    final parsedAt = DateTime.tryParse(at);
    if (parsedAt == null) return null;
    return WireStoredSnapshot(
      seq: seq,
      spaceId: spaceId,
      noteId: noteId,
      covers: covers,
      deviceId: raw['deviceId'] is String ? raw['deviceId'] as String : '',
      authorId: raw['authorId'] is String ? raw['authorId'] as String : '',
      epoch: epoch,
      engine: engine,
      payload: payload,
      deleted: raw['deleted'] == true,
      at: parsedAt.toLocal(),
    );
  }
}

/// One push: a note's new ops, and whatever has to travel beside them.
/// Mirrors `OpsPushRequest`.
class OpsPush {
  final String spaceId;
  final String noteId;
  final List<WireOp> ops;

  /// A team note's content key, under the same generation and epoch rules
  /// the blob push had. Null for a personal note.
  final WireNoteKey? key;

  /// Sets the tombstone. Not an op — the server has to see it — and may
  /// travel with no ops at all.
  final bool? deleted;

  /// The space the note is leaving, for a move.
  final String? from;

  /// These are the note's first bytes here; refused with `seeded` if not.
  final bool seed;
  final WireSnapshot? snapshot;

  const OpsPush({
    required this.spaceId,
    required this.noteId,
    this.ops = const [],
    this.key,
    this.deleted,
    this.from,
    this.seed = false,
    this.snapshot,
  });

  Map<String, Object?> toJson() => {
    'spaceId': spaceId,
    'noteId': noteId,
    'ops': ops.map((op) => op.toJson()).toList(),
    if (key != null) 'key': key!.toJson(),
    if (deleted != null) 'deleted': deleted,
    if (from != null) 'from': from,
    if (seed) 'seed': true,
    if (snapshot != null) 'snapshot': snapshot!.toJson(),
  };
}

class OpsPushResult {
  /// One per op sent, in order.
  final List<int> seqs;
  final int? snapshotSeq;
  final DateTime serverTime;

  const OpsPushResult({
    required this.seqs,
    required this.snapshotSeq,
    required this.serverTime,
  });

  static OpsPushResult fromJson(Map<String, Object?> body) {
    final seqs = body['seqs'];
    final snapshotSeq = body['snapshotSeq'];
    final serverTime = body['serverTime'];
    return OpsPushResult(
      seqs: seqs is List ? seqs.whereType<int>().toList() : const [],
      snapshotSeq: snapshotSeq is int ? snapshotSeq : null,
      serverTime: serverTime is String
          ? (DateTime.tryParse(serverTime)?.toLocal() ?? DateTime.now())
          : DateTime.now(),
    );
  }
}

/// A page of a space's log past a cursor: ops and snapshots, each in seq
/// order, to be applied interleaved by seq. Mirrors `OpsBatch`.
class OpsBatch {
  final String spaceId;
  final List<WireStoredOp> ops;
  final List<WireStoredSnapshot> snapshots;

  /// The highest seq here, or the cursor asked for when there is nothing.
  final int cursor;
  final bool hasMore;

  const OpsBatch({
    required this.spaceId,
    required this.ops,
    required this.snapshots,
    required this.cursor,
    required this.hasMore,
  });

  bool get isEmpty => ops.isEmpty && snapshots.isEmpty;

  static OpsBatch? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final spaceId = raw['spaceId'];
    final cursor = raw['cursor'];
    if (spaceId is! String || cursor is! int) return null;
    final ops = raw['ops'];
    final snapshots = raw['snapshots'];
    return OpsBatch(
      spaceId: spaceId,
      ops: ops is List
          ? ops.map(WireStoredOp.fromJson).whereType<WireStoredOp>().toList()
          : const [],
      snapshots: snapshots is List
          ? snapshots
                .map(WireStoredSnapshot.fromJson)
                .whereType<WireStoredSnapshot>()
                .toList()
          : const [],
      cursor: cursor,
      hasMore: raw['hasMore'] == true,
    );
  }
}

/// A task record as it crosses the wire. Mirrors `TaskRecord` in the
/// contract: an id derived on the device, the writer's `updatedAt`, a
/// tombstone, and the sealed [TaskEntry](../data/task_index.dart) payload.
class WireTaskRecord {
  const WireTaskRecord({
    required this.id,
    required this.updatedAt,
    this.deletedAt,
    this.payload,
  });

  final String id;
  final DateTime updatedAt;
  final DateTime? deletedAt;
  final SealedBox? payload;

  Map<String, Object?> toJson() => {
    'id': id,
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'deletedAt': deletedAt?.toUtc().toIso8601String(),
    'payload': payload?.toJson(),
  };

  static WireTaskRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final updatedAt = raw['updatedAt'];
    final deletedAt = raw['deletedAt'];
    if (id is! String || updatedAt is! String) return null;
    final updated = DateTime.tryParse(updatedAt);
    final deleted = deletedAt is String ? DateTime.tryParse(deletedAt) : null;
    final payload = SealedBox.fromJson(raw['payload']);
    if (updated == null || (deleted == null) == (payload == null)) return null;
    return WireTaskRecord(
      id: id,
      updatedAt: updated,
      deletedAt: deleted,
      payload: payload,
    );
  }
}

/// `POST /tasks`'s answer: what was taken, and the stored copy of each
/// record that lost, to merge and send again.
class TasksPushResult {
  const TasksPushResult({
    required this.applied,
    required this.conflicts,
    this.serverTime,
  });

  final List<String> applied;
  final List<WireTaskRecord> conflicts;

  /// The server's clock as it answered, when it said.
  final DateTime? serverTime;

  static TasksPushResult fromJson(Map<String, Object?> raw) {
    final applied = raw['applied'];
    final conflicts = raw['conflicts'];
    final serverTime = raw['serverTime'];
    return TasksPushResult(
      applied: applied is List
          ? applied.whereType<String>().toList()
          : const [],
      conflicts: conflicts is List
          ? conflicts
                .map(WireTaskRecord.fromJson)
                .whereType<WireTaskRecord>()
                .toList()
          : const [],
      serverTime: serverTime is String ? DateTime.tryParse(serverTime) : null,
    );
  }
}

/// One page of `GET /tasks`.
class TasksPage {
  const TasksPage({
    required this.records,
    required this.cursor,
    required this.hasMore,
  });

  final List<WireTaskRecord> records;
  final int cursor;
  final bool hasMore;

  static TasksPage? fromJson(Map<String, Object?> raw) {
    final records = raw['records'];
    final cursor = raw['cursor'];
    if (records is! List || cursor is! int) return null;
    return TasksPage(
      records: records
          .map(WireTaskRecord.fromJson)
          .whereType<WireTaskRecord>()
          .toList(),
      cursor: cursor,
      hasMore: raw['hasMore'] == true,
    );
  }
}

/// The engine tag on a server-written marker. Matches `ENGINE_MARKER`.
const String markerEngine = 'tomb';

/// Sync failed for a reason worth distinguishing, because the right response
/// differs: retry, sign in again, refresh and try once more, update the app,
/// or stop and report a bug.
sealed class SyncException implements Exception {
  const SyncException(this.message);
  final String message;

  @override
  String toString() => '$runtimeType: $message';
}

/// The token is missing, expired or rejected. Retrying will not help; the user
/// has to sign in again.
class SyncAuthException extends SyncException {
  const SyncAuthException(super.message);
}

/// A network failure, a 5xx, or a rate limit. Worth retrying with backoff.
class SyncTransientException extends SyncException {
  const SyncTransientException(
    super.message, {
    this.answered = false,
    this.status,
    this.offline = false,
  });

  /// Whether this device has no network, rather than a server that did not
  /// answer: "Offline" is said only then.
  final bool offline;

  /// The status the server answered with, when it answered: 429 is somebody
  /// asking too often, which is worth saying differently from an outage.
  final int? status;

  /// Whether the server answered at all.
  ///
  /// A 503 is a reachable server saying no, and repeating it will keep saying
  /// no; a socket error is nobody reached, which the next tunnel fixes. Only
  /// the caller can tell those apart, and only from here — both arrive as this
  /// one exception.
  final bool answered;
}

/// The server rejected the request itself. Retrying sends the same bad request
/// again, so this surfaces rather than looping.
class SyncProtocolException extends SyncException {
  const SyncProtocolException(super.message);
}

/// The server refused this particular request for a reason it named — a key
/// generation that has moved on, an epoch behind the stored one, a space the
/// caller is no longer in. The right answer is usually to refresh what the
/// client knows and try once more, and [code] says which.
class SyncRefusedException extends SyncProtocolException {
  const SyncRefusedException(this.status, this.code, this.body)
    : super('$status $code');

  final int status;
  final String code;
  final Map<String, Object?> body;
}

/// This build speaks a protocol the server no longer serves. Not a transient
/// failure and not an auth one: the only fix is a newer build, so sync stops
/// rather than retrying, and says so.
class SyncOutdatedException extends SyncException {
  const SyncOutdatedException(this.minimum)
    : super('Please update Kapy Notes to keep your notes in sync.');

  final int minimum;
}

/// Encryption was reset on another device, so the key this device holds no
/// longer belongs to the account. Nothing local is wrong: sync stops until
/// the new passphrase or recovery key arrives.
class SyncKeysChangedException extends SyncException {
  const SyncKeysChangedException(this.generation, this.reset)
    : super('encryption was reset');

  final int generation;
  final KeyChange? reset;
}

/// The sync endpoints. Abstract so the service can be tested end to end
/// without a server, which is most of what there is to get wrong.
abstract class SyncApi {
  /// Appends a note's ops. The same rules the socket applies: the answer
  /// names the seq each op took, and a retried push gets the same ones.
  Future<OpsPushResult> pushOps(OpsPush push);

  /// One page of one space's log past [after]. The fallback for a socket
  /// that cannot connect; the socket's catch-up is the same query.
  Future<OpsBatch> pullOps({required String space, int after, int limit});

  /// Sends task records; protocol 6. A server older than that answers 404,
  /// which arrives as [SyncRefusedException].
  Future<TasksPushResult> pushTasks(List<WireTaskRecord> records);

  /// The account's task records written past [after].
  Future<TasksPage> pullTasks({int after = 0});

  /// A fresh socket to the server, not yet connected. The caller owns it:
  /// connects it, subscribes, pushes through it, and closes it.
  SyncSocket openSocket();

  /// Null when this account has no bundle yet — a fresh sign-up that still has
  /// to choose a passphrase.
  Future<KeyBundle?> fetchKeyBundle();

  /// First-run setup. Fails with [SyncProtocolException] if a bundle already
  /// exists; replacing one is a rotation, which has to prove knowledge of the
  /// current key.
  Future<void> createKeyBundle(KeyBundle bundle);

  /// Emails the account's owner a one-time code for [action].
  Future<void> sendKeyProof(KeyProofAction action);

  /// Trades the emailed code for a proof that the next key change carries.
  /// Refused with `code-wrong`, `code-expired` or `code-tries`.
  Future<String> verifyKeyProof(KeyProofAction action, String code);

  /// Replaces the passphrase's seal on the master key, if the bundle is still
  /// at [expectedVersion]; refused with `bundle-changed` if not, and with
  /// `proof-required` for a proof that has expired or been used. Returns the
  /// bundle's new version.
  Future<int> changePassphrase({
    required int expectedVersion,
    required String proof,
    required SealedBox wrappedMasterKey,
    required KdfParams kdf,
    required String? device,
  });

  /// Replaces the recovery key's seal, or adds the first one. Either needs a
  /// proof.
  Future<int> changeRecoveryKey({
    required int expectedVersion,
    required String? proof,
    required SealedBox recoveryWrappedMasterKey,
    required String? device,
  });

  /// Names this device, so other devices can say where a change came from.
  Future<void> reportDevice({required String name, required String platform});

  /// What a reset would touch: the other devices to try first, the personal
  /// notes on the server, and the spaces only this account can grant in.
  Future<ResetPreview> fetchResetPreview();

  /// The account's signed-in devices, this one first. Null from a server
  /// that has no such list, or answers with something that is not one.
  Future<List<SyncDevice>?> fetchDevices();

  /// Ends the session of the device the list named [id], and with
  /// [removeNotes] has it remove what it keeps for the account the next time
  /// it reaches the server. A device no longer signed in is refused as
  /// `no-such-device`.
  Future<void> signOutDevice(String id, {bool removeNotes = false});

  /// Replaces the master key itself, if the bundle is still at
  /// [expectedVersion]. The server moves the old copy aside and starts the
  /// account's next key generation. Returns the bundle's new version and
  /// generation.
  Future<({int version, int generation})> resetEncryption({
    required int expectedVersion,
    required String proof,
    required SealedBox wrappedMasterKey,
    required KdfParams kdf,
    required SealedBox recoveryWrappedMasterKey,
    required WireIdentity identity,
    required String? device,
  });

  /// The seals from before the last reset, or null when there was none in
  /// the last 30 days.
  Future<KeyArchive?> fetchKeyArchive();

  /// The log of the personal space the last reset set aside, a page at a
  /// time, sealed under the key from before it. Null when there is none:
  /// never reset, or past [KeyArchive.kept].
  Future<OpsBatch?> pullArchiveLog({
    int after = 0,
    int limit = opsPullDefaultLimit,
  });

  /// Publishes the identity keypairs for an account created before they
  /// existed. Refused once they exist.
  Future<void> publishIdentity(WireIdentity identity);

  /// Closes the account and erases everything the server holds for it.
  ///
  /// [confirmation] must be the account's own email address; the server
  /// refuses anything else with a 400. Nothing about this is recoverable —
  /// the key bundle goes with the account, and the ciphertext is noise
  /// without it — so the confirmation is the design, not ceremony. Refused
  /// with [SyncRefusedException] `owned-spaces` while the caller still owns a
  /// shared space.
  Future<void> deleteAccount(String confirmation);

  // Pages (KAP-1080): a note as a page anyone can open in a browser. Every
  // byte here is sealed under the page's own key, which never reaches the
  // server. While pages are off for everyone, making and updating answer 404
  // `pages-off`.

  /// A new page for [noteId] in [spaceId]: its id. One more of these
  /// switches a page on again, under a new key.
  Future<String> createPage({
    required PageKind kind,
    required String spaceId,
    required String noteId,
  });

  /// Picture [n] for the page's next document: its nonce, then its
  /// ciphertext and tag.
  Future<void> putPagePicture(String id, int n, Uint8List sealed);

  /// Makes or updates the page: its sealed document, how many pictures it
  /// has, which of them this attempt put ([fresh]; every other one carries
  /// over from the page as it is), and with the first document [ownerKey].
  Future<void> putPageDocument(
    String id, {
    required SealedBox document,
    required int pictures,
    required List<int> fresh,
    required SealedBox? ownerKey,
  });

  /// The account's pages that are switched on.
  Future<List<WirePage>> fetchPages();

  /// Whether pages are on, need Pro, and what is left of each limit.
  Future<WirePageLimits> fetchPageLimits();

  /// Switches a page off: its link stops opening, for good.
  Future<void> deletePage(String id);

  // Spaces.

  Future<List<Space>> fetchSpaces();
  Future<Space> createSpace({
    required String name,
    required SealedToPublicKey spaceKey,
  });
  Future<Space> renameSpace(String spaceId, String name);
  Future<InviteResult> invite(
    String spaceId,
    String email, {
    SpaceRole role = SpaceRole.member,
  });
  Future<void> revokeInvite(String spaceId, String token);
  Future<List<PendingInvite>> fetchInvites();
  Future<Space> acceptInvite(String token);
  Future<void> declineInvite(String token);
  Future<void> grantKey({
    required String spaceId,
    required String userId,
    required int keyGeneration,
    required SealedToPublicKey spaceKey,
  });
  Future<void> removeMember(String spaceId, String userId);

  /// Takes a note out of this account's own notes on all of its devices,
  /// without deleting it for everyone. Anyone but the owner. A server from
  /// before this answers 404.
  Future<void> hideNote(String spaceId, String noteId);

  /// Owner only: what a member may do. A server from before this answers 404.
  Future<Space> changeRole(String spaceId, String userId, SpaceRole role);
  Future<List<WireNoteKey>> fetchNoteKeys(String spaceId);
  Future<void> rotate({
    required String spaceId,
    required int expectedGeneration,
    required Map<String, SealedToPublicKey> spaceKeys,
    required Map<String, ({WrappedKey key, int fromEpoch})> noteKeys,
  });
  Future<Space> transfer(String spaceId, String userId);
  Future<void> stopSharing(String spaceId, List<WireNote> notes);

  // Blocking, reporting and the sharing terms.

  Future<List<Block>> fetchBlocks();
  Future<void> block(String email);
  Future<void> unblock(String email);

  Future<TermsStatus> fetchTerms();
  Future<TermsStatus> acceptTerms();

  /// Files a report. [includeContent] is the only thing here that can send
  /// anything the server could not already see, and it is false unless the
  /// person reporting has been told what it means and said yes.
  Future<void> report({
    required ReportTarget target,
    required ReportReason reason,
    String? details,
    bool includeContent = false,
  });

  /// Asks permission to store [bytes] and gets somewhere to put them.
  ///
  /// Quota is checked here, before anything moves, so an upload that will not
  /// fit fails on a small JSON round trip rather than after a 20 MB transfer.
  Future<AttachmentSlot> createAttachment({
    required String noteId,
    String? spaceId,
    required int bytes,
  });

  /// Confirms the bytes landed. The server measures the object itself and
  /// bills that, so a client cannot understate what it stored.
  Future<void> completeAttachment(String id);

  /// Gives up a reservation, or releases a stored attachment and its quota.
  /// Idempotent: an id the server no longer has is already released.
  Future<void> deleteAttachment(String id);

  /// Presigned reads, in one round trip for a whole note's worth of images.
  Future<Map<String, Uri>> attachmentUrls(List<String> ids);

  /// Straight to object storage, carrying no session and no auth header.
  ///
  /// Bytes never pass through the API container: a phone on a slow connection
  /// would otherwise hold one of its connections open for the whole transfer.
  Future<void> putBlob(
    Uri url,
    Uint8List bytes, {
    void Function(double progress)? onProgress,
  });
  Future<Uint8List?> getBlob(Uri url);
}

/// Somewhere to put one attachment's bytes.
class AttachmentSlot {
  const AttachmentSlot({
    required this.id,
    required this.uploadUrl,
    this.expiresAt,
  });

  final String id;
  final Uri uploadUrl;

  /// When [uploadUrl] stops being accepted, where the server said.
  final DateTime? expiresAt;
}

/// What every attachment is stored as, whatever the picture actually is.
///
/// The object is ciphertext, so its real type is not the server's business —
/// and saying `image/png` on the bucket would leak one more fact about what
/// the user keeps in their notes.
const String attachmentMime = 'application/octet-stream';

/// One push may not carry more ops than this. Matches `OPS_PUSH_MAX`.
const int opsPushMax = 100;
const int opsPullDefaultLimit = 500;

/// Task records one push may carry. Matches `TASKS_PUSH_MAX`.
const int tasksPushMax = 200;

/// Names the device a request came from. Matches `DEVICE_HEADER`.
const String deviceHeader = 'x-kapynotes-device';

/// Names this build on a call: `major.minor.patch`, and `+build` when the
/// store build is a number. Matches `APP_HEADER`. The server offers calls
/// only to a build that says so.
const String appHeader = 'x-kapynotes-app';

/// Which sync protocol this build speaks. Matches `PROTOCOL_HEADER` and
/// `PROTOCOL_VERSION`: version 3 is the encrypted op log over the socket,
/// version 4 is the same log from a build that understands [proRequiredCode],
/// and version 5 is a build that knows a live share link keeps a space
/// ([Space.hasLink]). A server tells anything before 4 426 in place of that
/// refusal, because those builds answered it by asking again, forever; and it
/// hides a link-kept space's notes from anything before 5, which would
/// otherwise bring them home and end the space. Version 6 reads the task
/// index, and only it is woken by the socket's `tasks` frame. Version 7
/// names the key generation it holds in [keyGenerationHeader], so after a
/// reset the server answers a device still holding the old key with
/// [SyncKeysChangedException] rather than taking what it sends. Version 8 is
/// a build that understands [deviceWaitingCode]; a server tells anything
/// older that is waiting for a place to update instead.
const String protocolHeader = 'x-kapynotes-protocol';
const int protocolVersion = 8;

/// The first protocol that names its key generation, `PROTOCOL_KEY_GENERATIONS`:
/// a device older than it cannot sync after an encryption reset.
const int protocolKeyGenerations = 7;

/// The key generation this device's master key belongs to. Matches
/// `KEY_GENERATION_HEADER`.
const String keyGenerationHeader = 'x-kapynotes-key-generation';

/// The server's refusal of a space nobody in it has Pro for. Matches
/// `ProRequired`, on HTTP status 402 and as a socket error naming the space.
///
/// Per space: a free account in a space somebody Pro owns syncs that one and
/// not its own. It will be refused again until something is bought, so it is
/// never retried on a timer — see `SyncService.spacesNeedingPro`.
const String proRequiredCode = 'pro-required';

/// The server's refusal of the account's own notes and tasks on a device that
/// is waiting for one of the account's device places. Matches
/// `DeviceWaiting`, on HTTP status 402 and as a socket error naming the
/// space.
///
/// Held exactly as [proRequiredCode] is, and asked about again only when
/// something could have changed the answer: another device signed out, an
/// extra device bought, the server saying the spaces changed. Spaces somebody
/// else owns keep syncing.
const String deviceWaitingCode = 'device-waiting';

/// The server's refusal of an upload, or of a move into a space, that the
/// owning account has no room left for. Matches the attachments route's 413.
const String storageFullCode = 'quota exceeded';

class HttpSyncApi implements SyncApi {
  HttpSyncApi({
    required Uri baseUrl,
    required Future<String?> Function() token,
    required String deviceId,
    int Function()? keyGeneration,
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
  }) : _baseUrl = baseUrl,
       _token = token,
       _deviceId = deviceId,
       _keyGeneration = keyGeneration ?? (() => 1),
       _client = client ?? http.Client();

  final Uri _baseUrl;
  final Future<String?> Function() _token;
  final String _deviceId;
  final int Function() _keyGeneration;
  final http.Client _client;
  final Duration timeout;

  @override
  Future<OpsPushResult> pushOps(OpsPush push) async {
    if (push.ops.length > opsPushMax) {
      throw SyncProtocolException(
        'push of ${push.ops.length} ops exceeds the $opsPushMax limit',
      );
    }
    return OpsPushResult.fromJson(
      await _send('POST', _baseUrl.resolve('sync/ops'), payload: push.toJson()),
    );
  }

  @override
  Future<OpsBatch> pullOps({
    required String space,
    int after = 0,
    int limit = opsPullDefaultLimit,
  }) async {
    final body = await _send(
      'GET',
      _baseUrl
          .resolve('sync/ops')
          .replace(
            queryParameters: {
              'space': space,
              'after': '$after',
              'limit': '$limit',
            },
          ),
    );
    final batch = OpsBatch.fromJson(body);
    if (batch == null) {
      throw const SyncProtocolException('ops response was malformed');
    }
    return batch;
  }

  @override
  Future<TasksPushResult> pushTasks(List<WireTaskRecord> records) async {
    if (records.length > tasksPushMax) {
      throw SyncProtocolException(
        'push of ${records.length} tasks exceeds the $tasksPushMax limit',
      );
    }
    return TasksPushResult.fromJson(
      await _send(
        'POST',
        _baseUrl.resolve('tasks'),
        payload: {
          'records': [for (final r in records) r.toJson()],
        },
      ),
    );
  }

  @override
  Future<TasksPage> pullTasks({int after = 0}) async {
    final page = TasksPage.fromJson(
      await _send(
        'GET',
        _baseUrl.resolve('tasks').replace(queryParameters: {'after': '$after'}),
      ),
    );
    if (page == null) {
      throw const SyncProtocolException('tasks response was malformed');
    }
    return page;
  }

  @override
  SyncSocket openSocket() => WebSocketSyncSocket(
    url: _baseUrl.resolve('sync/ws'),
    token: _token,
    headers: {
      deviceHeader: _deviceId,
      protocolHeader: '$protocolVersion',
      keyGenerationHeader: '${_keyGeneration()}',
    },
  );

  @override
  Future<KeyBundle?> fetchKeyBundle() async {
    final body = await _send(
      'GET',
      _baseUrl.resolve('keys'),
      absentIsNull: true,
    );
    return body.isEmpty ? null : KeyBundle.fromJson(body);
  }

  @override
  Future<void> createKeyBundle(KeyBundle bundle) =>
      _send('POST', _baseUrl.resolve('keys'), payload: bundle.toJson());

  @override
  Future<void> sendKeyProof(KeyProofAction action) => _send(
    'POST',
    _baseUrl.resolve('keys/proof'),
    payload: {'action': action.wire},
  );

  @override
  Future<String> verifyKeyProof(KeyProofAction action, String code) async {
    final body = await _send(
      'POST',
      _baseUrl.resolve('keys/proof/verify'),
      payload: {'action': action.wire, 'code': code},
    );
    final proof = body['proof'];
    if (proof is! String) throw const SyncProtocolException('no proof');
    return proof;
  }

  @override
  Future<int> changePassphrase({
    required int expectedVersion,
    required String proof,
    required SealedBox wrappedMasterKey,
    required KdfParams kdf,
    required String? device,
  }) async => _version(
    await _send(
      'POST',
      _baseUrl.resolve('keys/passphrase'),
      payload: {
        'expectedVersion': expectedVersion,
        'proof': proof,
        'wrappedMasterKey': wrappedMasterKey.toJson(),
        'kdf': kdf.toJson(),
        'device': device,
      },
    ),
  );

  @override
  Future<int> changeRecoveryKey({
    required int expectedVersion,
    required String? proof,
    required SealedBox recoveryWrappedMasterKey,
    required String? device,
  }) async => _version(
    await _send(
      'POST',
      _baseUrl.resolve('keys/recovery'),
      payload: {
        'expectedVersion': expectedVersion,
        'proof': ?proof,
        'recoveryWrappedMasterKey': recoveryWrappedMasterKey.toJson(),
        'device': device,
      },
    ),
  );

  static int _version(Map<String, Object?> body) {
    final version = body['version'];
    if (version is! int) throw const SyncProtocolException('no version');
    return version;
  }

  @override
  Future<void> reportDevice({required String name, required String platform}) =>
      _send(
        'PUT',
        _baseUrl.resolve('keys/device'),
        payload: {'name': name, 'platform': platform},
      );

  @override
  Future<ResetPreview> fetchResetPreview() async {
    final preview = ResetPreview.fromJson(
      await _send('GET', _baseUrl.resolve('keys/reset/preview')),
    );
    if (preview == null) {
      throw const SyncProtocolException('reset preview was malformed');
    }
    return preview;
  }

  @override
  Future<List<SyncDevice>?> fetchDevices() async {
    try {
      return SyncDevice.listFromJson(
        await _send(
          'GET',
          _baseUrl.resolve('keys/devices'),
          absentIsNull: true,
        ),
      );
    } on SyncProtocolException {
      // Refused (an old server's 404 included) or not JSON: no list to show.
      return null;
    }
  }

  @override
  Future<void> signOutDevice(String id, {bool removeNotes = false}) => _send(
    'POST',
    _baseUrl.resolve('keys/devices/${Uri.encodeComponent(id)}/sign-out'),
    payload: {'removeNotes': removeNotes},
  );

  @override
  Future<({int version, int generation})> resetEncryption({
    required int expectedVersion,
    required String proof,
    required SealedBox wrappedMasterKey,
    required KdfParams kdf,
    required SealedBox recoveryWrappedMasterKey,
    required WireIdentity identity,
    required String? device,
  }) async {
    final body = await _send(
      'POST',
      _baseUrl.resolve('keys/reset'),
      payload: {
        'expectedVersion': expectedVersion,
        'proof': proof,
        'wrappedMasterKey': wrappedMasterKey.toJson(),
        'kdf': kdf.toJson(),
        'recoveryWrappedMasterKey': recoveryWrappedMasterKey.toJson(),
        'identity': identity.toJson(),
        'device': device,
      },
    );
    final generation = body['generation'];
    if (generation is! int) throw const SyncProtocolException('no generation');
    return (version: _version(body), generation: generation);
  }

  @override
  Future<KeyArchive?> fetchKeyArchive() async {
    final body = await _send(
      'GET',
      _baseUrl.resolve('keys/archive'),
      absentIsNull: true,
    );
    return body.isEmpty ? null : KeyArchive.fromJson(body);
  }

  @override
  Future<OpsBatch?> pullArchiveLog({
    int after = 0,
    int limit = opsPullDefaultLimit,
  }) async {
    final body = await _send(
      'GET',
      _baseUrl
          .resolve('keys/archive/log')
          .replace(queryParameters: {'after': '$after', 'limit': '$limit'}),
      absentIsNull: true,
    );
    if (body.isEmpty) return null;
    final batch = OpsBatch.fromJson(body);
    if (batch == null) {
      throw const SyncProtocolException('archive log response was malformed');
    }
    return batch;
  }

  @override
  Future<void> publishIdentity(WireIdentity identity) => _send(
    'PUT',
    _baseUrl.resolve('keys/identity'),
    payload: identity.toJson(),
  );

  @override
  Future<void> deleteAccount(String confirmation) => _send(
    'DELETE',
    _baseUrl.resolve('account'),
    payload: {'confirm': confirmation},
  );

  @override
  Future<String> createPage({
    required PageKind kind,
    required String spaceId,
    required String noteId,
  }) async {
    final body = await _send(
      'POST',
      _baseUrl.resolve('pages'),
      payload: {'kind': kind.name, 'spaceId': spaceId, 'noteId': noteId},
    );
    final id = body['id'];
    if (id is! String || !pageIdPattern.hasMatch(id)) {
      throw const SyncProtocolException('no page id');
    }
    return id;
  }

  @override
  Future<void> putPagePicture(String id, int n, Uint8List sealed) => _send(
    'PUT',
    _baseUrl.resolve('pages/${Uri.encodeComponent(id)}/pictures/$n'),
    bytes: sealed,
  );

  @override
  Future<void> putPageDocument(
    String id, {
    required SealedBox document,
    required int pictures,
    required List<int> fresh,
    required SealedBox? ownerKey,
  }) => _send(
    'PUT',
    _baseUrl.resolve('pages/${Uri.encodeComponent(id)}/doc'),
    payload: {
      'doc': document.toJson(),
      'pictures': pictures,
      'fresh': fresh,
      'ownerKey': ownerKey?.toJson(),
    },
  );

  @override
  Future<List<WirePage>> fetchPages() async {
    final body = await _send('GET', _baseUrl.resolve('pages'));
    final pages = body['pages'];
    if (pages is! List) throw const SyncProtocolException('no pages');
    return [for (final page in pages) ?WirePage.fromJson(page)];
  }

  @override
  Future<WirePageLimits> fetchPageLimits() async => WirePageLimits.fromJson(
    await _send('GET', _baseUrl.resolve('pages/limits')),
  );

  @override
  Future<void> deletePage(String id) =>
      _send('DELETE', _baseUrl.resolve('pages/${Uri.encodeComponent(id)}'));

  @override
  Future<List<Space>> fetchSpaces() async {
    final body = await _send('GET', _baseUrl.resolve('spaces'));
    return _spaces(body['spaces']);
  }

  @override
  Future<Space> createSpace({
    required String name,
    required SealedToPublicKey spaceKey,
  }) async => _space(
    await _send(
      'POST',
      _baseUrl.resolve('spaces'),
      payload: {'name': name, 'spaceKey': spaceKey.toJson()},
    ),
  );

  @override
  Future<Space> renameSpace(String spaceId, String name) async => _space(
    await _send(
      'PUT',
      _baseUrl.resolve('spaces/$spaceId'),
      payload: {'name': name},
    ),
  );

  @override
  Future<InviteResult> invite(
    String spaceId,
    String email, {
    SpaceRole role = SpaceRole.member,
  }) async {
    final body = await _send(
      'POST',
      _baseUrl.resolve('spaces/$spaceId/invites'),
      payload: {
        'email': email,
        'role': role == SpaceRole.viewer ? 'viewer' : 'member',
      },
    );
    final token = body['token'];
    final expires = DateTime.tryParse(body['expiresAt'] as String? ?? '');
    if (token is! String || expires == null) {
      throw const SyncProtocolException('invitation response was malformed');
    }
    return InviteResult(
      token: token,
      email: body['email'] is String ? body['email'] as String : email,
      role: body['role'] == 'viewer' ? SpaceRole.viewer : SpaceRole.member,
      expiresAt: expires.toLocal(),
      emailed: body['emailed'] == true,
    );
  }

  @override
  Future<void> revokeInvite(String spaceId, String token) =>
      _send('DELETE', _baseUrl.resolve('spaces/$spaceId/invites/$token'));

  @override
  Future<List<PendingInvite>> fetchInvites() async {
    final body = await _send('GET', _baseUrl.resolve('invites'));
    final invites = body['invites'];
    return invites is List
        ? invites
              .map(PendingInvite.fromJson)
              .whereType<PendingInvite>()
              .toList()
        : const [];
  }

  @override
  Future<Space> acceptInvite(String token) async =>
      _space(await _send('POST', _baseUrl.resolve('invites/$token/accept')));

  @override
  Future<void> declineInvite(String token) =>
      _send('DELETE', _baseUrl.resolve('invites/$token'));

  @override
  Future<void> grantKey({
    required String spaceId,
    required String userId,
    required int keyGeneration,
    required SealedToPublicKey spaceKey,
  }) => _send(
    'PUT',
    _baseUrl.resolve('spaces/$spaceId/keys/$userId'),
    payload: {'keyGeneration': keyGeneration, 'spaceKey': spaceKey.toJson()},
  );

  @override
  Future<void> removeMember(String spaceId, String userId) =>
      _send('DELETE', _baseUrl.resolve('spaces/$spaceId/members/$userId'));

  @override
  Future<void> hideNote(String spaceId, String noteId) =>
      _send('PUT', _baseUrl.resolve('spaces/$spaceId/hidden/$noteId'));

  @override
  Future<Space> changeRole(
    String spaceId,
    String userId,
    SpaceRole role,
  ) async => _space(
    await _send(
      'PUT',
      _baseUrl.resolve('spaces/$spaceId/members/$userId'),
      payload: {'role': role.name},
    ),
  );

  @override
  Future<List<WireNoteKey>> fetchNoteKeys(String spaceId) async {
    final body = await _send('GET', _baseUrl.resolve('spaces/$spaceId/keys'));
    final keys = body['keys'];
    return keys is List
        ? keys.map(WireNoteKey.fromJson).whereType<WireNoteKey>().toList()
        : const [];
  }

  @override
  Future<void> rotate({
    required String spaceId,
    required int expectedGeneration,
    required Map<String, SealedToPublicKey> spaceKeys,
    required Map<String, ({WrappedKey key, int fromEpoch})> noteKeys,
  }) => _send(
    'POST',
    _baseUrl.resolve('spaces/$spaceId/rotate'),
    payload: {
      'expectedGeneration': expectedGeneration,
      'spaceKeys': {
        for (final entry in spaceKeys.entries) entry.key: entry.value.toJson(),
      },
      'noteKeys': {
        for (final entry in noteKeys.entries)
          entry.key: {
            'key': entry.value.key.toJson(),
            'fromEpoch': entry.value.fromEpoch,
          },
      },
    },
  );

  @override
  Future<Space> transfer(String spaceId, String userId) async => _space(
    await _send(
      'POST',
      _baseUrl.resolve('spaces/$spaceId/transfer'),
      payload: {'userId': userId},
    ),
  );

  @override
  Future<void> stopSharing(String spaceId, List<WireNote> notes) => _send(
    'DELETE',
    _baseUrl.resolve('spaces/$spaceId'),
    payload: {'notes': notes.map((note) => note.toJson()).toList()},
  );

  @override
  Future<List<Block>> fetchBlocks() async {
    final body = await _send('GET', _baseUrl.resolve('blocks'));
    final blocks = body['blocks'];
    return blocks is List
        ? blocks.map(Block.fromJson).whereType<Block>().toList()
        : const [];
  }

  @override
  Future<void> block(String email) => _send(
    'POST',
    _baseUrl.resolve('blocks'),
    payload: {'email': email.trim().toLowerCase()},
  );

  @override
  Future<void> unblock(String email) => _send(
    'DELETE',
    _baseUrl.resolve(
      'blocks/${Uri.encodeComponent(email.trim().toLowerCase())}',
    ),
  );

  @override
  Future<TermsStatus> fetchTerms() async =>
      TermsStatus.fromJson(await _send('GET', _baseUrl.resolve('terms'))) ??
      TermsStatus.unknown;

  @override
  Future<TermsStatus> acceptTerms() async =>
      TermsStatus.fromJson(
        await _send(
          'POST',
          _baseUrl.resolve('terms'),
          payload: {'version': sharingTermsVersion},
        ),
      ) ??
      TermsStatus.unknown;

  @override
  Future<void> report({
    required ReportTarget target,
    required ReportReason reason,
    String? details,
    bool includeContent = false,
  }) {
    final attach = includeContent && target.canAttachContent;
    return _send(
      'POST',
      _baseUrl.resolve('reports'),
      payload: {
        'kind': target.kind.name,
        'reason': reason.wire,
        if (details != null && details.trim().isNotEmpty)
          'details': details.trim(),
        if (target.token != null) 'token': target.token,
        if (target.spaceId != null) 'spaceId': target.spaceId,
        if (target.noteId != null) 'noteId': target.noteId,
        if (target.email != null) 'email': target.email,
        // Both fields together or neither: the server refuses content that
        // arrives without the consent beside it, and so should we.
        if (attach) 'content': target.noteBody,
        'contentConsent': attach,
      },
    );
  }

  @override
  Future<AttachmentSlot> createAttachment({
    required String noteId,
    String? spaceId,
    required int bytes,
  }) async {
    final body = await _send(
      'POST',
      _baseUrl.resolve('attachments'),
      payload: {'noteId': noteId, 'spaceId': ?spaceId, 'bytes': bytes},
    );
    final id = body['id'];
    final url = body['uploadUrl'];
    if (id is! String || url is! String) {
      throw const SyncProtocolException('attachment response was malformed');
    }
    final expiresAt = body['expiresAt'];
    return AttachmentSlot(
      id: id,
      uploadUrl: Uri.parse(url),
      expiresAt: expiresAt is String ? DateTime.tryParse(expiresAt) : null,
    );
  }

  @override
  Future<void> completeAttachment(String id) =>
      _send('POST', _baseUrl.resolve('attachments/$id/complete'));

  @override
  Future<void> deleteAttachment(String id) =>
      _send('DELETE', _baseUrl.resolve('attachments/$id'), absentIsNull: true);

  @override
  Future<Map<String, Uri>> attachmentUrls(List<String> ids) async {
    if (ids.isEmpty) return const {};
    final body = await _send(
      'POST',
      _baseUrl.resolve('attachments/urls'),
      payload: {'ids': ids},
    );
    final urls = body['urls'];
    if (urls is! Map) return const {};
    return {
      for (final entry in urls.entries)
        if (entry.key is String && entry.value is Map)
          if ((entry.value as Map)['url'] is String)
            entry.key as String: Uri.parse(
              (entry.value as Map)['url'] as String,
            ),
    };
  }

  @override
  Future<void> putBlob(
    Uri url,
    Uint8List bytes, {
    void Function(double progress)? onProgress,
  }) async {
    // No authorization header: the signature is in the URL, and sending a
    // session token to object storage would leak it there for no gain.
    //
    // Timed by silence, not by length. A single deadline for the whole
    // request failed every upload that took longer than it to send — a
    // 100 MB file on an ordinary uplink never once finished — and each
    // attempt reserved a slot nothing would confirm. Here the clock restarts
    // whenever a chunk leaves, so a slow upload that is moving is left alone
    // and a stalled one is aborted, socket and all, rather than left hanging.
    final abort = Completer<void>();
    final watchdog = _Watchdog(timeout, () {
      if (!abort.isCompleted) abort.complete();
    });
    try {
      final request =
          http.AbortableStreamedRequest('PUT', url, abortTrigger: abort.future)
            ..headers['content-type'] = attachmentMime
            ..contentLength = bytes.length;
      onProgress?.call(0);
      final responseFuture = _client.send(request);
      const chunkSize = 64 * 1024;
      var sent = 0;
      // Not awaited: an aborted request stops reading the body, and a stream
      // nobody reads never finishes. The response is what fails on an abort,
      // so the response is what is waited for.
      unawaited(
        request.sink
            .addStream(() async* {
              while (sent < bytes.length) {
                final end = (sent + chunkSize).clamp(0, bytes.length);
                yield Uint8List.sublistView(bytes, sent, end);
                sent = end;
                watchdog.kick();
                onProgress?.call(sent / bytes.length);
              }
            }())
            .then((_) => request.sink.close(), onError: (_) {}),
      );
      final response = await responseFuture;
      watchdog.kick();
      await response.stream.drain<void>();
      _checkBlobStatus(response.statusCode, 'storing');
    } on SyncException {
      rethrow;
    } on http.RequestAbortedException {
      throw const SyncTransientException('upload stalled');
    } catch (error) {
      throw SyncTransientException('$error', offline: noNetwork(error));
    } finally {
      watchdog.cancel();
    }
  }

  @override
  Future<Uint8List?> getBlob(Uri url) async {
    // Silence-timed for the same reason as [putBlob]: a large file on a slow
    // connection is a long download, not a failed one.
    final abort = Completer<void>();
    final watchdog = _Watchdog(timeout, () {
      if (!abort.isCompleted) abort.complete();
    });
    try {
      final response = await _client.send(
        http.AbortableRequest('GET', url, abortTrigger: abort.future),
      );
      watchdog.kick();
      if (response.statusCode == 404) {
        await response.stream.drain<void>();
        return null;
      }
      if (response.statusCode >= 400) {
        await response.stream.drain<void>();
        _checkBlobStatus(response.statusCode, 'reading');
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.stream) {
        builder.add(chunk);
        watchdog.kick();
      }
      return builder.takeBytes();
    } on SyncException {
      rethrow;
    } on http.RequestAbortedException {
      throw const SyncTransientException('download stalled');
    } catch (error) {
      throw SyncTransientException('$error', offline: noNetwork(error));
    } finally {
      watchdog.cancel();
    }
  }

  /// Object storage's answer, sorted the way every other request's is.
  void _checkBlobStatus(int status, String doing) {
    if (status == 429 || status >= 500) {
      throw SyncTransientException('$doing an attachment failed with $status');
    }
    if (status >= 400) {
      throw SyncRefusedException(
        status,
        '$doing an attachment failed with $status',
        const {},
      );
    }
  }

  List<Space> _spaces(Object? raw) => raw is List
      ? raw.map(Space.fromJson).whereType<Space>().toList()
      : const [];

  Space _space(Map<String, Object?> body) {
    final space = Space.fromJson(body);
    if (space == null) {
      throw const SyncProtocolException('space response was malformed');
    }
    return space;
  }

  /// Returns the decoded body, or an empty map when [absentIsNull] turned a
  /// 404 into "there isn't one".
  /// The same request every call here makes — session, device and protocol
  /// headers, and the same errors — for the joining calls in `joining.dart`.
  ///
  /// Public, and on this class rather than [SyncApi], so that inviting
  /// several people or handling a space's link does not become something
  /// every implementation of [SyncApi], the test fakes included, must learn.
  Future<Map<String, Object?>> send(
    String method,
    String path, {
    Map<String, Object?>? payload,
  }) => _send(method, _baseUrl.resolve(path), payload: payload);

  Future<Map<String, Object?>> _send(
    String method,
    Uri url, {
    Map<String, Object?>? payload,
    Uint8List? bytes,
    bool absentIsNull = false,
  }) async {
    final token = await _token();
    if (token == null) throw const SyncAuthException('not signed in');

    final request = http.Request(method, url)
      ..headers['authorization'] = 'Bearer $token'
      ..headers['accept'] = 'application/json'
      // Only /sync/push reads it, but sending it everywhere costs a header
      // and means the one endpoint that matters cannot be the one that
      // forgets. The server already knows which device this is.
      ..headers[deviceHeader] = _deviceId
      // Every request says which protocol it speaks, so a server that has
      // moved on can refuse it with 426 before doing any work.
      ..headers[protocolHeader] = '$protocolVersion'
      ..headers[keyGenerationHeader] = '${_keyGeneration()}';
    if (payload != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(payload);
    } else if (bytes != null) {
      request.headers['content-type'] = 'application/octet-stream';
      request.bodyBytes = bytes;
    }

    final http.Response response;
    try {
      response = await http.Response.fromStream(
        await _client.send(request).timeout(timeout),
      );
    } on TimeoutException {
      throw const SyncTransientException('timed out');
    } catch (error) {
      // Offline, a refusal, a TLS problem: all worth retrying later.
      throw SyncTransientException('$error', offline: noNetwork(error));
    }

    final status = response.statusCode;
    if (status == 401) throw const SyncAuthException('session rejected');
    if (status == 426) {
      final body = _decode(response.body);
      final minimum = body['minimum'];
      throw SyncOutdatedException(minimum is int ? minimum : protocolVersion);
    }
    if (status == 409) {
      final body = _decode(response.body);
      final generation = body['generation'];
      if (body['error'] == 'keys-changed' && generation is int) {
        throw SyncKeysChangedException(
          generation,
          KeyChange.fromJson(body['reset']),
        );
      }
    }
    if (status == 404 && absentIsNull) return const {};
    // 429 and 5xx are the server asking for patience, not a bad request.
    if (status == 429 || status >= 500) {
      throw SyncTransientException(
        'server returned $status',
        answered: true,
        status: status,
      );
    }
    if (status >= 400) {
      final body = _decode(response.body);
      final code = body['error'];
      throw SyncRefusedException(
        status,
        code is String ? code : 'server returned $status',
        body,
      );
    }
    if (response.body.isEmpty) return const {};
    return _decode(response.body, strict: true);
  }

  Map<String, Object?> _decode(String body, {bool strict = false}) {
    if (body.isEmpty) return const {};
    try {
      final decoded = jsonDecode(body);
      return decoded is Map<String, Object?> ? decoded : const {};
    } on FormatException {
      if (strict) throw const SyncProtocolException('response was not JSON');
      return const {};
    }
  }

  void close() => _client.close();
}

/// Fires [onTimeout] once nothing has called [kick] for [timeout].
class _Watchdog {
  _Watchdog(this.timeout, this.onTimeout) {
    kick();
  }

  final Duration timeout;
  final void Function() onTimeout;
  Timer? _timer;

  void kick() {
    _timer?.cancel();
    _timer = Timer(timeout, onTimeout);
  }

  void cancel() => _timer?.cancel();
}
