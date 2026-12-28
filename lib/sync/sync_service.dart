import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../crdt/crdt.dart';
import '../data/note_attachment.dart';
import '../data/note.dart';
import '../data/notes_store.dart';
import '../data/onboarding.dart';
import '../data/tombstone.dart';
import 'aead.dart';
import 'doc_store.dart';
import 'image_sync.dart';
import 'key_wrap.dart';
import 'presence.dart';
import 'sealed_box.dart';
import 'space_keyring.dart';
import 'spaces.dart';
import 'sync_api.dart';
import 'sync_socket.dart';
import 'sync_state.dart';
import 'task_sync.dart';
import 'vault.dart';

enum SyncStatus {
  /// Nothing to do, and the last attempt succeeded.
  idle,
  syncing,

  /// This device has no network. A retry is already scheduled.
  offline,

  /// The device is online, but the server did not answer, or asked for
  /// patience. A retry is already scheduled.
  unreachable,

  /// No session, or the server rejected the one we have.
  signedOut,

  /// Signed in, but this device has not unlocked the notes yet.
  locked,

  /// This build speaks a protocol the server no longer serves. Nothing is
  /// wrong with the notes; the connection needs a newer app. No retry is
  /// scheduled — the next launch tries once more.
  outdated,

  /// Encryption was reset on another device, so the key here no longer
  /// belongs to the account. Every note stays; nothing syncs until the new
  /// passphrase or recovery key arrives.
  keysChanged,

  /// Something the server refused outright. Retrying would send the same bad
  /// request again, so it waits for a human.
  failed,
}

/// The merge engine this build writes. Matches `ENGINE_FUGUE`.
const String fugueEngine = 'fugue1';

/// Said while a shared note holds an edit this build can't open, with every
/// key it can get.
const String unopenableProblem =
    "A shared note has an edit this device can't open. Updating the app may "
    'help.';

/// Keeps every device's copy of every note the same, as it is typed.
///
/// A note is not a blob any more. Each keystroke becomes an op in a CRDT
/// document ([NoteDoc]) that merges on the device — the server holds only
/// ciphertext and cannot — and each op goes to the server sealed, takes a
/// place in its space's log, and reaches every other device over one socket
/// the moment it lands. Two people typing in one note converge to one text.
/// Nothing is ever resolved by timestamp, and nothing is forked off to the
/// side as a "conflicted copy".
///
/// Three loops, and only three:
///
/// 1. **Reconcile.** The note list changes — a keystroke, a delete, a move —
///    and every dirty note is diffed against its document. The diff becomes
///    ops, the ops go to the note's outbox, and the note is marked absorbed.
///    Runs in a microtask after each change, so it is done before any remote
///    op can be applied on top.
/// 2. **Send.** The outbox drains over the socket, one push per note in
///    flight at a time, sealed at send time under the note's current key.
///    An acknowledgement clears the entry; a disconnect puts it back; a
///    refusal is answered — a key that moved, a note somebody else seeded
///    first — and the entry goes again. With the socket down, the same
///    pushes go over HTTP on the poll.
/// 3. **Apply.** Ops arrive in seq order per space, are opened, applied to
///    the document, and the document is rendered back into the note list.
///    The editor holding that note learns of it through the list, and keeps
///    its caret. The cursor moves once per batch, after the batch is applied.
///
/// The keyring, the duties a space list reveals — grants, rotations, trips
/// home — and the attachment uploads are unchanged from the blob protocol and
/// run over HTTP as they did.
class SyncService extends ChangeNotifier implements RemoteCaretSource {
  /// Whether a launch may start the one-off repair; see
  /// [SyncState.beginLogRepair].
  ///
  /// Held back for now. Reading every log again from the start can make a
  /// note arrive at the first page that holds any of it, partial, while this
  /// device holds it whole: reconciled onto that part, the later pages then
  /// apply its edits a second time, and the words come out doubled on every
  /// device. A deleted note can come back, too, until the page holding its
  /// tombstone arrives. Until both are fixed nothing starts a repair, and a
  /// device that never ran one keeps it owed.
  static bool logRepairEnabled = false;

  /// How much plaintext one entry may hold before the next op starts
  /// another. Well under the server's limit on one sealed op,
  /// `OP_MAX_BYTES` (64 KB): an hour typed offline, a drawing moved
  /// wholesale, or a long paste, which the document cuts into inserts this
  /// size, goes up as several entries rather than one the server refuses.
  static const int coalesceLimit = NoteDoc.maxOpBytes;

  SyncService({
    required NotesStore notes,
    required SyncState state,
    required SyncApi api,
    required SpaceKeyring keyring,
    required DocStore docs,
    ImageSync? images,
    TaskSync? tasks,
    Vault? vault,
    DateTime Function()? now,
    this.sendDelay = const Duration(milliseconds: 60),
    this.minRetry = const Duration(seconds: 5),
    this.maxRetry = const Duration(minutes: 5),
    this.pollInterval = const Duration(seconds: 60),
    this.snapshotEvery = 150,
    this.rereadPages = 100,
    this.presenceThrottle = const Duration(milliseconds: 90),
    this.typingIdle = const Duration(milliseconds: 1500),
    this.presenceLinger = const Duration(milliseconds: 1500),
  }) : _notes = notes,
       _state = state,
       _api = api,
       _keyring = keyring,
       _docs = docs,
       _images = images,
       _tasks = tasks,
       _vault = vault,
       _now = now ?? DateTime.now {
    _notes.addListener(_onNotesChanged);
    _docs.beforeFlush = () {
      final saveCursors = _state.cursorsToSave();
      final absorbed = {..._absorbed};
      _absorbed.clear();
      return () {
        saveCursors();
        _notes.outboxWritten(absorbed.difference(_absorbed));
      };
    };
    tasks?.onRefusal = () {
      if (_status == SyncStatus.idle || _status == SyncStatus.failed) _settle();
    };
  }

  /// Protocol 3 shipped on this day. A note nobody has touched since was
  /// seeded whole by whichever device got there first, and holds nothing on
  /// any device that the log does not.
  static final DateTime _opLogLaunch = DateTime.utc(2026, 9, 7);

  final NotesStore _notes;
  final SyncState _state;
  final SyncApi _api;
  final SpaceKeyring _keyring;
  final DocStore _docs;
  final ImageSync? _images;
  final TaskSync? _tasks;
  final DateTime Function() _now;

  /// How long after an edit the outbox drains. Short: this is the whole
  /// difference between "live" and "laggy", and a burst of typing inside it
  /// still becomes one op rather than one per key.
  final Duration sendDelay;
  final Duration minRetry;
  final Duration maxRetry;

  /// How often to pull and push over HTTP while the socket is down. Only
  /// then: a captive portal, a proxy that will not upgrade.
  final Duration pollInterval;

  /// After this many ops on a note since its last snapshot, the next device
  /// to write it also writes a snapshot, so a device that has been away can
  /// take one document instead of replaying a year of keystrokes.
  final int snapshotEvery;

  /// How many pages one pass reads again for notes that missed an op. A
  /// read cut short there goes on from where it stopped on the next pass.
  final int rereadPages;

  /// Notes absorbed into an outbox that is not on disk yet. A flush that
  /// writes their records tells the notes store, unless a note was absorbed
  /// again after that flush began.
  final Set<String> _absorbed = {};

  Vault? _vault;
  SyncSocket? _socket;
  StreamSubscription<SocketEvent>? _socketEvents;
  Timer? _sendTimer;
  Timer? _retryTimer;

  /// Dismissals sent again on their own, and how many times in a row the
  /// server has asked them to wait.
  Timer? _hideRetry;
  int _hideFailures = 0;
  Timer? _poll;
  bool _foreground = false;
  bool _reconcileScheduled = false;
  bool _live = false;

  /// True once the socket has reported itself down on this foreground
  /// stretch. Until then a socket that exists is merely connecting, and the
  /// HTTP path waits for it rather than racing it.
  bool _socketDown = false;

  /// Notes whose pictures are on their way up, so a burst of typing does not
  /// start a second upload per keystroke.
  final Set<String> _uploading = {};
  Future<void>? _inFlight;
  Future<void>? _queued;
  int _failures = 0;
  int _requestCounter = 0;
  SyncStatus _status = SyncStatus.idle;
  String? _lastError;
  bool _disposed = false;

  /// Whether this run has asked the server which of the personal notes'
  /// attachments survived a reset, as a rejoin does before anything goes
  /// back up. See [ImageSync.forgetSwept].
  bool _sweptChecked = false;
  bool _checkingSwept = false;

  /// Spaces the socket has subscribed to on this connection.
  final Set<String> _subscribed = {};

  /// Spaces whose log this device has read to the end at least once. A note
  /// with no history here is not seeded before that: the history may be on
  /// the server already, and the seed would be refused.
  final Set<String> _caughtUp = {};

  /// Whether a note has come from the server as an untouched welcome note,
  /// new here or newly so, since this device last tidied them; see
  /// [_tidyWelcomes].
  bool _welcomeArrived = false;

  final StreamController<SharedChange> _sharedChanges =
      StreamController.broadcast();

  /// Notes that reached this device, or left it, in shared spaces somebody
  /// else owns, one batch at a time: what the in-app notices are made from.
  Stream<SharedChange> get sharedChanges => _sharedChanges.stream;

  /// Spaces the server will not sync until somebody in them has Pro, as it
  /// last said.
  ///
  /// Per space, because that is how the server answers: a free account in a
  /// space somebody Pro owns syncs that space and not its own. Nothing in one
  /// of these is subscribed to, pulled, reconciled or pushed. Its notes stay
  /// dirty, and one diff takes them up once it is covered again, instead of a
  /// month of keystrokes queued against a refusal. A space leaves only when
  /// the server serves it again, so what the UI shows never flickers.
  final Set<String> _needsPro = {};

  /// Those of [_needsPro] refused because this device is waiting for one of
  /// the account's device places, not for want of Pro: held the same way,
  /// and told apart only in what the screens say.
  final Set<String> _heldForPlace = {};

  /// Called when what holds this device back may have changed: the server
  /// said the spaces changed (a device signed out, one more bought), or it
  /// first refused this device for waiting. The account asks billing again,
  /// whose answer says whether this device has a place.
  VoidCallback? onPlacesMayHaveChanged;

  /// Notes whose push the server refused for a reason this build cannot
  /// answer, with the note's edit time then. Sending the same thing again
  /// would only be refused again, so each waits for its next edit.
  final Map<String, DateTime?> _stuck = {};
  String? _stuckError;

  /// Whether the next pass asks about [_needsPro] again. Set only by something
  /// that could have changed the answer: a purchase or a trial ending, the
  /// server saying the spaces changed, a new connection. Asking on every pass
  /// is what the builds before this one did, as fast as the network allowed.
  bool _askAboutPro = false;

  /// Pushes awaiting an acknowledgement, by request id.
  final Map<String, ({DocRecord record, OutboxEntry entry})> _awaiting = {};

  /// Where the next page of any log joins the queue. Pages are applied one at
  /// a time, in the order they arrived, never side by side.
  ///
  /// Applying one awaits — decryption, a content key — and frames that
  /// arrived in one read are handed over a microtask apart, so without this a
  /// one-op live batch finished first and moved the cursor past the page it
  /// had overtaken. The rest of that page was then taken for seen and never
  /// applied, and every later op that hung off those characters waited
  /// forever: the device kept a different note from everyone else's.
  Future<void> _logQueue = Future<void>.value();

  /// Between frames while a caret moves: a dozen a second reads as live, and
  /// a held arrow key does not become a stream of relayed frames.
  final Duration presenceThrottle;

  /// How long after the last keystroke somebody stops counting as typing.
  final Duration typingIdle;

  /// How long a caret stays after its device says it has gone. It covers the
  /// stop-then-start a typist sends on pausing (see [_flushPresence]), so
  /// that does not flicker, and reads as leaving rather than vanishing.
  final Duration presenceLinger;

  /// Presence is deliberately bounded and ephemeral. One local frame is kept
  /// and refreshed while this device is in a shared note, and at most one
  /// remote frame per device is kept until its short expiry.
  static const _presenceTtl = Duration(seconds: 30);
  static const _presenceRefresh = Duration(seconds: 10);

  /// How long a note counts as open here with nothing happening in it. Long
  /// enough to read a page; short enough that a window left open over lunch
  /// does not keep a caret in somebody else's note all afternoon.
  static const _presenceIdle = Duration(minutes: 3);
  static const _maxRemotePresence = 128;
  final Map<String, _RemotePresence> _remotePresence = {};
  final Map<String, int> _presenceMessageVersions = {};
  int _presenceMessageSerial = 0;
  final _Pulse _caretPulse = _Pulse();

  /// What this device is doing in a shared note, as last reported.
  _LocalPresence? _local;

  /// The frame last written for it, which a stop has to repeat exactly.
  _SentPresence? _sent;
  int _presenceGeneration = 0;
  Future<void> _presenceChain = Future<void>.value();
  Timer? _typingTimer;
  Timer? _presenceSendTimer;
  Timer? _presenceIdleTimer;
  Timer? _presenceRefreshTimer;
  Timer? _presenceExpiryTimer;

  SyncStatus get status => _status;
  String? get lastError => _lastError;
  DateTime? get lastSyncedAt => _state.lastSyncedAt;
  bool get isUnlocked => _vault != null;
  SpaceKeyring get keyring => _keyring;

  /// True while the socket is up: changes elsewhere reach this device
  /// without being asked for.
  bool get isLive => _live;

  /// How much of what this device can read it has read to the end, 0–1, by
  /// space: a new device's notes arriving. Null before the spaces are known.
  double? get catchUpProgress {
    final readable = [
      for (final space in _keyring.spaces)
        if (!(space.isTeam && !_keyring.holdsKey(space.id)) &&
            !_needsPro.contains(space.id))
          space.id,
    ];
    if (readable.isEmpty) return _keyring.personal == null ? null : 1;
    return readable.where(_caughtUp.contains).length / readable.length;
  }

  /// Spaces held back until somebody in them has Pro.
  Set<String> get spacesNeedingPro =>
      Set.unmodifiable(_needsPro.difference(_heldForPlace));

  /// Whether this account's own notes are held back for want of Pro.
  bool get personalNeedsPro {
    final personal = _keyring.personal;
    return personal != null &&
        _needsPro.contains(personal.id) &&
        !_heldForPlace.contains(personal.id);
  }

  /// Whether this account's own notes are held back because this device is
  /// waiting for one of the account's device places.
  bool get waitingForPlace {
    final personal = _keyring.personal;
    return personal != null && _heldForPlace.contains(personal.id);
  }

  /// Whether any space is held back because this device is waiting.
  bool get holdsForPlace => _heldForPlace.isNotEmpty;

  /// Whether the server holds a space back with [code] until something
  /// changes, rather than refusing what was sent.
  static bool _holds(Object? code) =>
      code == proRequiredCode || code == deviceWaitingCode;

  /// A purchase, refund, or trial transition may have changed coverage.
  void recheckCoverage() {
    if (_disposed || _vault == null || _needsPro.isEmpty) return;
    _askAboutPro = true;
    unawaited(syncNow());
  }

