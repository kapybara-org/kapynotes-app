import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography_plus/cryptography_plus.dart';

import 'package:kapy_notes/sync/auth_api.dart';
import 'package:kapy_notes/sync/key_wrap.dart';
import 'package:kapy_notes/sync/link_api.dart';
import 'package:kapy_notes/sync/link_flow.dart';

/// One /v1/link record, as the server keeps it.
class FakeLink {
  FakeLink({
    required this.linkId,
    required this.locator,
    required this.expiresAt,
    this.offered = false,
  });

  final Uint8List linkId;
  final String locator;
  final bool offered;
  LinkState state = LinkState.open;
  DateTime expiresAt;
  LinkVoidReason? reason;

  /// The signed-in side: the session that offered or claimed it.
  String? boundToken;
  String? pollToken;
  LinkPeer? approver;
  LinkPeer? joiner;
  LinkHello? hello;
  Uint8List? proofQr;
  Uint8List? proofTyped;
  Uint8List? macQr;
  Uint8List? macTyped;
  Uint8List? mac;
  LinkReadBy? via;
  SealedToPublicKey? sealed;
  Uint8List? macGrant;
  Completer<void> changed = Completer<void>();

  String get id => b64u(linkId);

  void move(LinkState next, {DateTime? until, LinkVoidReason? why}) {
    state = next;
    if (until != null) expiresAt = until;
    reason = why;
    if (!changed.isCompleted) changed.complete();
    changed = Completer<void>();
  }
}

/// The server's side of WIRE.md, in memory, with its rules: one claim or
/// join per link (a second voids it), 2 min open, 2 min claimed, 60 s
/// approved, collect once, a bound link invisible to other accounts, and the
/// limits. Its clock is [now] plus [skew], so tests move time without
/// waiting.
class FakeLinkServer implements LinkApi {
  FakeLinkServer({required this.users});

  /// Sessions: token to user id. A collect adds one.
  final Map<String, String> sessions = {};

  /// Accounts, for collect's user.
  final AccountUser Function(String userId) users;

  final Map<String, FakeLink> links = {};
  Duration skew = Duration.zero;
  DateTime get now => DateTime.now().toUtc().add(skew);

  Duration openLife = const Duration(minutes: 2);
  Duration claimedLife = const Duration(minutes: 2);
  Duration approvedLife = const Duration(seconds: 60);

  /// How long a wait holds when nothing changes; 25 s on the real server.
  Duration hold = const Duration(milliseconds: 40);

  /// No network at all, or only for waits.
  bool offline = false;
  bool waitsDown = false;

  /// Waits that get no answer before the next one is answered.
  int waitsToFail = 0;

  /// While set, the new device's waits hang once they have an answer, and
  /// then lose their connection when it completes: a device that went quiet.
  Completer<void>? pollGate;

  /// Runs once an approval lands, as something elsewhere might meanwhile.
  void Function()? afterApprove;

  /// What the server reads from user agents.
  String joinerPlatform = 'iPhone';

  /// A peer name as a careless server might pass it on, unchecked.
  String? joinerName;
  String approverPlatform = 'Mac';

  /// A server that cheats or breaks: flips a byte of every hello MAC it hands
  /// on, swaps its own key in for the new device's, or flips the grant's MAC.
  bool tamperHello = false;
  bool swapJoinPublic = false;
  bool tamperGrant = false;

  /// Creates and offers answered 409 taken before one is let through.
  int refuseAsTaken = 0;

  /// Claims and joins whose proof didn't check.
  int wrongProofs = 0;

  /// Every create and offer as sent, the refused ones included.
  final List<
    ({String linkId, String locator, String proofQr, String proofTyped})
  >
  attempts = [];

  final List<String> calls = [];
  int creates = 0;
  int collects = 0;
  final Map<String, int> _wrongLocators = {};
  final Map<String, int> _approves = {};

  final Random _random = Random();