  /// The account's plan changed, which Kapy AI's chats follow.
  void planChanged() => _tasks?.planChanged();

  /// Everyone else with [noteId] open, one entry per person however many of
  /// their devices have it, in the order they arrived.
  List<Collaborator> collaboratorsIn(String noteId) =>
      _collaborators((presence) => presence.noteId == noteId);

  /// Everyone else with any note of [spaceId] open.
  List<Collaborator> collaboratorsInSpace(String spaceId) =>
      _collaborators((presence) => presence.spaceId == spaceId);

  /// Every note somebody else has open right now, for the note list.
  Map<String, List<Collaborator>> get collaboratorsByNote {
    final noteIds = {
      for (final presence in _remotePresence.values) presence.noteId,
    };
    return {
      for (final noteId in noteIds)
        if (collaboratorsIn(noteId) case final people when people.isNotEmpty)
          noteId: people,
    };
  }

  /// Whoever is typing in [noteId] right now, alphabetically, so the footer
  /// does not reshuffle its sentence as they take turns.
  List<Collaborator> typistsIn(String noteId) => List.unmodifiable(
    collaboratorsIn(noteId).where((person) => person.typing).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
  );

  /// What to call each collaborator typing in [noteId], alphabetically.
  List<String> typingNamesFor(String noteId) =>
      List.unmodifiable([for (final person in typistsIn(noteId)) person.name]);

  List<Collaborator> _collaborators(bool Function(_RemotePresence) where) {
    final now = DateTime.now();
    final byUser = <String, _RemotePresence>{};
    for (final presence in _remotePresence.values) {
      if (!where(presence) || !presence.expiresAt.isAfter(now)) continue;
      final seen = byUser[presence.userId];
      if (seen == null || (presence.typing && !seen.typing)) {
        byUser[presence.userId] = presence;
      }
    }
    return [for (final presence in byUser.values) _collaborator(presence)];
  }

  Collaborator _collaborator(_RemotePresence presence) {
    final space = _keyring.byId(presence.spaceId);
    final member = space?.member(presence.userId);
    return Collaborator(
      userId: presence.userId,
      name: space?.shortNameOf(presence.userId) ?? 'Someone',
      fullName: member?.displayName ?? 'Someone',
      image: member?.image,
      typing: presence.typing,
    );
  }

  @override
  Listenable get caretChanges => _caretPulse;

  /// Other people's carets in [noteId], resolved against the note's document.
  ///
  /// A caret whose characters have not arrived yet — the frame outran the ops
  /// it points into — is drawn where that device's previous caret was, which
  /// is exactly right for text that has not changed here yet either.
  @override
  RemoteCarets caretsFor(String noteId) {
    if (_remotePresence.isEmpty || !_docs.isLoaded) return RemoteCarets.empty;
    final record = _docs.get(noteId);
    if (record == null) return RemoteCarets.empty;
    final now = DateTime.now();
    NoteDoc? doc;
    final carets = <RemoteCaret>[];
    for (final entry in _remotePresence.entries) {
      final presence = entry.value;
      if (presence.noteId != noteId || !presence.expiresAt.isAfter(now)) {
        continue;
      }
      final wanted = presence.selection;
      if (wanted == null) continue;
      doc ??= record.doc;
      final shown = _knows(doc, wanted)
          ? wanted
          : presence.fallback != null && _knows(doc, presence.fallback!)
          ? presence.fallback!
          : null;
      if (shown == null) continue;
      carets.add(
        RemoteCaret(
          id: entry.key,
          userId: presence.userId,
          name:
              _keyring.byId(presence.spaceId)?.shortNameOf(presence.userId) ??
              'Someone',
          base: doc.offsetOf(shown.base),
          extent: doc.offsetOf(shown.extent),
          typing: presence.typing,
          movedAt: presence.movedAt,
          leaving: presence.leaving,
        ),
      );
    }
    if (doc == null || carets.isEmpty) return RemoteCarets.empty;
    return RemoteCarets(text: doc.text, carets: List.unmodifiable(carets));
  }

  static bool _knows(NoteDoc doc, AnchoredSelection selection) =>
      doc.knows(selection.base) && doc.knows(selection.extent);

  /// Records what this device is doing in [noteId]: where its caret is, as
  /// offsets into [text], and whether that came with an edit.
  ///
  /// Cheap enough for every keystroke and every caret move. Nothing is sealed
  /// or sent here: frames go out at most every [presenceThrottle], and only
  /// when what they would say has changed. A note that is not shared, or not
  /// this account's to edit, ends any presence instead.
  void reportPresence(
    String noteId, {
    int? base,
    int? extent,
    String? text,
    bool edited = false,
  }) {
    if (_disposed || _vault == null) return;
    final note = _notes.byId(noteId);
    final spaceId = note?.spaceId;
    final space = _keyring.byId(spaceId);
    final key = spaceId == null ? null : _keyring.keyFor(spaceId);
    if (spaceId == null ||
        space == null ||
        !space.isTeam ||
        !space.canEdit ||
        key == null) {
      leaveNote();
      return;
    }

    var local = _local;
    if (local == null || local.noteId != noteId || local.spaceId != spaceId) {
      leaveNote();
      local = _local = _LocalPresence(
        noteId: noteId,
        spaceId: spaceId,
        key: key,
      );
    } else {
      // A rotation replaces the space key; later frames seal under the new one.
      local.key = key;
    }
    if (base != null && extent != null && text != null) {
      local
        ..base = base
        ..extent = extent
        ..text = text;
    }
    if (edited) {
      local.typing = true;
      _typingTimer?.cancel();
      final typist = local;
      _typingTimer = Timer(typingIdle, () {
        if (!identical(_local, typist)) return;
        typist.typing = false;
        _schedulePresenceSend();
      });
    }
    _presenceIdleTimer?.cancel();
    _presenceIdleTimer = Timer(_presenceIdle, () => leaveNote(noteId));
    _schedulePresenceSend();
  }

  /// Records a keystroke in [noteId] without moving the reported caret.
  void reportTyping(String noteId) => reportPresence(noteId, edited: true);

  /// Ends this device's presence, or only if it is still in [noteId]: a
  /// disposed editor must not end the presence of the note that replaced it.
  void leaveNote([String? noteId]) {
    final local = _local;
    if (noteId != null && local?.noteId != noteId) return;
    _presenceGeneration++;
    _local = null;
    _typingTimer?.cancel();
    _typingTimer = null;
    _presenceSendTimer?.cancel();
    _presenceSendTimer = null;
    _presenceIdleTimer?.cancel();
    _presenceIdleTimer = null;
    _presenceRefreshTimer?.cancel();
    _presenceRefreshTimer = null;
    final sent = _sent;
    _sent = null;
    if (sent != null) _writePresence(sent.spaceId, sent.box, active: false);
  }

  /// Changes the server has not acknowledged yet.
  int get pendingCount => _docs.pendingCount;
  bool get hasPendingChanges => pendingCount > 0 || _notes.hasPendingChanges;

  // -------------------------------------------------------------------------
  // Lifecycle
  // -------------------------------------------------------------------------

  /// Hands the service the master key. Called after an unlock, or at launch
  /// with the key read back from the platform keystore.
  void unlock(Vault vault) {
    _vault = vault;
    if (_status == SyncStatus.locked) _setStatus(SyncStatus.idle);
    _connect();
    _scheduleReconcile();
  }

  /// Opens the socket and keeps it open. Called when the app is in the
  /// foreground — which on desktop includes a window that has merely lost
  /// focus, because a stale open window is exactly what this exists for.
  void resume() {
    _foreground = true;
    _connect();
  }

  /// Closes it. Only for a real backgrounding: the OS is about to kill the
  /// socket anyway, and a radio held awake for it is battery nobody agreed
  /// to spend. Everything unsent stays in the outbox.
  void pause() {
    _foreground = false;
    leaveNote();
    _disconnect();
    _stopPolling();
    unawaited(_docs.flush());
  }

  /// Writes the merge state to disk now, rather than when its timer comes
  /// round. For the way out of the app and into the background: a record
  /// left behind the note list on disk comes back after a relaunch as a
  /// document missing words the note still shows.
  Future<void> flush() => _docs.flush();

  /// Takes the notes' latest edits into their documents and the task index
  /// now, not a microtask and a task pass later, for a screen that has just
  /// written a task and reads the index back. What that owes the server
  /// goes on the usual schedule.
  Future<void> reconcileTasksNow() async {
    await _docs.load();
    _reconcileDirty();
    _scheduleSend();
    await _tasks?.reconcile();
  }

  /// Signing out. Sync stops; the notes stay exactly where they are.
  /// Told when the server says encryption was reset elsewhere. The account
  /// decides what happens to the key; this only stops.
  void Function(SyncKeysChangedException error)? onKeysChanged;

  bool get _halted =>
      _status == SyncStatus.outdated || _status == SyncStatus.keysChanged;

  void _keysChanged(SyncKeysChangedException error) {
    _lastError = error.message;
    _sendTimer?.cancel();
    _sendTimer = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    _stopPolling();
    _disconnect();
    _setStatus(SyncStatus.keysChanged);
    onKeysChanged?.call(error);
  }

  void lock() {
    leaveNote();
    _vault = null;
    _needsPro.clear();
    _heldForPlace.clear();
    _askAboutPro = false;
    _sendTimer?.cancel();
    _sendTimer = null;
    _retryTimer?.cancel();
    _retryTimer = null;
    _disconnect();
    _stopPolling();
    _setStatus(SyncStatus.locked);
  }

  /// Asks for a sync soon. Kept for callers that used to schedule a pass:
  /// now it reconciles what changed and drains the outbox.
  void requestSync() {
    if (_disposed || _vault == null) return;
    if (_halted) return;
    _scheduleReconcile();
    if (!_live) _scheduleRetry(soon: true);
  }

  /// Runs a full pass now: refreshes the spaces, does the duties, catches up
  /// every space — over the socket if it is up, over HTTP if not — and
  /// drains the outbox. Single-flight, with one follow-up for callers that
  /// asked mid-pass. Until that follow-up ends, every caller joins it: one
  /// who asks after the pass ends but before the follow-up starts would
  /// otherwise run a pass beside it.
  Future<void> syncNow() {
    if (_queued case final queued?) return queued;
    final current = _inFlight;
    if (current != null) {
      return _queued ??= current
          .whenComplete(() {})
          .then((_) => _startPass())
          .whenComplete(() => _queued = null);
    }
    return _startPass();
  }

  Future<void> _startPass() {
    final pass = _run().whenComplete(() => _inFlight = null);
    _inFlight = pass;
    return pass;
  }

  Future<void> _run() async {
    final vault = _vault;
    if (vault == null) {
      _setStatus(SyncStatus.locked);
      return;
    }
    if (_halted) return;
    _retryTimer?.cancel();
    _retryTimer = null;
    _setStatus(SyncStatus.syncing);

    try {
      await _docs.load();
      if (logRepairEnabled && _state.beginLogRepair()) {
        // Every log is read again from the start, and nothing goes up into a
        // space until its reading is done; see [_republishIfOwed].
        _subscribed.clear();
        _caughtUp.clear();
      }
      await _keyring.refresh(_api, vault);
      final personal = _keyring.personal;
      if (personal != null) _state.adoptPersonalSpace(personal.id);
      await _duties(vault);
      _forgetDepartedSpaces();
      _applyHidden();
      if (_live) {
        _subscribeAll();
        for (final spaceId in _subscribed.toList()) {
          try {
            await _rereadUnread(spaceId);
          } on SyncException catch (error) {
            debugPrint('KapyNotes: could not read again: ${error.message}');
          }
        }
      } else if (_socket == null || _socketDown) {
        await _pullAllOverHttp();
      }
      await _finishLostUnshares();
      _reconcileDirty();
      _tidyWelcomes();
      await _drain();
      await _tasks?.run();
      await _sendHidden();
      _failures = 0;
      _state.recordSync(_now());
      _settle();
    } on SyncAuthException catch (error) {
      // The account asks the server whether the session has really gone, and
      // signs out only if it has. Until then this is one more failure.
      _lastError = error.message;
      _setStatus(SyncStatus.signedOut);
      _scheduleRetry();
    } on SyncOutdatedException catch (error) {
      _lastError = error.message;
      _stopPolling();
      _disconnect();
      _setStatus(SyncStatus.outdated);
    } on SyncKeysChangedException catch (error) {
      _keysChanged(error);
    } on SyncTransientException catch (error) {
      _lastError = error.message;
      _setStatus(_waitingOn(error));
      _scheduleRetry();
    } on SyncException catch (error) {
      // Every path that can meet one handles it per space, so this is only
      // a net: a space held back is not a failure of the pass.
      if (error is SyncRefusedException && _holds(error.code)) {
        final spaceId = error.body['spaceId'];
        if (spaceId is String) _holdForPro(spaceId, error.code);
        _setStatus(SyncStatus.idle);
        return;
      }
      _lastError = error.message;
      _setStatus(SyncStatus.failed);
    }
  }

  // -------------------------------------------------------------------------
  // The socket
  // -------------------------------------------------------------------------

  void _connect() {
    if (_disposed || !_foreground || _vault == null) return;
    if (_halted) return;
    if (_socket != null) return;
    final socket = _api.openSocket();
    _socket = socket;
    _socketEvents = socket.events.listen(_onSocketEvent);
    socket.connect();
  }

  void _disconnect() {
    final socket = _socket;
    _socket = null;
    unawaited(_socketEvents?.cancel());
    _socketEvents = null;
    _subscribed.clear();
    _wentDown();
    unawaited(socket?.close());
  }

  void _wentDown() {
    if (_live) {
      _live = false;
      if (!_disposed) notifyListeners();
    }
    // Whatever was in flight may or may not have landed; the server will
    // recognise a repeat by its device counter, so it simply goes again.
    for (final waiting in _awaiting.values) {
      waiting.entry.inFlight = false;
    }
    _awaiting.clear();
    _clearRemotePresence();
  }

  void _onSocketEvent(SocketEvent event) {
    if (_disposed) return;
    switch (event.kind) {
      case SocketEventKind.connected:
        _live = true;
        _socketDown = false;
        _subscribed.clear();
        _stopPolling();
        // Whatever the server said about Pro while this was away — a
        // purchase on another device — is only learned by asking.
        _askAboutPro = _needsPro.isNotEmpty;
        notifyListeners();
        // A pass on every connect: the spaces may have changed while the
        // socket was down, and the subscription needs the current list.
        unawaited(syncNow());
      case SocketEventKind.disconnected:
        final first = !_socketDown;
        _socketDown = true;
        _wentDown();
        _startPolling();
        // The first time it goes down, catch up over HTTP at once rather
        // than at the next poll; the outbox goes the same way.
        if (first) unawaited(syncNow());
      case SocketEventKind.message:
        unawaited(_onMessage(event.message!));
    }
  }

  /// Subscribes to every space this device can read that it has not
  /// subscribed to on this connection.
  void _subscribeAll() {
    final socket = _socket;
    if (socket == null || !_live) return;
    final wanted = <String, int>{};
    for (final space in _keyring.spaces) {
      if (space.isTeam && !_keyring.holdsKey(space.id)) continue;
      if (_subscribed.contains(space.id)) continue;
      if (_needsPro.contains(space.id) && !_askAboutPro) continue;
      wanted[space.id] = _state.cursorFor(space.id);
    }
    if (wanted.isEmpty) {
      _askAboutPro = false;
      return;
    }
    if (socket.send({'t': 'sub', 'spaces': wanted})) {
      _subscribed.addAll(wanted.keys);
      _askAboutPro = false;
    }
  }

  Future<void> _onMessage(Map<String, Object?> message) async {
    final vault = _vault;
    if (vault == null) return;
    switch (message['t']) {
      case 'ops':
        final batch = OpsBatch.fromJson(message);
        if (batch != null) await _applyBatch(vault, batch);
      case 'synced':
        final spaceId = message['spaceId'];
        if (spaceId is String) {
          // Behind the pages it follows: the space is not read to the end
          // until they have been applied, only sent.
          await _inLogOrder(() async {
            _servedAgain(spaceId);
            _caughtUp.add(spaceId);
            _republishIfOwed(spaceId);
            _resendPresence(spaceId);
            _reconcileDirty();
            _tidyWelcomes();
            _scheduleSend();
          });
        }
      case 'ack':
        await _onAck(message);
      case 'spaces':
        // What this account may see has changed, and a purchase or a refund
        // is among the things that change it.
        _askAboutPro = _needsPro.isNotEmpty;
        onPlacesMayHaveChanged?.call();
        unawaited(syncNow());
      case 'error':
        final spaceId = message['spaceId'];
        if (spaceId is String) _subscribed.remove(spaceId);
        if (spaceId is String && _holds(message['error'])) {
          // Not a pass: asking again would be refused again. It waits for
          // something that could change the answer; see [_askAboutPro].
          _holdForPro(spaceId, message['error']! as String);
        } else if (spaceId is String) {
          debugPrint('KapyNotes: socket error: ${message['error']}');
          unawaited(syncNow());
        } else {
          // About no one space, so about the subscription as a whole. Every
          // space asks again: until each is read to the end nothing is sent
          // into it, and left subscribed, none would be until the socket
          // reconnected. After a pause, since a server that failed once may
          // well fail again at once.
          debugPrint('KapyNotes: socket error: ${message['error']}');
          _subscribed.clear();
          _scheduleRetry();
        }
      case 'pong':
        break;
      case 'presence':
        await _onPresence(message);
      case 'tasks':
        unawaited(_tasks?.run());
    }
  }

  void _schedulePresenceSend() {
    _presenceSendTimer ??= Timer(presenceThrottle, () {
      _presenceSendTimer = null;
      _flushPresence();
    });
  }

  /// Seals and writes what this device is doing, if that has changed.
  ///
  /// The payload names the note under one of two keys, and the choice is the
  /// whole of the compatibility story. Builds before carets read any frame
  /// with a `noteId` as somebody typing, and hold it until a stop repeating
  /// that exact frame arrives. So a typing frame says `noteId`, a quiet one
  /// says `note` — which those builds pass over — and a typist who pauses
  /// withdraws the typing frame before announcing the quiet one, or they
  /// would be shown typing for as long as they sat in the note.
  void _flushPresence() {
    final local = _local;
    if (local == null || _disposed) return;
    final selection = _anchoredSelection(local);
    final plain = <String, Object?>{
      local.typing ? 'noteId' : 'note': local.noteId,
      'v': 2,
      if (selection != null) 'sel': selection.toJson(),
    };
    final json = jsonEncode(plain);
    final sent = _sent;
    if (sent != null && sent.json == json && sent.spaceId == local.spaceId) {
      return;
    }
    final generation = _presenceGeneration;
    final key = local.key;
    final typing = local.typing;
    // Padded to a fixed step, so the ciphertext's length says nothing about
    // how far into a note a caret is. JSON ignores the trailing spaces.
    final padded = json.padRight((json.length ~/ 64 + 1) * 64);
    _presenceChain = _presenceChain
        .then((_) async {
          final box = await sealBytes(
            Uint8List.fromList(utf8.encode(padded)),
            key,
          );
          if (_disposed ||
              generation != _presenceGeneration ||
              !identical(_local, local)) {
            return;
          }
          final previous = _sent;
          if (previous != null && previous.typing && !typing) {
            _writePresence(previous.spaceId, previous.box, active: false);
          }
          final next = _SentPresence(
            spaceId: local.spaceId,
            box: box,
            json: json,
            typing: typing,
          );
          _sent = next;
          _writePresence(next.spaceId, next.box, active: true);
          _presenceRefreshTimer ??= Timer.periodic(_presenceRefresh, (_) {
            final current = _sent;
            if (current != null) {
              _writePresence(current.spaceId, current.box, active: true);
            }
          });
        })
        .catchError((Object error) {
          debugPrint('KapyNotes: presence not sent: $error');
        });
  }

  /// The reported caret as the characters it sits after, or null while the
  /// note has no document to anchor into yet.
  AnchoredSelection? _anchoredSelection(_LocalPresence local) {
    final text = local.text;
    if (text == null || !_docs.isLoaded) return null;
    final record = _docs.get(local.noteId);
    if (record == null) return null;
    final doc = record.doc;
    var base = local.base;
    var extent = local.extent;
    final current = doc.text;
    if (text != current) {
      // The editor can hold blank lines an append session has not committed,
      // or be a keystroke past what the document has absorbed. Offsets are
      // mapped across the difference rather than pinned to whatever
      // character they happen to land beside.
      final edit = diffTexts(text, current);
      base = mapOffsetAcross(edit, base);
      extent = mapOffsetAcross(edit, extent);
    }
    return AnchoredSelection(doc.anchorAt(base), doc.anchorAt(extent));
  }

  void _writePresence(String spaceId, SealedBox box, {required bool active}) {
    final socket = _socket;
    if (socket == null || !_live || !_subscribed.contains(spaceId)) return;
    socket.send({
      't': 'presence',
      'spaceId': spaceId,
      'active': active,
      'payload': box.toJson(),
    });
  }

  void _resendPresence(String spaceId) {
    final sent = _sent;
    if (sent != null && sent.spaceId == spaceId) {
      _writePresence(spaceId, sent.box, active: true);
    }
  }

  Future<void> _onPresence(Map<String, Object?> message) async {
    final userId = message['userId'];
    final deviceId = message['deviceId'];
    final spaceId = message['spaceId'];
    final active = message['active'];
    if (userId is! String ||
        deviceId is! String ||
        spaceId is! String ||
        active is! bool ||
        userId == _keyring.userId) {
      return;
    }
    final id = '$userId|$deviceId';
    final version = ++_presenceMessageSerial;
    _presenceMessageVersions[id] = version;
    if (!active) {
      _presenceMessageVersions.remove(id);
      _beginLeaving(id);
      return;
    }

    try {
      final box = SealedBox.fromJson(message['payload']);
      final key = _keyring.keyFor(spaceId);
      if (box == null || key == null) return;
      final clear = await openBytes(box, key);
      if (clear == null || _presenceMessageVersions[id] != version) return;
      final decoded = jsonDecode(utf8.decode(clear));
      if (decoded is! Map) return;
      // `noteId` is a typist, from this build or an older one; `note` is
      // somebody who is only there. See [_flushPresence].
      final typingIn = decoded['noteId'];
      final quietIn = decoded['note'];
      final noteId = typingIn is String
          ? typingIn
          : quietIn is String
          ? quietIn
          : null;
      if (noteId == null || noteId.isEmpty || noteId.length > 64) return;
      final typing = typingIn is String;
      final selection = AnchoredSelection.fromJson(decoded['sel']);

      final previous = _remotePresence[id];
      if (previous == null && _remotePresence.length >= _maxRemotePresence) {
        final oldest = _remotePresence.entries.reduce(
          (a, b) => a.value.expiresAt.isBefore(b.value.expiresAt) ? a : b,
        );
        _remotePresence.remove(oldest.key);
      }
      final now = DateTime.now();
      final samePlace =
          previous != null &&
          previous.noteId == noteId &&
          previous.spaceId == spaceId;
      final moved = !samePlace || previous.selection != selection;
      _remotePresence[id] = _RemotePresence(
        userId: userId,
        spaceId: spaceId,
        noteId: noteId,
        typing: typing,
        selection: selection,
        // Kept in case the new caret points at characters still on their way.
        fallback: samePlace
            ? (moved ? previous.selection : previous.fallback)
            : null,
        movedAt: moved || typing ? now : previous.movedAt,
        expiresAt: now.add(_presenceTtl),
      );
      _schedulePresenceExpiry();
      _caretPulse.pulse();
      final rosterChanged =
          !samePlace || previous.leaving || previous.typing != typing;
      if (rosterChanged && !_disposed) notifyListeners();
    } on FormatException {
      // Opaque presence from a newer or corrupt client is safe to ignore.
    } finally {
      if (_presenceMessageVersions[id] == version) {
        _presenceMessageVersions.remove(id);
      }
    }
  }

  /// A device said it has gone. Its typing ends at once; the rest lingers for
  /// [presenceLinger], in case what follows is the same person carrying on.
  void _beginLeaving(String id) {
    final presence = _remotePresence[id];
    if (presence == null || presence.leaving) return;
    _remotePresence[id] = presence.leavingBy(
      DateTime.now().add(presenceLinger),
    );
    _schedulePresenceExpiry();
    _caretPulse.pulse();
    if (presence.typing && !_disposed) notifyListeners();
  }

  void _schedulePresenceExpiry() {
    _presenceExpiryTimer?.cancel();
    _presenceExpiryTimer = null;
    if (_remotePresence.isEmpty) return;
    final now = DateTime.now();
    final expiry = _remotePresence.values
        .map((presence) => presence.expiresAt)
        .reduce((a, b) => a.isBefore(b) ? a : b);
    final delay = expiry.difference(now);
    _presenceExpiryTimer = Timer(
      delay.isNegative ? Duration.zero : delay,
      _expirePresence,
    );
  }

  void _expirePresence() {
    final now = DateTime.now();
    final before = _remotePresence.length;
    _remotePresence.removeWhere((_, value) => !value.expiresAt.isAfter(now));
    _schedulePresenceExpiry();
    if (_remotePresence.length != before && !_disposed) {
      _caretPulse.pulse();
      notifyListeners();
    }
  }

  void _clearRemotePresence() {
    _presenceExpiryTimer?.cancel();
    _presenceExpiryTimer = null;
    _presenceMessageSerial++;
    _presenceMessageVersions.clear();
    if (_remotePresence.isEmpty) return;
    _remotePresence.clear();
    if (!_disposed) {
      _caretPulse.pulse();
      notifyListeners();
    }
  }

  // -------------------------------------------------------------------------
  // Reconcile: local edits become ops
  // -------------------------------------------------------------------------

  void _onNotesChanged() => _scheduleReconcile();

  void _scheduleReconcile() {
    if (_disposed || _reconcileScheduled) return;
    _reconcileScheduled = true;
    // A microtask, not a timer: it runs after the change that scheduled it
    // and before any socket event, so a remote op is never applied on top of
    // a keystroke the document has not absorbed yet.
    scheduleMicrotask(() {
      _reconcileScheduled = false;
      if (_disposed) return;
      _reconcileDirty();
      _scheduleSend();
    });
  }

  /// Diffs every dirty note against its document and turns the difference
  /// into outbox entries. Synchronous once the store is loaded, which is
  /// what lets [_applyBatch] rely on it.
  void _reconcileDirty() {
    if (_vault == null || !_docs.isLoaded) return;
    final personal = _keyring.personal;
    if (personal == null) return;

    for (final note in _notes.dirtyNotes) {
      if (_holdsBack(note)) continue;
      final spaceId = note.spaceId ?? personal.id;
      // Left dirty, not diffed: the diff is taken once, when it can go.
      if (_needsPro.contains(spaceId)) continue;
      final space = _keyring.byId(spaceId);
      if (space == null) continue;
      if (!space.canEdit) continue;
      if (space.isTeam && !_keyring.holdsKey(spaceId)) continue;

      var current = note;
      // A team note gets a content key on its first write, and a fresh one
      // after a removal: the write that rotates must seal under a key the
      // removed person never had.
      if (space.isTeam) {
        final stale =
            current.contentKey == null ||
            current.contentKeyGeneration < space.keyGeneration ||
            space.rotationPending;
        if (stale) {
          _notes.adoptKey(
            current.id,
            contentKey: randomKey(),
            contentKeyEpoch: current.contentKey == null
                ? 1
                : current.contentKeyEpoch + 1,
            contentKeyGeneration: space.keyGeneration,
          );
          current = _notes.byId(current.id) ?? current;
        }
      }

      // Pictures go up before the text that holds them: the ops carry the
      // server ids, and a note described before its images exist would
      // describe pictures nobody could ask for.
      if (_images != null &&
          current.attachments.any((ref) => !ref.isUploaded)) {
        if (_uploading.add(current.id)) {
          unawaited(_uploadThenReconcile(current));
        }
        continue;
      }

      final record = _docs.get(current.id);
      if (record == null || (record.offline && !record.seeded)) {
        if (!_caughtUp.contains(spaceId)) continue;
        if (_welcomesSomebodyBack(current, spaceId)) {
          if (record != null) _docs.remove(current.id);
          _notes.delete(current.id);
          continue;
        }
        _seed(current, spaceId, record);
      } else {
        _reconcileInto(record, current, spaceId);
      }
      _notes.markAbsorbed([current]);
      _absorbed.add(current.id);
      _docs.markDirty(current.id);
      _tasks?.schedule();
    }

    for (final stone in _notes.dirtyTombstones) {
      final spaceId = stone.spaceId ?? personal.id;
      if (_needsPro.contains(spaceId)) continue;
      final space = _keyring.byId(spaceId);
      if (space == null) continue;
      final record = _docs.get(stone.id);
      // A tombstone beside a live copy elsewhere is a move, and the move's
      // own entry tells the server where the note went.
      final live = _notes.byId(stone.id);
      if (live != null && (live.spaceId ?? personal.id) != spaceId) {
        if (record != null && record.spaceId == spaceId) continue;
        _notes.markSynced(tombstones: [stone]);
        continue;
      }
      if (space.isTeam && !space.isOwner) {
        // Only the owner deletes a shared note for everyone. Anyone else's
        // Delete takes it out of their own notes and is never sent, so it
        // needs no right to edit: a viewer's is dismissed the same way.
        _notes.dismiss(
          stone,
          joinedAt: space.member(_keyring.userId)?.joinedAt,
        );
        continue;
      }
      if (!space.canEdit) continue;
      if (record == null || record.isLocal) {
        // Deleted before it was ever seeded: the server never had it.
        _notes.markSynced(tombstones: [stone]);
        continue;
      }
      if (record.outbox.any((entry) => entry.deleted == true)) continue;
      record.outbox.add(
        OutboxEntry(id: _nextRequestId(), spaceId: spaceId, deleted: true),
      );
      _docs.markDirty(stone.id);
      _tasks?.schedule();
    }
  }