  Never _refuse(
    int status,
    String code, {
    int? retryAfter,
    LinkVoidReason? reason,
  }) => throw LinkApiException(
    switch (code) {
      'not_found' => LinkFailure.wrongCode,
      'second_claim' => LinkFailure.twoDevices,
      'expired' => LinkFailure.ranOut,
      'voided' => failureFor(reason),
      'declined' => LinkFailure.declined,
      'rate_limited' => LinkFailure.tooManyTries,
      'too_many_today' => LinkFailure.tooManyToday,
      _ => LinkFailure.other,
    },
    code: code,
    status: status,
    retryAfter: retryAfter == null ? null : Duration(seconds: retryAfter),
    reason: reason,
  );

  void _net(String call) {
    calls.add(call);
    if (offline) throw const LinkApiException(LinkFailure.offline);
  }

  String _user(String token) => sessions[token] ?? _refuse(401, 'unauthorized');

  void _tick(FakeLink link) {
    final live =
        link.state == LinkState.open ||
        link.state == LinkState.claimed ||
        link.state == LinkState.approved;
    if (live && !now.isBefore(link.expiresAt)) {
      link.sealed = null;
      link.macGrant = null;
      link.move(LinkState.expired);
    }
  }

  /// Refuses a link that is over.
  void _over(FakeLink link) {
    switch (link.state) {
      case LinkState.expired:
        _refuse(410, 'expired');
      case LinkState.voided:
        _refuse(410, 'voided', reason: link.reason);
      case LinkState.declined:
        _refuse(410, 'declined');
      case LinkState.done:
        _refuse(409, 'wrong_state');
      default:
    }
  }

  /// Live links only: a locator is unique among those.
  FakeLink? _byLocator(String locator) {
    for (final link in links.values) {
      _tick(link);
      final live =
          link.state == LinkState.open ||
          link.state == LinkState.claimed ||
          link.state == LinkState.approved;
      if (live && link.locator == locator) return link;
    }
    return null;
  }

  static final RegExp _unsafe = RegExp(
    r'[\p{Cc}\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]',
    unicode: true,
  );

  void _name(String name) {
    if (name.isEmpty || name.length > 80 || _unsafe.hasMatch(name)) {
      _refuse(400, 'bad_request');
    }
  }

  /// SHA-256(proof) against the stored hash, as the server compares.
  Future<bool> _proves(Uint8List proof, Uint8List? hash) async {
    if (hash == null) return false;
    final got = (await Sha256().hash(proof)).bytes;
    var diff = got.length ^ hash.length;
    for (var i = 0; i < got.length && i < hash.length; i++) {
      diff |= got[i] ^ hash[i];
    }
    return diff == 0;
  }

  String _token() => List.generate(32, (_) => _random.nextInt(256)).join('.');

  FakeLink _add(
    Uint8List linkId,
    String locator,
    Uint8List proofQr,
    Uint8List proofTyped, {
    bool offered = false,
  }) {
    final id = b64u(linkId);
    attempts.add((
      linkId: id,
      locator: locator,
      proofQr: b64u(proofQr),
      proofTyped: b64u(proofTyped),
    ));
    if (refuseAsTaken > 0) {
      refuseAsTaken--;
      _refuse(409, 'taken');
    }
    if (!RegExp(r'^[0-9A-HJKMNP-TV-Z]{4}$').hasMatch(locator) ||
        proofQr.length != 32 ||
        proofTyped.length != 32) {
      _refuse(400, 'bad_request');
    }
    if (links.containsKey(id) || _byLocator(locator) != null) {
      _refuse(409, 'taken');
    }
    final link = FakeLink(
      linkId: linkId,
      locator: locator,
      expiresAt: now.add(openLife),
      offered: offered,
    );
    link
      ..proofQr = proofQr
      ..proofTyped = proofTyped;
    links[id] = link;
    return link;
  }

  Uint8List _flip(Uint8List bytes) => Uint8List.fromList(bytes)..[0] ^= 0x01;

  LinkHello _handed(LinkHello hello) => swapJoinPublic
      ? LinkHello(
          joinPublic: Uint8List(32)..fillRange(0, 32, 7),
          name: hello.name,
          platform: hello.platform,
          appVersion: hello.appVersion,
        )
      : hello;

  Uint8List _handedMac(Uint8List mac) => tamperHello ? _flip(mac) : mac;