  /// A blank new note the server has never had waits on this device, left
  /// dirty, until something is written in it: one opened and left sends
  /// nothing, and its first letter sends it whole, with whatever it was
  /// filed under meanwhile. A note the server has, emptied, still goes.
  bool _holdsBack(Note note) =>
      (note.isBlank || note.isUntouchedDayEntry) && _docs.neverSent(note.id);

  /// The welcome note is for somebody starting. A copy this device made
  /// before it signed in to an account that already has notes, or had them
  /// once, is asked only now, when that account's own notes have been read to
  /// the end and the server still has never had this one: until then it waits
  /// here unsent, like any new note. It goes from this device rather than up,
  /// so no account gathers one per device. Typed into, it is their note.
  bool _welcomesSomebodyBack(Note note, String spaceId) =>
      spaceId == _keyring.personal?.id &&
      _state.cursorFor(spaceId) > 0 &&
      Onboarding.isUntouchedWelcome(note);

  Set<String> _untouchedWelcomes(Iterable<String> ids) => {
    for (final id in ids)
      if (_notes.byId(id) case final note?
          when Onboarding.isUntouchedWelcome(note))
        id,
  };

  /// Builds before [_welcomesSomebodyBack] sent up a welcome note from every
  /// device that signed in, so an account can hold one per device. Once this
  /// device has read its own notes to the end, every untouched copy the
  /// server has but one goes to Recently deleted. The one kept is the oldest,
  /// by when it was made and then by id, which every device reads the same:
  /// two devices tidying at once keep the same one. Once per account, and
  /// again only when another copy arrives, as one from an older build that
  /// signs in later.
  void _tidyWelcomes() {
    final personal = _keyring.personal;
    if (personal == null || !_caughtUp.contains(personal.id)) return;
    if (_state.welcomesTidied && !_welcomeArrived) return;
    _welcomeArrived = false;
    _state.welcomesTidiedNow();
    final copies = [
      for (final note in _notes.notes)
        if (note.spaceId == null &&
            Onboarding.isUntouchedWelcome(note) &&
            !_docs.neverSent(note.id))
          note,
    ];
    if (copies.length < 2) return;
    copies.sort((a, b) {
      final made = a.createdAt.compareTo(b.createdAt);
      return made != 0 ? made : a.id.compareTo(b.id);
    });
    _notes.trashAll([for (final note in copies.skip(1)) note.id]);
  }

  Future<void> _uploadThenReconcile(Note note) async {
    final images = _images;
    if (images == null) return;
    try {
      final uploaded = await images.upload(note);
      if (!identical(uploaded, note)) {
        // One ref at a time, against the note as it is *now*. The upload may
        // have taken a while, and the user may have been typing throughout.
        for (final ref in uploaded.attachments) {
          if (ref.attachmentId == null) continue;
          _notes.updateAttachment(note.id, ref.hash, (current) {
            // A picture minted two ids, and both have to land or the preview
            // is orphaned on the server and re-uploaded on every sync.
            if (current is NoteImageRef && ref is NoteImageRef) {
              return current.copyWith(
                attachmentId: ref.attachmentId,
                thumbId: ref.thumbId,
              );
            }
            return current.copyWith(attachmentId: ref.attachmentId);
          }, key: ref.key);
        }
      }
      if (uploaded.attachments.every((ref) => ref.isUploaded)) {
        _scheduleReconcile();
      } else {
        // A failed object-store request used to start another upload in the
        // next microtask forever. Backoff keeps RAM, radio and quota use flat
        // while the network or storage service is unavailable.
        _scheduleRetry();
      }
    } on SyncException catch (error) {
      debugPrint('KapyNotes: image upload deferred: ${error.message}');
    } finally {
      _uploading.remove(note.id);
    }
  }

  /// The note's first bytes on the server: a snapshot, marked as a seed so
  /// two devices holding the same old note cannot both write it. Taken from
  /// [local] when this device has been keeping one for it, so the anchors
  /// its tasks were given while signed out are the ones every device gets.
  void _seed(Note note, String spaceId, [DocRecord? local]) {
    final record = local ?? _docs.create(note.id, spaceId);
    record
      ..spaceId = spaceId
      ..offline = false
      ..outbox.removeWhere((entry) => !entry.inFlight);
    record.doc.reconcile(
      body: note.body,
      formats: note.formats,
      attachments: note.attachments,
      drawing: note.drawing,
      createdAt: note.createdAt,
      archivedAt: note.archivedAt,
      hiddenAt: note.hiddenAt,
      trashedAt: note.trashedAt,
      now: _now(),
      near: _notes.takeEdit(note.id),
    );
    record.outbox.add(
      OutboxEntry(
        id: _nextRequestId(),
        spaceId: spaceId,
        snapshot: record.doc.toSnapshot(),
        covers: _state.cursorFor(spaceId),
        seed: true,
      ),
    );
    _docs.markDirty(note.id);
  }

  void _reconcileInto(DocRecord record, Note note, String spaceId) {
    final ops = record.doc.reconcile(
      body: note.body,
      formats: note.formats,
      attachments: note.attachments,
      drawing: note.drawing,
      createdAt: note.createdAt,
      archivedAt: note.archivedAt,
      hiddenAt: note.hiddenAt,
      trashedAt: note.trashedAt,
      now: _now(),
      near: _notes.takeEdit(note.id),
    );
    var changed = record.offline;
    if (record.spaceId != spaceId) {
      // Moved. The whole document seeds the new space, and the server
      // tombstones the old one in the same transaction.
      record.outbox.removeWhere((entry) => !entry.inFlight);
      record.outbox.add(
        OutboxEntry(
          id: _nextRequestId(),
          spaceId: spaceId,
          snapshot: record.doc.toSnapshot(),
          covers: _state.cursorFor(spaceId),
          seed: true,
          from: record.spaceId,
        ),
      );
      record.spaceId = spaceId;
      record.opsSinceSnapshot = 0;
      record.ownOpsSinceSnapshot = 0;
      changed = true;
    } else if (record.offline) {
      // What changed while nothing synced is in the document and in no op,
      // so the document goes whole.
      _queueWhole(record, spaceId);
    } else if (ops.isNotEmpty) {
      final sizes = [for (final op in ops) utf8.encode(jsonEncode(op)).length];
      if (sizes.any((bytes) => bytes > coalesceLimit)) {
        // One op too big for any entry, such as the formats of a long
        // pasted note, which cannot be cut: the document goes whole.
        _queueWhole(record, spaceId);
      } else {
        record.opsSinceSnapshot++;
        record.ownOpsSinceSnapshot++;
        for (var i = 0; i < ops.length; i++) {
          // Coalesce with a batch never sent: a burst of typing is one op.
          // Never with one that went out and was not answered — the server
          // may have it, and would take it back as a retry and drop what was
          // added.
          final last = record.outbox.isEmpty ? null : record.outbox.last;
          if (last != null &&
              !last.sent &&
              last.ops != null &&
              last.spaceId == spaceId &&
              last.plainBytes + sizes[i] <= coalesceLimit) {
            last.ops!.add(ops[i]);
            last.plainBytes += sizes[i];
          } else {
            record.outbox.add(
              OutboxEntry(
                id: _nextRequestId(),
                spaceId: spaceId,
                ops: [ops[i]],
                deviceSeq: ++record.deviceSeq,
              )..plainBytes = sizes[i],
            );
          }
        }
      }
      changed = true;
    }
    record.offline = false;
    if (changed) _docs.markDirty(note.id);
  }

  // -------------------------------------------------------------------------
  // Send: the outbox drains
  // -------------------------------------------------------------------------

  void _scheduleSend() {
    if (_disposed || _vault == null || _docs.pendingCount == 0) return;
    _sendTimer ??= Timer(sendDelay, () {
      _sendTimer = null;
      unawaited(_drain());
    });
  }

  /// Sends the head of every note's outbox that is not already in flight.
  /// Over the socket when it is up; over HTTP when it is not, in which case
  /// the answer comes back inline.
  Future<void> _drain() async {
    final vault = _vault;
    if (vault == null || _disposed) return;
    for (final record in _docs.records.toList()) {
      if (record.outbox.isEmpty) continue;
      final entry = record.outbox.first;
      if (entry.inFlight) continue;
      final note = _notes.byId(record.noteId);
      if (_stuck.containsKey(record.noteId) &&
          _stuck[record.noteId] == note?.updatedAt) {
        continue;
      }
      // What was queued before the refusal waits in the outbox, in order.
      if (_needsPro.contains(entry.spaceId) ||
          (entry.from != null && _needsPro.contains(entry.from))) {
        continue;
      }
      // Nothing goes into a space until its log has been read to the end
      // since launch. A record read back after a crash can be behind what it
      // last sent, and the reading is what hands it its own ops back and moves
      // its numbering past them; see [_claimDeviceSeq].
      if (!_caughtUp.contains(entry.spaceId)) continue;
      // Closed to typing before it is sealed, so a keystroke that lands while
      // it is goes into the entry behind it, not into ops the seal has already
      // read; and in flight, so a second drain does not seal it too.
      final wasSent = entry.sent;
      entry.sent = true;
      entry.inFlight = true;
      OpsPush? push;
      try {
        push = await _preparePush(vault, record, entry, note);
      } finally {
        if (push == null) {
          entry.sent = wasSent;
          entry.inFlight = false;
        }
      }
      if (push == null) continue;
      final socket = _socket;
      if (_live && socket != null) {
        _awaiting[entry.id] = (record: record, entry: entry);
        if (!socket.send({'t': 'push', 'id': entry.id, ...push.toJson()})) {
          // Nothing left the device.
          _awaiting.remove(entry.id);
          entry.inFlight = false;
          entry.sent = wasSent;
        }
      } else {
        try {
          final result = await _api.pushOps(push);
          _acknowledge(record, entry, result);
        } on SyncRefusedException catch (error) {
          entry.inFlight = false;
          if (_holds(error.code)) {
            final spaceId = error.body['spaceId'];
            _holdForPro(
              spaceId is String ? spaceId : entry.spaceId,
              error.code,
            );
            continue;
          }
          await _refused(record, entry, error.code, error.body);
        } on SyncException catch (error) {
          entry.inFlight = false;
          _lastError = error.message;
          if (error is SyncTransientException) {
            _setStatus(_waitingOn(error));
            _scheduleRetry();
          } else if (error is SyncAuthException) {
            _setStatus(SyncStatus.signedOut);
            _scheduleRetry();
          } else if (error is SyncOutdatedException) {
            _setStatus(SyncStatus.outdated);
          } else if (error is SyncKeysChangedException) {
            _keysChanged(error);
          }
          return;
        }
      }
    }
  }

  /// Seals one entry under the note's current key. Null when the note has no
  /// key to seal under yet, in which case the entry waits.
  Future<OpsPush?> _preparePush(
    Vault vault,
    DocRecord record,
    OutboxEntry entry,
    Note? note,
  ) async {
    final space = _keyring.byId(entry.spaceId);
    if (space == null || !space.canEdit) return null;
    if (entry.from case final sourceId?) {
      final source = _keyring.byId(sourceId);
      if (source == null || !source.canEdit) return null;
    }
    Uint8List? contentKey;
    var epoch = 1;
    WireNoteKey? key;
    if (space.isTeam) {
      final spaceKey = _keyring.keyFor(space.id);
      if (spaceKey == null) return null;
      contentKey = note?.contentKey ?? record.keys.values.lastOrNull;
      if (contentKey == null) {
        if (entry.deleted == true &&
            entry.ops == null &&
            entry.snapshot == null) {
          // A bare tombstone needs no key.
        } else {
          return null;
        }
      } else {
        epoch = note?.contentKeyEpoch ?? record.keys.keys.reduce(max);
        key = WireNoteKey(
          wrapped: await wrapKey(contentKey, spaceKey),
          keyGeneration: space.keyGeneration,
          contentKeyEpoch: epoch,
        );
      }
    }

    final ops = <WireOp>[];
    if (entry.ops != null) {
      final plaintext = _encode({'ops': entry.ops});
      ops.add(
        WireOp(
          deviceSeq: entry.deviceSeq!,
          epoch: epoch,
          engine: fugueEngine,
          payload: await vault.sealRaw(plaintext, contentKey),
        ),
      );
    }
    WireSnapshot? snapshot;
    final snap = entry.snapshot;
    // A rotation — a local epoch ahead of the server's — must carry the
    // whole document under the new key; so must a seed; and every
    // `snapshotEvery` ops somebody writes one so nobody replays a year.
    final rotating = record.serverEpoch != 0 && epoch > record.serverEpoch;
    // The server drops every op under the old key when a rotation lands, so
    // a rotation from here waits until this device has read them all.
    if (rotating && _missesOpIn(record, entry.spaceId)) return null;
    if (snap != null) {
      snapshot = WireSnapshot(
        covers: entry.covers,
        epoch: epoch,
        engine: fugueEngine,
        payload: await vault.sealRaw(_encode({'snap': snap}), contentKey),
      );
    } else if (rotating ||
        (_dueForSnapshot(record) &&
            entry.ops != null &&
            !_missesOpIn(record, entry.spaceId))) {
      snapshot = WireSnapshot(
        covers: _state.cursorFor(entry.spaceId),
        epoch: epoch,
        engine: fugueEngine,
        payload: await vault.sealRaw(
          _encode({'snap': record.doc.toSnapshot()}),
          contentKey,
        ),
      );
    }

    return OpsPush(
      spaceId: entry.spaceId,
      noteId: record.noteId,
      ops: ops,
      key: key,
      deleted: entry.deleted,
      from: entry.from,
      seed: entry.seed,
      snapshot: snapshot,
    );
  }

  bool _dueForSnapshot(DocRecord record) =>
      record.opsSinceSnapshot >= snapshotEvery &&
      record.ownOpsSinceSnapshot * 4 >= snapshotEvery;

  static Uint8List _encode(Map<String, Object?> json) =>
      Uint8List.fromList(utf8.encode(jsonEncode(json)));

  Future<void> _onAck(Map<String, Object?> message) async {
    final id = message['id'];
    if (id is! String) return;
    final waiting = _awaiting.remove(id);
    if (waiting == null) return;
    final error = message['error'];
    final result = message['result'];
    if (error is String) {
      waiting.entry.inFlight = false;
      final status = message['status'];
      if (status is int && status >= 500) {
        _scheduleRetry();
        return;
      }
      if (_holds(error)) {
        // The socket's ack names no space; the entry does.
        final spaceId = message['spaceId'];
        _holdForPro(spaceId is String ? spaceId : waiting.entry.spaceId, error);
        return;
      }
      await _refused(waiting.record, waiting.entry, error, message);
      return;
    }
    if (result is Map<String, Object?>) {
      _acknowledge(
        waiting.record,
        waiting.entry,
        OpsPushResult.fromJson(result),
      );
    }
  }

  void _acknowledge(DocRecord record, OutboxEntry entry, OpsPushResult result) {
    _servedAgain(entry.spaceId);
    record.outbox.remove(entry);
    record.seeded = true;
    final note = _notes.byId(record.noteId);
    if (note != null && note.spaceId != null) {
      record.serverEpoch = note.contentKeyEpoch;
    }
    if (result.snapshotSeq != null) {
      record.opsSinceSnapshot = 0;
      record.ownOpsSinceSnapshot = 0;
    }
    if (entry.deleted != null) {
      final stone = _notes.tombstones.where(
        (s) =>
            s.id == record.noteId &&
            (s.spaceId ?? _keyring.personal?.id) == entry.spaceId,
      );
      if (stone.isNotEmpty) _notes.markSynced(tombstones: stone.toList());
    }
    if (entry.from != null) {
      // The server tombstoned the old space in the same transaction.
      final stones = _notes.tombstones.where(
        (s) =>
            s.id == record.noteId &&
            (s.spaceId ?? _keyring.personal?.id) == entry.from,
      );
      if (stones.isNotEmpty) _notes.markSynced(tombstones: stones.toList());
    }
    _docs.markDirty(record.noteId);
    _state.recordSync(_now());
    _stuck.remove(record.noteId);
    if (_status == SyncStatus.offline ||
        _status == SyncStatus.unreachable ||
        _status == SyncStatus.failed) {
      _settle();
    }
    _scheduleSend();
    notifyListeners();
  }

  /// The server refused a push for a reason it named. Most are answered by
  /// refreshing what this device knows and sending again.
  Future<void> _refused(
    DocRecord record,
    OutboxEntry entry,
    String code,
    Map<String, Object?> body,
  ) async {
    final vault = _vault;
    if (vault == null) return;
    switch (code) {
      case 'seeded':
        // Somebody else's copy of this note got there first. Ours goes —
        // unless theirs has already arrived and replaced it, in which case
        // only this entry does — and the local text is reconciled onto
        // theirs, which the subscription delivers if it has not yet.
        if (record.seeded) {
          record.outbox.remove(entry);
          _docs.markDirty(record.noteId);
        } else {
          _docs.remove(record.noteId);
        }
        if (_notes.byId(record.noteId) != null) _notes.touch(record.noteId);
        if (entry.from != null) {
          // A move that raced: the destination already holds it.
          unawaited(syncNow());
        }
      case 'content-key-epoch':
        if (await _adoptServerKey(vault, record.noteId, body)) {
          _scheduleSend();
          return;
        }
        // No key this account holds opens the note's current one, as for a
        // note a rescue had to leave behind. Sending again would only be
        // refused again.
        _stick(
          record,
          entry,
          "A shared note can't sync any more. Its text is kept on this "
          'device.',
        );
      case 'stale-key-generation':
      case 'not a member of this space':
      case 'move-raced':
        unawaited(syncNow());
      case 'a content-key rotation carries a snapshot under the new epoch':
        // A rotation went up without its snapshot: make the next send one.
        record.opsSinceSnapshot = snapshotEvery;
        record.ownOpsSinceSnapshot = snapshotEvery;
        _scheduleSend();
      case proRequiredCode || deviceWaitingCode:
        // The entry stays exactly as it is, to go once the space is covered.
        _holdForPro(entry.spaceId, code);
      default:
        debugPrint('KapyNotes: push refused: $code');
        _stick(
          record,
          entry,
          code.contains('too large')
              ? 'A note is too large to sync. Shorten it to sync it again.'
              : 'A note could not sync ($code).',
        );
    }
  }

  /// Something this build cannot answer. The entry is replaced by a
  /// snapshot of the whole document, which carries every op it held, or by
  /// the whole document as ops while it misses an op in that space, and
  /// [problem] is shown rather than the entry retried in a loop.
  void _stick(DocRecord record, OutboxEntry entry, String problem) {
    record.outbox.remove(entry);
    if (entry.deleted == null &&
        entry.from == null &&
        _missesOpIn(record, entry.spaceId)) {
      _queueStateOps(record, entry.spaceId);
    } else if (entry.deleted == null) {
      record.outbox.insert(
        0,
        OutboxEntry(
          id: _nextRequestId(),
          spaceId: entry.spaceId,
          snapshot: record.doc.toSnapshot(),
          covers: _state.cursorFor(entry.spaceId),
          seed: !record.seeded,
          from: entry.from,
        ),
      );
    }
    _docs.markDirty(record.noteId);
    _stuck[record.noteId] = _notes.byId(record.noteId)?.updatedAt;
    _stuckError = problem;
    _settle();
  }

  /// The server holds a newer content key for a note this device is about
  /// to write. Take it, keep the local text, and let the write go up under it.
  /// False when there is no key to take that this device can open.
  Future<bool> _adoptServerKey(
    Vault vault,
    String noteId,
    Map<String, Object?> body,
  ) async {
    final spaceId = body['spaceId'];
    if (spaceId is! String) return false;
    await _keyring.refresh(_api, vault);
    final space = _keyring.byId(spaceId);
    final spaceKey = _keyring.keyFor(spaceId);
    if (space == null || spaceKey == null) return false;
    for (final wire in await _api.fetchNoteKeys(spaceId)) {
      if (wire.noteId != noteId) continue;
      final content = await unwrapKey(wire.wrapped, spaceKey);
      if (content == null) return false;
      _docs.get(noteId)?.keys[wire.contentKeyEpoch] = content;
      _notes.adoptKey(
        noteId,
        contentKey: content,
        contentKeyEpoch: wire.contentKeyEpoch,
        contentKeyGeneration: wire.contentKeyGeneration ?? wire.keyGeneration,
      );
      return true;
    }
    // No row at all: the server expects a fresh key at epoch one.
    final local = _notes.byId(noteId);
    if (local == null) return false;
    _notes.adoptKey(
      noteId,
      contentKey: local.contentKey ?? randomKey(),
      contentKeyEpoch: 1,
      contentKeyGeneration: space.keyGeneration,
    );
    return true;
  }

  // -------------------------------------------------------------------------
  // Apply: the server's log lands
  // -------------------------------------------------------------------------

  Future<void> _pullAllOverHttp() async {
    final asking = _askAboutPro;
    _askAboutPro = false;
    for (final space in _keyring.spaces) {
      if (space.isTeam && !_keyring.holdsKey(space.id)) continue;
      if (_needsPro.contains(space.id) && !asking) continue;
      try {
        await _rereadUnread(space.id);
        for (var page = 0; page < 100; page++) {
          final batch = await _api.pullOps(
            space: space.id,
            after: _state.cursorFor(space.id),
          );
          if (!batch.isEmpty) await _applyBatch(_vault!, batch);
          if (!batch.hasMore) break;
        }
      } on SyncRefusedException catch (error) {
        // One space refused is not the pass refused: the rest still come,
        // and are read to the end, which is what lets anything be sent into
        // them. This one is asked about again on the next pass.
        if (_holds(error.code)) {
          _holdForPro(space.id, error.code);
        } else {
          debugPrint('KapyNotes: pull refused: ${error.code}');
        }
        continue;
      }
      _servedAgain(space.id);
      _caughtUp.add(space.id);
      _republishIfOwed(space.id);
    }
  }

  /// Queues, once, everything this device holds of each note in [spaceId]
  /// for the server — the second half of the repair
  /// [SyncState.beginLogRepair] starts, run once the space has been read
  /// again from the start.
  ///
  /// It goes up as ordinary ops, a note's whole state in a few of them: the
  /// words a build before this one lost on their way up reach everyone else,
  /// and theirs come back the same way. An op somebody already has costs them
  /// a decryption and changes nothing.
  ///
  /// After a reset ([SyncState.beginRejoin]) the personal space owes it for
  /// every note, however old, because the server's copy started empty; and a
  /// note this device never seeded is seeded now. What the log lacks is only
  /// ever added, never taken away here.
  void _republishIfOwed(String spaceId) {
    final personalId = _keyring.personal?.id;
    final rejoin = _state.owesRejoin && spaceId == personalId;
    if (!(rejoin || _state.owesRepair(spaceId)) || !_docs.isLoaded) return;
    // Somebody who may only read holds nothing the others lack.
    if (!(_keyring.byId(spaceId)?.canEdit ?? false)) {
      _state.repairDone(spaceId);
      return;
    }
    final images = _images;
    if (rejoin && !_sweptChecked && images != null) {
      if (!_checkingSwept) {
        _checkingSwept = true;
        unawaited(_forgetSwept(spaceId, images));
      }
      return;
    }
    if (rejoin) {
      for (final note in _notes.allNotes) {
        if ((note.spaceId ?? personalId) != spaceId) continue;
        if (note.isDirty || (_docs.get(note.id)?.seeded ?? false)) continue;
        _notes.touch(note.id);
      }
    }
    for (final record in _docs.records.toList()) {
      if (record.spaceId != spaceId || !record.seeded) continue;
      final note = _notes.byId(record.noteId);
      if (note == null || (note.spaceId ?? personalId) != spaceId) continue;
      if (!rejoin && note.updatedAt.isBefore(_opLogLaunch)) continue;
      _queueStateOps(record, spaceId);
      _docs.markDirty(record.noteId);
    }
    _state.repairDone(spaceId);
    if (rejoin) {
      _state.rejoinDone();
      _scheduleReconcile();
    }
    _scheduleSend();
  }

  /// The first half of a rejoin with pictures in it: ids the server swept
  /// are let go where this device can upload the picture again, and the
  /// notes go back up once that is settled. Asked again on the next pass if
  /// the server could not be reached.
  Future<void> _forgetSwept(String spaceId, ImageSync images) async {
    final personalId = _keyring.personal?.id;
    final notes = [
      for (final note in _notes.allNotes)
        if ((note.spaceId ?? personalId) == spaceId) note,
    ];
    final done = await images.forgetSwept(notes);
    _checkingSwept = false;
    if (_disposed || !done) return;
    _sweptChecked = true;
    await _inLogOrder(() async => _republishIfOwed(spaceId));
  }

  /// The server holds [deviceSeq] of this device's pushes for [record]'s
  /// note: its own op, handed back by the log.
  ///
  /// A record read back after a crash can be older than what this device
  /// sent before it, and would number its next push with a number the server
  /// already has — which the server takes for a retry and drops. So the
  /// counter moves past it, and so does every entry not yet sent under it.
  void _claimDeviceSeq(DocRecord record, int deviceSeq) {
    if (deviceSeq <= 0) return;
    if (record.deviceSeq < deviceSeq) record.deviceSeq = deviceSeq;
    for (final entry in record.outbox) {
      final numbered = entry.deviceSeq;
      if (entry.sent || numbered == null || numbered > deviceSeq) continue;
      entry.deviceSeq = ++record.deviceSeq;
    }
  }

  /// Runs [body] once every page of the log that arrived before it has been
  /// applied. See [_logQueue].
  Future<void> _inLogOrder(Future<void> Function() body) {
    final run = _logQueue.then((_) => body());
    _logQueue = run.catchError((Object _) {});
    return run;
  }

  /// The server refused [spaceId] for want of Pro, or with
  /// [deviceWaitingCode] because this device has no place. See [_needsPro].
  void _holdForPro(String spaceId, [String code = proRequiredCode]) {
    _subscribed.remove(spaceId);
    // Its log is no longer being followed, so it has to be caught up again
    // before anything new is seeded into it.
    _caughtUp.remove(spaceId);
    final waiting = code == deviceWaitingCode;
    final wasWaiting = _heldForPlace.isNotEmpty;
    final placeChanged = waiting
        ? _heldForPlace.add(spaceId)
        : _heldForPlace.remove(spaceId);
    final added = _needsPro.add(spaceId);
    if ((added || placeChanged) && !_disposed) notifyListeners();
    if (waiting && !wasWaiting) onPlacesMayHaveChanged?.call();
  }

  /// The server served [spaceId] again, so whatever held it has changed.
  void _servedAgain(String spaceId) {
    _heldForPlace.remove(spaceId);
    if (_needsPro.remove(spaceId) && !_disposed) notifyListeners();
  }

  /// Applies one page of one space's log, in seq order, and moves the
  /// cursor past it — after every page that arrived before it.
  Future<void> _applyBatch(Vault vault, OpsBatch batch) =>
      _inLogOrder(() => _applyPage(vault, batch));