  @override
  Future<LinkCreated> create({
    required Uint8List linkId,
    required String locator,
    required LinkHello hello,
    required Uint8List macQr,
    required Uint8List macTyped,
    required Uint8List proofQr,
    required Uint8List proofTyped,
  }) async {
    _net('create');
    _name(hello.name);
    final link = _add(linkId, locator, proofQr, proofTyped)
      ..hello = hello
      ..macQr = macQr
      ..macTyped = macTyped
      ..pollToken = _token()
      ..joiner = LinkPeer(
        name: joinerName ?? hello.name,
        platform: joinerPlatform,
      );
    creates++;
    return LinkCreated(
      locator: link.locator,
      pollToken: link.pollToken,
      expiresAt: link.expiresAt,
    );
  }

  @override
  Future<LinkCreated> offer({
    required String token,
    required Uint8List linkId,
    required String locator,
    required String name,
    required Uint8List proofQr,
    required Uint8List proofTyped,
  }) async {
    _net('offer');
    _user(token);
    _name(name);
    final link = _add(linkId, locator, proofQr, proofTyped, offered: true)
      ..boundToken = token
      ..approver = LinkPeer(name: name, platform: approverPlatform);
    creates++;
    return LinkCreated(locator: link.locator, expiresAt: link.expiresAt);
  }

  @override
  Future<LinkClaimed> claim({
    required String token,
    Uint8List? linkId,
    String? locator,
    required String name,
    required Uint8List proof,
  }) async {
    _net('claim');
    final user = _user(token);
    _name(name);
    final wrong = _wrongLocators[user] ?? 0;
    if (wrong >= 5) _refuse(429, 'rate_limited', retryAfter: 600);
    final link = linkId != null ? links[b64u(linkId)] : _byLocator(locator!);
    final proven =
        link != null &&
        !link.offered &&
        await _proves(proof, linkId != null ? link.proofQr : link.proofTyped);
    if (!proven) {
      if (link != null) wrongProofs++;
      _wrongLocators[user] = wrong + 1;
      _refuse(404, 'not_found');
    }
    _tick(link);
    if (link.state == LinkState.claimed || link.state == LinkState.approved) {
      if (link.boundToken == token) return _claimed(link);
      link.move(LinkState.voided, why: LinkVoidReason.secondClaim);
      _refuse(409, 'second_claim');
    }
    _over(link);
    link
      ..boundToken = token
      ..approver = LinkPeer(name: name, platform: approverPlatform)
      ..move(LinkState.claimed, until: now.add(claimedLife));
    return _claimed(link);
  }

  LinkClaimed _claimed(FakeLink link) => LinkClaimed(
    linkId: link.linkId,
    hello: _handed(link.hello!),
    peer: link.joiner!,
    macQr: _handedMac(link.macQr!),
    macTyped: _handedMac(link.macTyped!),
    expiresAt: link.expiresAt,
  );

  @override
  Future<LinkJoined> join({
    Uint8List? linkId,
    String? locator,
    required LinkHello hello,
    required Uint8List mac,
    required LinkReadBy via,
    required Uint8List proof,
  }) async {
    _net('join');
    _name(hello.name);
    final link = linkId != null ? links[b64u(linkId)] : _byLocator(locator!);
    final proven =
        link != null &&
        link.offered &&
        await _proves(proof, linkId != null ? link.proofQr : link.proofTyped);
    if (!proven) {
      if (link != null) wrongProofs++;
      _refuse(404, 'not_found');
    }
    _tick(link);
    _over(link);
    if (link.state != LinkState.open) {
      link.move(LinkState.voided, why: LinkVoidReason.secondClaim);
      _refuse(409, 'second_claim');
    }
    link
      ..hello = hello
      ..mac = mac
      ..via = via
      ..pollToken = _token()
      ..joiner = LinkPeer(name: hello.name, platform: joinerPlatform)
      ..move(LinkState.claimed, until: now.add(claimedLife));
    return LinkJoined(
      pollToken: link.pollToken!,
      peer: link.approver!,
      expiresAt: link.expiresAt,
      linkId: link.linkId,
    );
  }