  /// Opens [item] and merges it into [record]: whether that changed the
  /// document, or null when it could not be read, as an op in an engine
  /// this build does not know or one sealed under a key it cannot get.
  /// [count] is false for an op read a second time, which a snapshot's turn
  /// has already counted.
  Future<bool?> _openInto(
    Vault vault,
    DocRecord record,
    _LogItem item,
    Space space,
    Set<String> retried, {
    bool count = true,
  }) async {
    final noteId = item.noteId;
    if (item.engine != fugueEngine) {
      debugPrint('KapyNotes: op in unknown engine ${item.engine}');
      return null;
    }
    Uint8List? contentKey;
    if (space.isTeam) {
      contentKey = await _contentKeyFor(record, noteId, space, item.epoch);
      if (contentKey == null) {
        debugPrint('KapyNotes: no key for note $noteId at epoch ${item.epoch}');
        return null;
      }
    }
    var opened = await vault.openRaw(item.payload, contentKey);
    if (opened == null && contentKey != null && retried.add(noteId)) {
      // A note that left this space and came back gets its key minted
      // again from epoch one, so the key held here for this epoch can be
      // the one from before. Asked again, once per note per page.
      final fresh = await _contentKeyFor(
        record,
        noteId,
        space,
        item.epoch,
        stale: contentKey,
      );
      if (fresh != null) opened = await vault.openRaw(item.payload, fresh);
    }
    if (opened == null) {
      debugPrint('KapyNotes: could not open op ${item.seq} of $noteId');
      return null;
    }
    Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(opened));
    } on FormatException {
      return null;
    }
    if (decoded is! Map) return null;
    final ops = decoded['ops'];
    final snap = decoded['snap'];
    if (ops is List) {
      if (count) record.opsSinceSnapshot++;
      return record.doc.apply(ops);
    }
    if (snap is Map) {
      if (count && item.isSnapshot) {
        record.opsSinceSnapshot = 0;
        record.ownOpsSinceSnapshot = 0;
      }
      return record.doc.mergeSnapshot(Map<String, Object?>.of(snap.cast()));
    }
    return false;
  }

  /// Notes being read again from where this device first failed to open
  /// one of their ops, and the first of those ops that still failed.
  Set<String> _rereading = const {};
  final Map<String, int> _stillUnread = {};

  /// The unread op each note was last read again from, so a note whose op
  /// stays unreadable is read again once a launch, not on every pass.
  final Map<String, int> _rereadFrom = {};

  /// Where a read again cut short stopped, for a note whose first unread op
  /// [seq] still did not open with every key at hand: the next read goes on
  /// from [after] rather than from that op again, and keeps it unread.
  final Map<String, ({int seq, int after})> _rereadResume = {};

  /// Set when a note-key fetch fails, so a read that may have failed only
  /// for that is tried again on the next pass.
  bool _noteKeysUnavailable = false;

  /// Whether the last note-key fetch failed, so the next one that works
  /// starts a pass, which reads again what may have failed for want of it.
  bool _noteKeysFailed = false;

  /// Notes with an edit read again with every key at hand that still did
  /// not open, as one written by a newer app. Said until it opens.
  final Set<String> _unopenable = {};

  /// Reads [spaceId]'s log again from the first op of each note this device
  /// could not open, once that may succeed: a key fetched since, a page
  /// that failed half way. A note that skipped an op stays behind until it
  /// does, since every later edit can build on what it lacks.
  Future<void> _rereadUnread(String spaceId) async {
    await _docs.load();
    final cursor = _state.cursorFor(spaceId);
    final unread = <String, int>{
      for (final record in _docs.records)
        if (record.unreadSeq case final seq?)
          if (record.unreadSpaceId == spaceId &&
              seq <= cursor &&
              _rereadFrom[record.noteId] != seq &&
              _notes.byId(record.noteId) != null)
            record.noteId: seq,
    };
    if (unread.isEmpty) return;
    _rereading = unread.keys.toSet();
    _stillUnread.clear();
    _noteKeysUnavailable = false;
    try {
      final start = [
        for (final MapEntry(key: id, value: seq) in unread.entries)
          if (_rereadResume[id] case (
            seq: final from,
            :final after,
          ) when from == seq)
            after
          else
            seq - 1,
      ].reduce(min);
      var after = start;
      var whole = false;
      for (var page = 0; page < rereadPages; page++) {
        final batch = await _api.pullOps(space: spaceId, after: after);
        if (!batch.isEmpty) await _applyBatch(_vault!, batch);
        if (!batch.isEmpty) after = batch.cursor;
        if (!batch.hasMore || after >= cursor) {
          whole = true;
          break;
        }
      }
      for (final MapEntry(key: id, value: seq) in unread.entries) {
        final record = _docs.get(id);
        if (record == null) continue;
        // An op this pass started past was read before, and did not open.
        final still = start < seq ? _stillUnread[id] : seq;
        _rereadResume.remove(id);
        if (whole) {
          if (!_noteKeysUnavailable) _rereadFrom[id] = seq;
          record.unreadSeq = still;
          if (still != null && !_noteKeysUnavailable) {
            _unopenable.add(id);
          } else if (still == null) {
            _unopenable.remove(id);
          }
        } else {
          // Read only as far as [after]: what lies past it is still unknown.
          record.unreadSeq = min(still ?? after + 1, after + 1);
          if (still == seq && !_noteKeysUnavailable) {
            _rereadResume[id] = (seq: seq, after: after);
          }
        }
        record.unreadSpaceId = record.unreadSeq == null ? null : spaceId;
        _docs.markDirty(id);
      }
    } finally {
      _rereading = const {};
      _stillUnread.clear();
    }
  }

  /// Whether [record] has an op in [spaceId] this device could not open.
  /// A whole copy from here would lack it, and the server keeps one copy of
  /// a note and drops what that copy covers, so nothing whole goes up into
  /// that space as a snapshot until the op is read.
  bool _missesOpIn(DocRecord record, String spaceId) =>
      record.unreadSeq != null && record.unreadSpaceId == spaceId;

  /// Queues the whole of [record] for [spaceId]: a snapshot, or ordinary ops
  /// while it misses an op there.
  void _queueWhole(DocRecord record, String spaceId) {
    if (_missesOpIn(record, spaceId)) {
      _queueStateOps(record, spaceId);
      return;
    }
    record.outbox.add(
      OutboxEntry(
        id: _nextRequestId(),
        spaceId: spaceId,
        snapshot: record.doc.toSnapshot(),
        covers: _state.cursorFor(spaceId),
      ),
    );
    record.opsSinceSnapshot = 0;
    record.ownOpsSinceSnapshot = 0;
  }

  /// Queues the whole of [record] for [spaceId] as ordinary ops, which
  /// replace and drop nothing on the server.
  void _queueStateOps(DocRecord record, String spaceId) {
    for (final ops in record.doc.stateOps()) {
      record.outbox.add(
        OutboxEntry(
          id: _nextRequestId(),
          spaceId: spaceId,
          ops: ops,
          deviceSeq: ++record.deviceSeq,
        ),
      );
    }
  }

  Future<void> _applyPage(Vault vault, OpsBatch batch) async {
    await _docs.load();
    // Anything typed and not yet absorbed goes into the documents first, so
    // the render at the end of this cannot overwrite it.
    _reconcileDirty();

    final space = _keyring.byId(batch.spaceId);
    if (space == null) return;
    final storedSpaceId = space.isPersonal ? null : space.id;
    final personalId = _keyring.personal?.id;

    final items = <_LogItem>[
      for (final op in batch.ops) _LogItem.op(op),
      for (final snap in batch.snapshots) _LogItem.snapshot(snap),
    ]..sort((a, b) => a.seq.compareTo(b.seq));

    final touched = <String, _Touched>{};
    final retried = <String>{};
    for (final item in items) {
      if (item.seq <= _state.cursorFor(batch.spaceId)) {
        final record = _docs.get(item.noteId);
        final unread = record?.unreadSeq;
        if (record == null ||
            unread == null ||
            item.seq < unread ||
            item.isMarker ||
            record.unreadSpaceId != batch.spaceId ||
            !_rereading.contains(item.noteId)) {
          continue;
        }
        final changed = await _openInto(
          vault,
          record,
          item,
          space,
          retried,
          count: false,
        );
        if (changed == null) {
          if (item.deviceId != _state.deviceId) {
            _stillUnread.putIfAbsent(item.noteId, () => item.seq);
          }
          continue;
        }
        if (changed) {
          touched.putIfAbsent(item.noteId, () => _Touched())
            ..changed = true
            ..at = item.at;
        }
        _docs.markDirty(item.noteId);
        continue;
      }
      final noteId = item.noteId;
      final touch = touched.putIfAbsent(noteId, () => _Touched());
      touch.deleted = item.deleted;
      touch.at = item.at;

      var record = _docs.get(noteId);
      var fresh = record == null;
      if (record == null) {
        record = _docs.create(noteId, batch.spaceId);
      } else if (!record.seeded && item.deviceId != _state.deviceId) {
        // This device seeded the note and so did another, and theirs won:
        // its history is what arrives here. Ours is discarded before
        // anything merges, or the same words would land twice under two
        // sets of ids. The local text is reconciled onto theirs afterwards.
        record.doc = NoteDoc.after(record.doc);
        record.outbox.removeWhere((entry) => !entry.inFlight);
        record.deviceSeq = 0;
        record.offline = false;
        fresh = true;
      }
      if (fresh) {
        touch.arrived = true;
        touch.localBefore ??= _notes.byId(noteId);
      }
      record.seeded = true;
      if (!item.isMarker && item.epoch > record.serverEpoch) {
        record.serverEpoch = item.epoch;
      }
      if (record.spaceId != batch.spaceId &&
          !(item.isMarker && item.deleted) &&
          !record.outbox.any((entry) => entry.from == batch.spaceId)) {
        // The log says the note is here now, wherever the local copy sits.
        // Not a tombstone marker, which says the opposite: the note left this
        // space, and the record already points wherever it went. Taking the
        // old space back would make the next edit a move the server refuses.
        // Nor the note's history read back while its move out of this space
        // is still on its way: the record already points where it is going,
        // and taking it back would leave the next move unsent.
        record.spaceId = batch.spaceId;
      }

      if (item.isMarker) {
        // The note left this space. When its own history, read back after
        // the move was already answered, took the record back here, the
        // record goes on to where the note is now: otherwise the next move
        // from there would never be sent.
        final local = _notes.byId(noteId);
        final there = local == null ? null : local.spaceId ?? personalId;
        if (item.deleted &&
            record.spaceId == batch.spaceId &&
            there != null &&
            there != batch.spaceId &&
            !local!.isDirty) {
          record.spaceId = there;
        }
        if (item.deleted &&
            record.outbox.any(
              (entry) =>
                  entry.spaceId == batch.spaceId &&
                  entry.from != null &&
                  entry.from != batch.spaceId,
            )) {
          // The note left this space and is already on its way back into
          // it, as after Undo on Stop sharing: the marker is older than its
          // return, so it does not take the note away.
          touch.deleted = false;
        }
        _docs.markDirty(noteId);
        continue;
      }
      if (item.deviceId == _state.deviceId) {
        // Our own op, echoed back. Applied again all the same: it costs a
        // decryption and changes nothing if the document has it, and a record
        // read back after a crash may not — this is how it catches up. Its
        // number is claimed too, so nothing queued here goes up under it.
        final deviceSeq = item.deviceSeq;
        if (deviceSeq != null) _claimDeviceSeq(record, deviceSeq);
      }
      final changed = await _openInto(vault, record, item, space, retried);
      if (changed == null) {
        if (item.deviceId != _state.deviceId &&
            record.spaceId == batch.spaceId) {
          // Kept until it is read: every later edit can build on it, and no
          // whole copy from here may say it has it.
          if (record.unreadSpaceId != batch.spaceId ||
              (record.unreadSeq ?? item.seq) >= item.seq) {
            record.unreadSpaceId = batch.spaceId;
            record.unreadSeq = item.seq;
          }
          // A read again of this note keeps what it finds still unread, and
          // this is unread too.
          if (_rereading.contains(noteId)) {
            _stillUnread.putIfAbsent(noteId, () => item.seq);
          }
        }
        _docs.markDirty(noteId);
        continue;
      }
      if (changed) touch.changed = true;
      _docs.markDirty(noteId);
    }

    final guest = space.isTeam && !space.isOwner;
    final held = {
      if (guest)
        for (final id in touched.keys)
          if (_notes.byId(id) case final note? when note.spaceId == space.id)
            id: note,
    };
    final wholeHistory = _state.cursorFor(batch.spaceId) == 0;
    final welcomesBefore = space.isPersonal
        ? _untouchedWelcomes(touched.keys)
        : const <String>{};
    for (final entry in touched.entries) {
      _render(
        entry.key,
        entry.value,
        space: space,
        storedSpaceId: storedSpaceId,
        personalId: personalId,
      );
    }
    if (guest) {
      bool here(String id) => _notes.byId(id)?.spaceId == space.id;
      final change = SharedChange(
        spaceId: space.id,
        arrived: [
          for (final id in touched.keys)
            if (!held.containsKey(id) && here(id)) _notes.byId(id)!,
        ],
        removed: [
          for (final note in held.values)
            if (!here(note.id)) note,
        ],
        wholeHistory: wholeHistory,
      );
      if (change.arrived.isNotEmpty || change.removed.isNotEmpty) {
        _sharedChanges.add(change);
      }
    }
    _state.recordCursor(batch.spaceId, batch.cursor);
    if (space.isPersonal &&
        !_untouchedWelcomes(touched.keys).every(welcomesBefore.contains)) {
      _welcomeArrived = true;
    }
    if (touched.isNotEmpty) {
      _tasks?.schedule();
      notifyListeners();
    }
    _tidyWelcomes();
  }

  /// Writes a document back into the note list after a batch touched it.
  void _render(
    String noteId,
    _Touched touch, {
    required Space space,
    required String? storedSpaceId,
    required String? personalId,
  }) {
    final record = _docs.get(noteId);
    if (record == null) return;
    final at = touch.at ?? _now();
    final local = _notes.byId(noteId);
    // A note new to this device of which nothing could be opened, as one a
    // rescue left under a key nobody holds any more: there is nothing to
    // show, and an empty note would only invite a write nobody could read.
    if (local == null && touch.arrived && !touch.changed && !touch.deleted) {
      return;
    }

    if (touch.deleted) {
      if (local != null &&
          space.isTeam &&
          local.spaceId == storedSpaceId &&
          record.spaceId == personalId) {
        // The marker a note leaves in the space it moved out of, read after
        // its arrival at home: it came home, it was not deleted.
        _notes.bringHome([noteId], at: at);
      } else if (local != null &&
          (local.spaceId ?? personalId) == (storedSpaceId ?? personalId)) {
        final movedTo = record.spaceId == space.id
            ? null
            : _keyring.byId(record.spaceId);
        if (movedTo != null) {
          // Another device moved the note, and its history where it went
          // arrived here first: the copy here goes there too.
          _render(
            noteId,
            _Touched()
              ..changed = true
              ..at = at,
            space: movedTo,
            storedSpaceId: movedTo.isPersonal ? null : movedTo.id,
            personalId: personalId,
          );
          return;
        }
        _notes.applyRemote(
          tombstones: [
            Tombstone(id: noteId, deletedAt: at, spaceId: storedSpaceId),
          ],
        );
      } else if (local == null) {
        _notes.applyRemote(
          tombstones: [
            Tombstone(id: noteId, deletedAt: at, spaceId: storedSpaceId),
          ],
        );
      }
      return;
    }

    // A local delete not yet acknowledged wins over anything the log says
    // while it is on its way up.
    final localStone = _notes.tombstones.where(
      (s) =>
          s.id == noteId &&
          (s.spaceId ?? personalId) == (storedSpaceId ?? personalId),
    );
    final pending = localStone.where((s) => s.isDirty).toList();
    if (pending.isNotEmpty) {
      // Unless somebody else wrote to the note since, and the delete has not
      // gone up yet: then their newer words win, and the delete is dropped.
      final unsent = record.outbox.every(
        (entry) => entry.deleted != true || (!entry.sent && !entry.inFlight),
      );
      if (!touch.changed || !unsent) return;
      record.outbox.removeWhere((entry) => entry.deleted == true);
      _notes.dropTombstones(pending);
    }

    if (!touch.changed && !touch.arrived && local != null) return;

    final view = record.doc.view;
    Uint8List? contentKey = local?.contentKey;
    var epoch = local?.contentKeyEpoch ?? 1;
    var generation = local?.contentKeyGeneration ?? 1;
    if (space.isTeam && record.keys.isNotEmpty) {
      final latest = record.keys.keys.reduce(max);
      if (contentKey == null || latest > epoch) {
        contentKey = record.keys[latest];
        epoch = latest;
        generation = record.keyGeneration ?? space.keyGeneration;
      }
    }

    var rendered = Note(
      id: noteId,
      body: view.body,
      formats: view.formats,
      attachments: view.attachments,
      drawing: view.drawing,
      createdAt: view.createdAt ?? local?.createdAt ?? at,
      updatedAt: at,
      archivedAt: view.archivedAt,
      hiddenAt: view.hiddenAt,
      trashedAt: view.trashedAt,
      syncedAt: at,
      spaceId: storedSpaceId,
      contentKey: contentKey,
      contentKeyEpoch: epoch,
      contentKeyGeneration: generation,
    );

    final before = touch.localBefore;
    if (touch.arrived &&
        before != null &&
        (before.body != view.body || before.drawing != view.drawing)) {
      // The first time this note's history reaches a device that already
      // holds a copy of its own. Newer local words go onto the document as
      // ops; older ones are kept beside it rather than lost — once, here,
      // and never again, because from now on every edit is an op.
      if (before.updatedAt.isAfter(at)) {
        _notes.touch(noteId);
        _scheduleReconcile();
        return;
      }
      _notes.keepCopy(before);
    }
    _notes.applyDoc(rendered);
  }

  /// The content key an op was sealed under: from the note, from the
  /// session's cache, or from the server, in that order.
  Future<Uint8List?> _contentKeyFor(
    DocRecord record,
    String noteId,
    Space space,
    int epoch, {
    Uint8List? stale,
  }) async {
    final cached = record.keys[epoch];
    if (cached != null && !listEquals(cached, stale)) return cached;
    final local = _notes.byId(noteId);
    if (local?.contentKey != null &&
        local!.contentKeyEpoch == epoch &&
        !listEquals(local.contentKey, stale)) {
      record.keys[epoch] = local.contentKey!;
      return local.contentKey;
    }
    final spaceKey = _keyring.keyFor(space.id);
    if (spaceKey == null) return null;
    try {
      final wires = await _api.fetchNoteKeys(space.id);
      if (_noteKeysFailed) {
        _noteKeysFailed = false;
        unawaited(syncNow());
      }
      for (final wire in wires) {
        final id = wire.noteId;
        if (id == null) continue;
        final content = await unwrapKey(wire.wrapped, spaceKey);
        if (content == null) continue;
        final target = _docs.get(id);
        if (target != null) {
          target.keys[wire.contentKeyEpoch] = content;
          target.keyGeneration =
              wire.contentKeyGeneration ?? wire.keyGeneration;
        }
      }
    } on SyncException catch (error) {
      debugPrint('KapyNotes: note keys unavailable: ${error.message}');
      _noteKeysUnavailable = true;
      _noteKeysFailed = true;
    }
    final fetched = record.keys[epoch];
    if (fetched == null || listEquals(fetched, stale)) return null;
    if (stale != null &&
        local != null &&
        local.spaceId == space.id &&
        local.contentKeyEpoch == epoch) {
      // The copy here still holds the key from before, and would seal its
      // next edit under it where nobody else can read it. Whatever it already
      // sealed under the old one goes up again whole, under the new one. It
      // covers nothing: ops this device could not open are not in it, and
      // the server would drop them for every other reader.
      _notes.adoptKey(
        noteId,
        contentKey: fetched,
        contentKeyEpoch: epoch,
        contentKeyGeneration: record.keyGeneration ?? space.keyGeneration,
      );
      if (_missesOpIn(record, space.id)) {
        _queueStateOps(record, space.id);
      } else {
        record.outbox.add(
          OutboxEntry(
            id: _nextRequestId(),
            spaceId: space.id,
            snapshot: record.doc.toSnapshot(),
            covers: 0,
          ),
        );
        record.opsSinceSnapshot = 0;
        record.ownOpsSinceSnapshot = 0;
      }
      _scheduleSend();
    }
    return fetched;
  }

  // -------------------------------------------------------------------------
  // Duties: what the list of spaces asks this device to do
  // -------------------------------------------------------------------------

  /// Grants, rotations and trips home. Each is best-effort and independent:
  /// a refusal on one — another device got there first — must not stop the
  /// rest, so refusals are logged and the next pass sees the updated list.
  Future<void> _duties(Vault vault) async {
    var changed = false;
    for (final space in _keyring.teams) {
      final key = _keyring.keyFor(space.id);
      if (!space.canEdit) continue;
      if (key == null) {
        try {
          if (await _rescue(space)) changed = true;
        } on SyncRefusedException catch (error) {
          debugPrint('KapyNotes: rescue of ${space.id} refused: ${error.code}');
          changed = true;
        }
        continue;
      }
      try {
        // Handing a key to somebody new grows the space, which needs Pro;
        // rotating and bringing notes home are ways out, and never do.
        if (!_needsPro.contains(space.id) && await _grantWaiting(space, key)) {
          changed = true;
        }
        if (space.rotationPending && await _rotate(space, key)) changed = true;
        if (space.owedTripHome && space.isOwner && await bringHome(space.id)) {
          changed = true;
        }
      } on SyncRefusedException catch (error) {
        debugPrint('KapyNotes: duty on ${space.id} refused: ${error.code}');
        if (_holds(error.code)) {
          // A way out can still meet it — a trip home writes into the personal
          // space — so it is held under whichever space said so.
          final spaceId = error.body['spaceId'];
          _holdForPro(spaceId is String ? spaceId : space.id, error.code);
        } else {
          changed = true;
        }
      }
    }
    if (changed) await _keyring.refresh(_api, vault);
  }

  /// Any Editor holding the key wraps it for a member who has none.
  Future<bool> _grantWaiting(Space space, Uint8List key) async {
    var granted = false;
    for (final member in space.members) {
      if (!member.awaitsGrant) continue;
      await _api.grantKey(
        spaceId: space.id,
        userId: member.userId,
        keyGeneration: space.keyGeneration,
        spaceKey: await sealToPublicKey(key, member.x25519Public!),
      );
      granted = true;
    }
    return granted;
  }

  /// The rotation batch: a new space key wrapped once per remaining member
  /// who held the old one, and every live note's content key re-wrapped
  /// under it, in one request. Content keys are unchanged — they rotate
  /// lazily on each note's next write — so no note content is touched.
  Future<bool> _rotate(Space space, Uint8List oldKey) async {
    final newKey = randomKey();
    final spaceKeys = <String, SealedToPublicKey>{};
    for (final member in space.members) {
      final public = member.x25519Public;
      if (!member.hasKey || public == null) continue;
      spaceKeys[member.userId] = await sealToPublicKey(newKey, public);
    }
    if (!spaceKeys.containsKey(_keyring.userId)) return false;

    final noteKeys = <String, ({WrappedKey key, int fromEpoch})>{};
    for (final wire in await _api.fetchNoteKeys(space.id)) {
      final noteId = wire.noteId;
      if (noteId == null) continue;
      final content = await unwrapKey(wire.wrapped, oldKey);
      if (content == null) return false;
      noteKeys[noteId] = (
        key: await wrapKey(content, newKey),
        fromEpoch: wire.contentKeyEpoch,
      );
    }

    await _api.rotate(
      spaceId: space.id,
      expectedGeneration: space.keyGeneration,
      spaceKeys: spaceKeys,
      noteKeys: noteKeys,
    );
    _keyring.remember(space.id, newKey);
    return true;
  }

  /// A space nobody can grant the key in any more: this account reset
  /// encryption, and no other owner or Editor holds the key. This device
  /// mints a new one for every member, and re-wraps under it the content key
  /// of each note it holds a copy of. Viewers keep their copies and can read
  /// on; a note this device has no copy of stays under the old key.
  ///
  /// Only the owner or an account that reset its own encryption may, as on
  /// the server, and only from a device holding the space's notes, so a
  /// member still waiting for their first grant never mints a key over notes
  /// they lack. A note whose key moved on past the copy here is kept as a
  /// private note; see [_keepLeftOut].
  Future<bool> _rescue(Space space) async {
    if (space.spaceKey != null) return false;
    if (!space.isOwner && _state.keyGeneration <= 1) return false;
    final me = _keyring.userId;
    final someoneCanGrant = space.members.any(
      (member) => member.userId != me && member.canEdit && member.hasKey,
    );
    if (someoneCanGrant) return false;
    final held = [
      for (final note in _notes.notesIn(space.id))
        if (note.contentKey != null) note,
    ];
    if (held.isEmpty) return false;

    final newKey = randomKey();
    final spaceKeys = <String, SealedToPublicKey>{};
    for (final member in space.members) {
      final public = member.x25519Public;
      if (public == null) continue;
      spaceKeys[member.userId] = await sealToPublicKey(newKey, public);
    }
    if (!spaceKeys.containsKey(me)) return false;
    await _api.rotate(
      spaceId: space.id,
      expectedGeneration: space.keyGeneration,
      spaceKeys: spaceKeys,
      noteKeys: {
        for (final note in held)
          note.id: (
            key: await wrapKey(note.contentKey!, newKey),
            fromEpoch: note.contentKeyEpoch,
          ),
      },
    );
    _keyring.remember(space.id, newKey);
    await _keepLeftOut(space.id, space.keyGeneration + 1, held);
    return true;
  }

  /// Notes a rescue had to leave under the old key, because the server held a
  /// newer key for them than this device ever had. Nobody can open them under
  /// the new one, and a write from here would go up under a key nobody else
  /// holds, so each is replaced here by a personal note with the same words,
  /// which reaches this account's other devices. A note the server has no
  /// key for yet is not one of them; it goes up under a new key of its own. This device's copy of each becomes a
  /// private note, so its words still reach this account's other devices.
  Future<void> _keepLeftOut(
    String spaceId,
    int generation,
    List<Note> held,
  ) async {
    final List<WireNoteKey> rows;
    try {
      rows = await _api.fetchNoteKeys(spaceId);
    } on SyncException catch (error) {
      debugPrint(
        'KapyNotes: rescue could not check its notes: ${error.message}',
      );
      return;
    }
    final behind = {
      for (final row in rows)
        if (row.keyGeneration != generation) row.noteId,
    };
    var kept = 0;
    for (final note in held) {
      if (!behind.contains(note.id)) continue;
      if (_notes.keepAsOwn(note.id) == null) continue;
      _docs.remove(note.id);
      kept++;
    }
    if (kept > 0) {
      debugPrint('KapyNotes: rescue kept $kept note(s) as personal notes');
    }
  }

  /// Brings back what the personal space held before a reset: the log the
  /// reset set aside, read with [old], the key from before it. [pull] hands
  /// over its pages.
  ///
  /// Merged into the notes here as ordinary edits, which go up to the new
  /// log. A note this device lacks comes back whole; one it holds gains only
  /// what it is missing, since the documents share their history; and
  /// nothing deleted here comes back, neither a note nor words in one.
  /// Returns how many notes came back and how many changed, or null when
  /// this device holds no key to write them with, and nothing was read.
  Future<({int added, int changed})?> restoreArchive(
    Vault old,
    Future<OpsBatch?> Function(int after) pull,
  ) async {
    final personal = _keyring.personal;
    if (personal == null || _vault == null) return null;
    await _docs.load();
    _reconcileDirty();

    final docs = <String, NoteDoc>{};
    final gone = <String>{};
    var after = 0;
    while (true) {
      final batch = await pull(after);
      if (batch == null) break;
      final items = <_LogItem>[
        for (final op in batch.ops) _LogItem.op(op),
        for (final snap in batch.snapshots) _LogItem.snapshot(snap),
      ]..sort((a, b) => a.seq.compareTo(b.seq));
      for (final item in items) {
        if (item.isMarker) {
          if (item.deleted) gone.add(item.noteId);
          continue;
        }
        gone.remove(item.noteId);
        if (item.engine != fugueEngine) continue;
        final opened = await old.openRaw(item.payload, null);
        if (opened == null) continue;
        Object? decoded;
        try {
          decoded = jsonDecode(utf8.decode(opened));
        } on FormatException {
          continue;
        }
        if (decoded is! Map) continue;
        final doc = docs.putIfAbsent(
          item.noteId,
          () => NoteDoc(replica: 'restore'),
        );
        final ops = decoded['ops'];
        final snap = decoded['snap'];
        if (ops is List) {
          doc.apply(ops);
        } else if (snap is Map) {
          doc.mergeSnapshot(Map<String, Object?>.of(snap.cast()));
        }
      }
      if (!batch.hasMore || batch.cursor <= after) break;
      after = batch.cursor;
    }

    final deletedHere = {for (final stone in _notes.tombstones) stone.id};
    final at = _now();
    final arrived = <Note>[];
    var changed = 0;
    for (final MapEntry(key: id, value: doc) in docs.entries) {
      if (gone.contains(id) || deletedHere.contains(id)) continue;
      final local = _notes.byId(id);
      final record = _docs.get(id);
      if (local == null) {
        if (record != null) continue;
        // Seeded with the history it had, so a device that rejoins later
        // holding the same note adds nothing twice.
        final created = _docs.create(id, personal.id);
        created.doc.mergeSnapshot(doc.toSnapshot());
        final view = created.doc.view;
        final note = Note(
          id: id,
          body: view.body,
          formats: view.formats,
          attachments: view.attachments,
          drawing: view.drawing,
          createdAt: view.createdAt ?? at,
          updatedAt: at,
          archivedAt: view.archivedAt,
          hiddenAt: view.hiddenAt,
          trashedAt: view.trashedAt,
        );
        _seed(note, personal.id, created);
        arrived.add(note);
        continue;
      }
      if (local.spaceId != null || record == null) continue;
      if (record.spaceId != personal.id) continue;
      final state = doc.stateOps().toList();
      var grew = false;
      for (final ops in state) {
        if (record.doc.apply(ops)) grew = true;
      }
      if (!grew) continue;
      for (final ops in state) {
        record.outbox.add(
          OutboxEntry(
            id: _nextRequestId(),
            spaceId: personal.id,
            ops: ops,
            deviceSeq: ++record.deviceSeq,
          ),
        );
      }
      _docs.markDirty(id);
      _render(
        id,
        _Touched()
          ..changed = true
          ..at = at,
        space: personal,
        storedSpaceId: null,
        personalId: personal.id,
      );
      changed++;
    }
    if (arrived.isNotEmpty) _notes.importNotes(arrived);
    if (arrived.isNotEmpty || changed > 0) {
      notifyListeners();
      _scheduleReconcile();
      _scheduleSend();
    }
    return (added: arrived.length, changed: changed);
  }

  /// Ends a team space and brings its notes home: every note moves to the
  /// personal space as a seed under the master key, over HTTP, one at a
  /// time, and then the space goes. Nothing is deleted. Returns false if
  /// the notes are not all this device's to move yet.
  Future<bool> bringHome(String spaceId) async {
    final vault = _vault;
    final personal = _keyring.personal;
    final space = _keyring.byId(spaceId);
    if (vault == null || personal == null || space == null) return false;
    await _docs.load();
    _reconcileDirty();
    final mine = _notes.notesIn(spaceId);
    final going = mine.where((note) => !_holdsBack(note)).toList();
    if (going.any((note) => note.isDirty)) return false;
    for (final note in going) {
      final record = _docs.get(note.id);
      if (record == null || record.hasPending) return false;
    }

    final at = _now();
    for (final note in going) {
      final record = _docs.get(note.id)!;
      final snapshot = WireSnapshot(
        covers: _state.cursorFor(personal.id),
        epoch: 1,
        engine: fugueEngine,
        payload: await vault.sealRaw(
          _encode({'snap': record.doc.toSnapshot()}),
          null,
        ),
      );
      await _api.pushOps(
        OpsPush(
          spaceId: personal.id,
          noteId: note.id,
          from: spaceId,
          seed: true,
          snapshot: snapshot,
        ),
      );
      record.spaceId = personal.id;
      record.opsSinceSnapshot = 0;
      record.ownOpsSinceSnapshot = 0;
      record.keys.clear();
      _docs.markDirty(note.id);
    }
    try {
      await _api.stopSharing(spaceId, const []);
    } on SyncRefusedException catch (error) {
      // Moving the last note out of a space nobody else is in reaps it on
      // the server, so there is nothing left to stop. Only the server saying
      // so: a 404 from anything in between leaves the space followed.
      if (error.status != 404 || error.code != 'no such space') rethrow;
    }
    _notes.bringHome(mine.map((note) => note.id), at: at);
    _state.forgetSpace(spaceId);
    _subscribed.remove(spaceId);
    _caughtUp.remove(spaceId);
    return true;
  }

  /// Notes from spaces this account is no longer in. Clean ones go; ones
  /// with unsynced edits come home as the user's own notes.
  final Set<String> _left = {};

  /// The user left [spaceId] themselves and chose what to keep, so nothing
  /// unsent there is kept for them again when the space is forgotten.
  void left(String spaceId) => _left.add(spaceId);

  void _forgetDepartedSpaces() {
    final live = {for (final space in _keyring.spaces) space.id};
    final home = _keyring.personal?.id;
    for (final spaceId in _notes.spaceIds) {
      if (live.contains(spaceId)) continue;
      // Notes whose history already arrived at home came home with the
      // space's last trip, on another device; they are not this space's to
      // drop.
      _notes.bringHome([
        for (final note in _notes.notesIn(spaceId))
          if (home != null && _docs.get(note.id)?.spaceId == home) note.id,
      ], at: _now());
      if (!_left.remove(spaceId)) {
        // Removed rather than left: an edit still in the outbox is unsynced
        // work all the same, and is kept as the user's own note.
        for (final note in _notes.notesIn(spaceId)) {
          if (_docs.get(note.id)?.hasPending ?? false) _notes.touch(note.id);
        }
      }
      final kept = _notes.forgetSpace(spaceId);
      _state.forgetSpace(spaceId);
      _subscribed.remove(spaceId);
      _caughtUp.remove(spaceId);
      for (final record in _docs.records.toList()) {
        if (record.spaceId == spaceId) _docs.remove(record.noteId);
      }
      if (kept.isNotEmpty) {
        debugPrint(
          'KapyNotes: kept ${kept.length} unsynced note(s) from a space '
          'this account left',
        );
      }
    }
  }

  /// Each owned space's count of live notes when it was last looked through
  /// for un-shares that never went up.
  final Map<String, int> _lostUnsharesChecked = {};

  /// Finishes un-shares that builds 1.29 to 1.33 lost (KAP-110): the note
  /// is back in this account's own notes, but the move never went up, so the
  /// server still holds it live in the shared space and everyone there keeps
  /// it. Its record names the space still, as 1.33 leaves it, or home. The
  /// space's count of live notes running ahead of the notes this device holds
  /// in it is the sign, and the space's note keys name what the server holds
  /// there. A move already
  /// queued is left to go on its own.
  Future<void> _finishLostUnshares() async {
    final personal = _keyring.personal;
    if (personal == null) return;
    for (final space in _keyring.spaces) {
      if (!space.isTeam || !space.isOwner) continue;
      if (_needsPro.contains(space.id) || !_caughtUp.contains(space.id)) {
        continue;
      }
      if (_notes.notesIn(space.id).length >= space.liveNotes) continue;
      if (_lostUnsharesChecked[space.id] == space.liveNotes) continue;
      try {
        await _finishLostUnsharesIn(space, personal.id);
      } on SyncRefusedException catch (error) {
        debugPrint('KapyNotes: un-shares in ${space.id}: ${error.code}');
      } on SyncTransientException catch (error) {
        debugPrint('KapyNotes: un-shares in ${space.id}: ${error.message}');
      }
    }
  }

  Future<void> _finishLostUnsharesIn(Space space, String personalId) async {
    bool lost(String? noteId) {
      final note = noteId == null ? null : _notes.byId(noteId);
      final record = noteId == null ? null : _docs.get(noteId);
      return note != null &&
          record != null &&
          note.spaceId == null &&
          (record.spaceId == personalId || record.spaceId == space.id);
    }

    final rows = await _api.fetchNoteKeys(space.id);
    final candidates = [
      for (final row in rows)
        if (lost(row.noteId)) row.noteId!,
    ];
    // Something on its way is looked at again on a later pass, after it has
    // landed: a move of this device's own still queued, or the space's log or
    // this account's own running ahead of this device. A note another of this
    // account's devices has just shared into the space looks lost until both
    // its seed and the marker it left at home arrive here, and must not be
    // taken straight back. The server writes the two together.
    var busy = false;
    if (candidates.isNotEmpty) {
      for (final log in [space.id, personalId]) {
        final ahead = await _api.pullOps(
          space: log,
          after: _state.cursorFor(log),
          limit: 1,
        );
        if (!ahead.isEmpty) busy = true;
      }
    }
    for (final noteId in candidates) {
      if (busy) break;
      final note = _notes.byId(noteId);
      final record = _docs.get(noteId);
      if (!lost(noteId)) continue;
      if (note!.isDirty || record!.hasPending) {
        busy = true;
        continue;
      }
      debugPrint('KapyNotes: finishing an un-share that never went up');
      record.spaceId = space.id;
      // Builds up to 1.30 that hold the note in the space take a seed with
      // nothing new in it for no change, and the space's delete marker after
      // it for a delete. The seed always carries a change, so they bring the
      // note home before the marker comes.
      record.doc.restamp(note.createdAt, _now());
      _reconcileInto(record, note, personalId);
      _docs.markDirty(noteId);
    }
    if (!busy) _lostUnsharesChecked[space.id] = space.liveNotes;
  }

  /// Each space's list of the notes this account took out of its own notes,
  /// so a Delete on one device keeps the note away on all of them, and one
  /// the server let go of comes back from its history.
  void _applyHidden() {
    for (final space in _keyring.spaces) {
      final hidden = space.hiddenNotes;
      if (hidden == null || !space.isTeam) continue;
      _bringBack(_notes.applyHidden(space.id, hidden));
    }
  }

  /// Sends the dismissals made on this device until a space's list carries
  /// them, last in a pass so nothing else waits on them. A server that will
  /// not take one keeps it on this device alone, as before, and is not asked
  /// again; one that cannot be reached is asked on the next pass. One made
  /// under an earlier membership of the space is let go.
  Future<void> _sendHidden() async {
    for (final dismissal in _notes.unsentDismissals) {
      final space = _keyring.byId(dismissal.spaceId);
      if (space == null) continue;
      final joined = space.member(_keyring.userId)?.joinedAt;
      final then = dismissal.joinedAt;
      // Whole milliseconds, as the dismissal keeps them, whatever precision
      // the server answers in.
      if (then != null &&
          joined != null &&
          joined.millisecondsSinceEpoch != then.millisecondsSinceEpoch) {
        final editedAt = _notes.undismissStale(dismissal.noteId, space.id);
        _bringBack([(id: dismissal.noteId, editedAt: editedAt)]);
        continue;
      }
      try {
        await _api.hideNote(space.id, dismissal.noteId);
      } on SyncRefusedException catch (error) {
        debugPrint('KapyNotes: dismissal not sent: ${error.code}');
        _notes.keepDismissalLocal(dismissal.noteId);
      } on SyncTransientException {
        _retryHidden();
        return;
      }
    }
    _hideFailures = 0;
  }

  /// Sends the dismissals again on their own, backing off as the note sync
  /// does, while the server asks for patience: a pass goes on without them.
  void _retryHidden() {
    if (_disposed || _hideRetry != null) return;
    _hideFailures++;
    final backoff = minRetry * pow(2, min(_hideFailures - 1, 10)).toDouble();
    _hideRetry = Timer(backoff > maxRetry ? maxRetry : backoff, () {
      _hideRetry = null;
      unawaited(
        _sendHidden().catchError(
          (Object error) =>
              debugPrint('KapyNotes: dismissals not sent: $error'),
        ),
      );
    });
  }

  /// Renders notes that are no longer kept away from their history, which
  /// went on arriving while they were.
  void _bringBack(List<({String id, DateTime? editedAt})> notes) {
    final personalId = _keyring.personal?.id;
    for (final (id: noteId, :editedAt) in notes) {
      final record = _docs.get(noteId);
      final space = record == null ? null : _keyring.byId(record.spaceId);
      if (space == null) continue;
      _render(
        noteId,
        _Touched()
          ..changed = true
          ..at = editedAt,
        space: space,
        storedSpaceId: space.isPersonal ? null : space.id,
        personalId: personalId,
      );
    }
  }

  // -------------------------------------------------------------------------
  // Polling and retries
  // -------------------------------------------------------------------------

  /// The fallback, and only ever that: it runs while the socket is down and
  /// stops the moment it comes back.
  void _startPolling() {
    if (_disposed || _poll != null || !_foreground) return;
    _poll = Timer.periodic(pollInterval, (_) => unawaited(syncNow()));
  }

  void _stopPolling() {
    _poll?.cancel();
    _poll = null;
  }

  void _scheduleRetry({bool soon = false}) {
    if (_disposed || _retryTimer != null) return;
    if (!soon) _failures++;
    final backoff = soon
        ? minRetry
        : minRetry * pow(2, min(max(_failures - 1, 0), 10)).toDouble();
    final capped = backoff > maxRetry ? maxRetry : backoff;
    final jitter = Random().nextDouble() * 0.3 + 0.85;
    _retryTimer = Timer(
      Duration(milliseconds: (capped.inMilliseconds * jitter).round()),
      () {
        _retryTimer = null;
        unawaited(syncNow());
      },
    );
  }

  String _nextRequestId() =>
      '${_state.deviceId.substring(0, 8)}-${++_requestCounter}-${_now().millisecondsSinceEpoch}';

  /// Idle, unless a note, or the tasks and tags, the server refused are still
  /// waiting: then failed, and saying which, rather than a pass reading as
  /// synced without them.
  void _settle() {
    // A note deleted, or gone with a space this account left or was taken
    // out of, has nothing left to open.
    _unopenable.removeWhere((id) => _notes.byId(id) == null);
    final problem = _stuck.isNotEmpty
        ? _stuckError
        : _unopenable.isNotEmpty
        ? unopenableProblem
        : _tasks?.refusal;
    _lastError = problem;
    _setStatus(problem == null ? SyncStatus.idle : SyncStatus.failed);
  }

  /// What a failure that is worth retrying says: offline only when this
  /// device has no network, the server not answering otherwise.
  static SyncStatus _waitingOn(SyncTransientException error) =>
      error.offline ? SyncStatus.offline : SyncStatus.unreachable;

  void _setStatus(SyncStatus status) {
    if (_status == status) return;
    _status = status;
    if (!_disposed) notifyListeners();
  }

  @override
  void notifyListeners() {
    // Work already under way when the service goes, an answer from the
    // server or a page being applied, finishes without anyone to tell.
    if (_disposed) return;
    super.notifyListeners();
  }

  @override
  void dispose() {
    leaveNote();
    _disposed = true;
    _notes.removeListener(_onNotesChanged);
    _sendTimer?.cancel();
    _retryTimer?.cancel();
    _hideRetry?.cancel();
    _presenceExpiryTimer?.cancel();
    _stopPolling();
    _disconnect();
    _tasks?.dispose();
    _caretPulse.dispose();
    unawaited(_sharedChanges.close());
    super.dispose();
  }
}