  FakeLink _authorised(Uint8List linkId, LinkAuth auth) {
    final link = links[b64u(linkId)];
    if (link == null) _refuse(404, 'not_found');
    final ok = switch (auth) {
      PollAuth(:final pollToken) => link.pollToken == pollToken,
      SessionAuth(:final token) =>
        link.boundToken != null && link.boundToken == token,
    };
    if (!ok) _refuse(404, 'not_found');
    return link;
  }

  @override
  Future<LinkWaited> wait({
    required Uint8List linkId,
    required LinkState since,
    required LinkAuth auth,
  }) async {
    _net('wait');
    if (waitsDown || waitsToFail > 0) {
      if (waitsToFail > 0) waitsToFail--;
      await Future<void>.delayed(hold);
      throw const LinkApiException(LinkFailure.offline);
    }
    final link = _authorised(linkId, auth);
    _tick(link);
    if (link.state == since) {
      await link.changed.future.timeout(hold, onTimeout: () {});
      _tick(link);
    }
    if (pollGate case final gate? when auth is PollAuth) {
      await gate.future;
      throw const LinkApiException(LinkFailure.offline);
    }
    final joining = auth is PollAuth;
    final claimedOrLater = link.state != LinkState.open;
    return LinkWaited(
      state: link.state,
      expiresAt: link.expiresAt,
      peer: joining
          ? (link.offered || claimedOrLater ? link.approver : null)
          : (claimedOrLater ? link.joiner : null),
      hello: !joining && link.offered && link.hello != null
          ? _handed(link.hello!)
          : null,
      mac: !joining && link.offered && link.mac != null
          ? _handedMac(link.mac!)
          : null,
      via: !joining && link.offered ? link.via : null,
      reason: link.reason,
    );
  }

  @override
  Future<DateTime?> approve({
    required String token,
    required Uint8List linkId,
    required SealedToPublicKey sealed,
    required Uint8List macGrant,
  }) async {
    _net('approve');
    final user = _user(token);
    final link = _authorised(linkId, SessionAuth(token));
    _tick(link);
    _over(link);
    if (link.state != LinkState.claimed) _refuse(409, 'wrong_state');
    final today = _approves[user] ?? 0;
    if (today >= 10) _refuse(429, 'too_many_today');
    _approves[user] = today + 1;
    link
      ..sealed = sealed
      ..macGrant = macGrant
      ..move(LinkState.approved, until: now.add(approvedLife));
    afterApprove?.call();
    return link.expiresAt;
  }

  @override
  Future<void> decline({
    required String token,
    required Uint8List linkId,
  }) async {
    _net('decline');
    final link = _authorised(linkId, SessionAuth(token));
    _tick(link);
    _over(link);
    if (link.state != LinkState.claimed) _refuse(409, 'wrong_state');
    link.move(LinkState.declined);
  }

  @override
  Future<void> voidLink({
    required Uint8List linkId,
    required LinkVoidReason reason,
    required LinkAuth auth,
  }) async {
    _net('void');
    if (reason == LinkVoidReason.secondClaim) _refuse(400, 'bad_request');
    final link = _authorised(linkId, auth);
    _tick(link);
    _over(link);
    link
      ..sealed = null
      ..macGrant = null
      ..move(LinkState.voided, why: reason);
  }

  @override
  Future<LinkCollected> collect({
    required Uint8List linkId,
    required String pollToken,
  }) async {
    _net('collect');
    final link = _authorised(linkId, PollAuth(pollToken));
    _tick(link);
    _over(link);
    if (link.state != LinkState.approved) _refuse(409, 'wrong_state');
    final userId = sessions[link.boundToken]!;
    final token = 'linked-${++collects}';
    sessions[token] = userId;
    final sealed = link.sealed!;
    final mac = link.macGrant!;
    link
      ..sealed = null
      ..macGrant = null
      ..move(LinkState.done);
    return LinkCollected(
      token: token,
      user: users(userId),
      sealed: sealed,
      macGrant: tamperGrant ? _flip(mac) : mac,
    );
  }
}