/// What one batch did to the notes this device holds in a shared space
/// somebody else owns.
class SharedChange {
  const SharedChange({
    required this.spaceId,
    required this.arrived,
    required this.removed,
    required this.wholeHistory,
  });

  final String spaceId;

  /// Notes that are here now and were not before the batch.
  final List<Note> arrived;

  /// Notes that were here before the batch, as they were, and are gone.
  final List<Note> removed;

  /// Whether the batch started from nothing: the space's whole history, as
  /// a device pulls it when it first sees the space.
  final bool wholeHistory;
}

/// A [ChangeNotifier] anyone holding it may fire.
class _Pulse extends ChangeNotifier {
  void pulse() => notifyListeners();
}

/// What this device last reported doing in a shared note.
class _LocalPresence {
  _LocalPresence({
    required this.noteId,
    required this.spaceId,
    required this.key,
  });

  final String noteId;
  final String spaceId;
  Uint8List key;

  /// The caret, as offsets into [text] — the editor's text when it reported,
  /// which the document may not have caught up with yet.
  int base = 0;
  int extent = 0;
  String? text;
  bool typing = false;
}

/// The frame last written, kept whole: the server only honours a stop that
/// repeats the frame it is stopping.
class _SentPresence {
  const _SentPresence({
    required this.spaceId,
    required this.box,
    required this.json,
    required this.typing,
  });

  final String spaceId;
  final SealedBox box;

  /// The plaintext it sealed, so an unchanged caret is not sent again.
  final String json;
  final bool typing;
}

class _RemotePresence {
  const _RemotePresence({
    required this.userId,
    required this.spaceId,
    required this.noteId,
    required this.typing,
    required this.selection,
    required this.fallback,
    required this.movedAt,
    required this.expiresAt,
    this.leaving = false,
  });

  final String userId;
  final String spaceId;
  final String noteId;
  final bool typing;

  /// Where their caret is. Null from a build that sends no caret.
  final AnchoredSelection? selection;

  /// Where it was before, for as long as [selection] names characters that
  /// have not arrived here yet.
  final AnchoredSelection? fallback;
  final DateTime movedAt;
  final DateTime expiresAt;

  /// Their device has said it is going; this is the lingering remainder.
  final bool leaving;

  _RemotePresence leavingBy(DateTime until) => _RemotePresence(
    userId: userId,
    spaceId: spaceId,
    noteId: noteId,
    typing: false,
    selection: selection,
    fallback: fallback,
    movedAt: movedAt,
    expiresAt: until,
    leaving: true,
  );
}

/// One entry of a space's log, op or snapshot, in the order it was written.
class _LogItem {
  _LogItem.op(WireStoredOp op)
    : seq = op.seq,
      noteId = op.noteId,
      deviceId = op.deviceId,
      deviceSeq = op.deviceSeq,
      epoch = op.epoch,
      engine = op.engine,
      payload = op.payload,
      deleted = op.deleted,
      at = op.at,
      isSnapshot = false,
      isMarker = op.isMarker;

  _LogItem.snapshot(WireStoredSnapshot snap)
    : seq = snap.seq,
      noteId = snap.noteId,
      deviceId = snap.deviceId,
      deviceSeq = null,
      epoch = snap.epoch,
      engine = snap.engine,
      payload = snap.payload,
      deleted = snap.deleted,
      at = snap.at,
      isSnapshot = true,
      isMarker = false;

  final int seq;
  final String noteId;
  final String deviceId;

  /// The writer's own number for an op; snapshots carry none.
  final int? deviceSeq;
  final int epoch;
  final String engine;
  final SealedBox payload;
  final bool deleted;
  final DateTime at;
  final bool isSnapshot;
  final bool isMarker;
}

/// What a batch did to one note, for the render at the end.
class _Touched {
  bool changed = false;
  bool arrived = false;
  bool deleted = false;
  DateTime? at;

  /// The local copy as it stood before the note's history first arrived.
  Note? localBefore;
}
