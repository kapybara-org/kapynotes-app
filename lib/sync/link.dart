import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography_plus/cryptography_plus.dart';
import 'package:flutter/foundation.dart';

import 'config.dart';
import 'key_wrap.dart';
import 'link_api.dart';
import 'link_flow.dart';
import 'sealed_box.dart';

/// Linking a device: the protocol behind [LinkFlows] (spec §3.2–§3.6, with
/// WIRE.md for the HTTP side).
///
/// ## What a code carries
/// - Square code: `<site>link#1.<linkId>.<S>`. linkId is 16 random bytes and
///   S 32, both base64url without padding, made by the showing device. S is
///   after the #, so it never reaches a server.
/// - Typed code: "LLLL CCCC CCCC". L is the server's 4-character locator, C a
///   40-bit secret (5 random bytes) the server never sees, both in Crockford
///   base32, read forgivingly (case, spaces and dashes ignored; I and L read as
///   1, O as 0).
///
/// The showing device draws linkId, S, C and the locator. The server keeps
/// the locator unique among live links and answers 409 taken on a clash, and
/// the device then draws all four again.
///
/// ## Keys and proofs (only the two devices hold the keys)
/// - T = SHA-256("kapynotes link v1 typed " ‖ locator), first 16 bytes: the
///   salt of every typed code, in both flows, so a reader can derive it from
///   the typed code alone.
/// - A = Argon2id(the 5 bytes of C, salt T), the vault's default cost
///   (19 MiB, t=2, p=1), 32 bytes out, run once per code.
/// - K_qr = HKDF-SHA256(ikm S, salt linkId, info "kapynotes link v1 qr").
/// - K_typed = HKDF-SHA256(ikm A, salt T, info "kapynotes link v1 typed").
/// - proofQr = HKDF-SHA256(ikm S, salt linkId, info "kapynotes link v1
///   proof qr"); proofTyped = HKDF-SHA256(ikm A, salt T, info "kapynotes link
///   v1 proof typed"). Create and offer send SHA-256 of each; a claim or join
///   sends the proof itself, and the server compares hashes. HKDF is one-way,
///   so a proof gives the server no MAC key.
///
/// ## The MAC inputs (HMAC-SHA256, 32 bytes out)
/// Every field is framed as frame(x) = uint32 big-endian length(x) ‖ x, so no
/// two different inputs share bytes. Strings are UTF-8.
///
///     hello = frame("kapynotes link v1 hello") ‖ frame(bind)
///           ‖ frame(joinPublic) ‖ frame(name) ‖ frame(platform)
///           ‖ frame(appVersion)
///     grant = frame("kapynotes link v1 grant") ‖ frame(linkId)
///           ‖ frame(sealed.ephemeralPublic) ‖ frame(sealed.nonce)
///           ‖ frame(sealed.wrapped) ‖ uint32 big-endian sealed.version
///
/// bind is linkId (16 bytes) whenever the device writing the hello knows it.
/// The one case it doesn't is a new device typing a signed-in device's code:
/// it sends its MAC before the server tells it linkId, so bind is the
/// locator's 4 ASCII bytes there. A new device that shows its code sends
/// both macQr (under K_qr) and macTyped (under K_typed), and accepts a grant
/// under either, since it can't know which way its code was read.
///
/// ## The grant
/// plain is UTF-8 JSON:
///
///     { "v": 1, "masterKey": b64u(32 bytes), "generation": int,
///       "accountEmail": string, "fromName": string, "fromPlatform": string,
///       "settings"?: { store key: value } }
///
/// sealed = SealedToPublicKey(joinPublic, plain), as key_wrap.dart seals a
/// space key to a member. The new device checks macGrant first, then opens
/// the grant, then [LinkHost.adopt] proves the key with the new session
/// before anything is kept.
///
/// J_priv, S, C and both MAC keys live only in memory, in the link object,
/// and are zeroed when it ends: done, failed or cancelled.

// ---------------------------------------------------------------------------
// Codes
// ---------------------------------------------------------------------------

const String _crockford = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

/// Upper case, I and L as 1, O as 0, spaces and dashes dropped. Null when a
/// character isn't in the alphabet.
String? normalizeCrockford(String text) {
  final out = StringBuffer();
  for (final rune in text.toUpperCase().runes) {
    final char = String.fromCharCode(rune);
    if (char.trim().isEmpty || char == '-') continue;
    final mapped = switch (char) {
      'I' || 'L' => '1',
      'O' => '0',
      _ => char,
    };
    if (!_crockford.contains(mapped)) return null;
    out.write(mapped);
  }
  return out.toString();
}

String _encode40(Uint8List secret) {
  var value = 0;
  for (final byte in secret) {
    value = (value << 8) | byte;
  }
  final out = StringBuffer();
  for (var shift = 35; shift >= 0; shift -= 5) {
    out.write(_crockford[(value >> shift) & 0x1f]);
  }
  return out.toString();
}

Uint8List _decode40(String chars) {
  var value = 0;
  for (final char in chars.split('')) {
    value = (value << 5) | _crockford.indexOf(char);
  }
  return Uint8List.fromList([
    for (var shift = 32; shift >= 0; shift -= 8) (value >> shift) & 0xff,
  ]);
}

/// A typed code, read.
@immutable
class TypedLinkCode {
  const TypedLinkCode(this.locator, this.secret);

  /// Four characters, as the server keeps them.
  final String locator;

  /// C: five bytes.
  final Uint8List secret;
}

/// Null for anything that isn't twelve characters of a typed code.
TypedLinkCode? parseTypedLinkCode(String typed) {
  final clean = normalizeCrockford(typed);
  if (clean == null || clean.length != 12) return null;
  return TypedLinkCode(clean.substring(0, 4), _decode40(clean.substring(4)));
}

/// "K7QM 2XD9 T4RB".
String formatTypedLinkCode(String locator, Uint8List secret) {
  final c = _encode40(secret);
  return '$locator ${c.substring(0, 4)} ${c.substring(4)}';
}

String get _site =>
    kSiteBaseUrl.endsWith('/') ? kSiteBaseUrl : '$kSiteBaseUrl/';

/// The square code's text.
String linkCodeUrl(Uint8List linkId, Uint8List secret) =>
    '${_site}link#1.${b64u(linkId)}.${b64u(secret)}';

/// A square code, read: linkId and S. Null for anything else, so a scanner
/// keeps looking. The host isn't checked: a code made to look like ours gains
/// nothing from the right host, and a build pointed at a local site still
/// reads its own codes.
({Uint8List linkId, Uint8List secret})? parseLinkCodeUrl(String text) {
  final uri = Uri.tryParse(text.trim());
  if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
    return null;
  }
  if (uri.pathSegments.isEmpty || uri.pathSegments.last != 'link') return null;
  final parts = uri.fragment.split('.');
  if (parts.length != 3 || parts[0] != '1') return null;
  final linkId = fromB64u(parts[1], 16);
  final secret = fromB64u(parts[2], 32);
  if (linkId == null || secret == null) return null;
  return (linkId: linkId, secret: secret);
}

// ---------------------------------------------------------------------------
// Keys and MACs
// ---------------------------------------------------------------------------

/// Argon2id's cost for a typed code. The vault's defaults; tests pass less.
@immutable
class LinkKdf {
  const LinkKdf({
    this.memory = KdfParams.defaultMemory,
    this.iterations = KdfParams.defaultIterations,
    this.parallelism = KdfParams.defaultParallelism,
  });
  final int memory;
  final int iterations;
  final int parallelism;
}

final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
final Hmac _hmac = Hmac.sha256();

Future<Uint8List> _derive(List<int> ikm, List<int> salt, String info) async {
  final key = await _hkdf.deriveKey(
    secretKey: SecretKey(ikm),
    nonce: salt,
    info: utf8.encode(info),
  );
  return Uint8List.fromList(await key.extractBytes());
}

/// A code's MAC key and the proof a reader presents.
typedef LinkKeys = ({Uint8List key, Uint8List proof});

/// K_qr and proofQr.
Future<LinkKeys> qrLinkKeys(Uint8List secret, Uint8List linkId) async => (
  key: await _derive(secret, linkId, 'kapynotes link v1 qr'),
  proof: await _derive(secret, linkId, 'kapynotes link v1 proof qr'),
);

/// K_typed and proofTyped, with Argon2id off the UI isolate as the vault
/// runs it.
Future<LinkKeys> typedLinkKeys(
  Uint8List secret,
  String locator, {
  LinkKdf kdf = const LinkKdf(),
}) async {
  final salt = await typedSalt(locator);
  final memory = kdf.memory;
  final iterations = kdf.iterations;
  final parallelism = kdf.parallelism;
  final c = Uint8List.fromList(secret);
  final saltCopy = Uint8List.fromList(salt);
  final stretched = await Isolate.run(() async {
    final argon2 = Argon2id(
      memory: memory,
      iterations: iterations,
      parallelism: parallelism,
      hashLength: 32,
    );
    final key = await argon2.deriveKey(
      secretKey: SecretKey(c),
      nonce: saltCopy,
    );
    return Uint8List.fromList(await key.extractBytes());
  });
  try {
    return (
      key: await _derive(stretched, salt, 'kapynotes link v1 typed'),
      proof: await _derive(stretched, salt, 'kapynotes link v1 proof typed'),
    );
  } finally {
    stretched.fillRange(0, stretched.length, 0);
  }
}

/// T: the salt of a typed code.
Future<Uint8List> typedSalt(String locator) async {
  final hash = await Sha256().hash(
    utf8.encode('kapynotes link v1 typed $locator'),
  );
  return Uint8List.fromList(hash.bytes.sublist(0, 16));
}

/// What create and offer send for a proof.
Future<Uint8List> proofHash(Uint8List proof) async =>
    Uint8List.fromList((await Sha256().hash(proof)).bytes);

/// A locator, drawn by the showing device.
String drawLocator() => List.generate(
  4,
  (_) => _crockford[_random.nextInt(_crockford.length)],
).join();

Uint8List locatorBind(String locator) =>
    Uint8List.fromList(ascii.encode(locator));

void _frame(BytesBuilder out, List<int> bytes) {
  out.add((ByteData(4)..setUint32(0, bytes.length)).buffer.asUint8List());
  out.add(bytes);
}

/// The hello MAC's input. See the file's header.
Uint8List helloMacInput(Uint8List bind, LinkHello hello) {
  final out = BytesBuilder(copy: false);
  _frame(out, utf8.encode('kapynotes link v1 hello'));
  _frame(out, bind);
  _frame(out, hello.joinPublic);
  _frame(out, utf8.encode(hello.name));
  _frame(out, utf8.encode(hello.platform));
  _frame(out, utf8.encode(hello.appVersion));
  return out.toBytes();
}

/// The grant MAC's input. See the file's header.
Uint8List grantMacInput(Uint8List linkId, SealedToPublicKey sealed) {
  final out = BytesBuilder(copy: false);
  _frame(out, utf8.encode('kapynotes link v1 grant'));
  _frame(out, linkId);
  _frame(out, sealed.ephemeralPublic);
  _frame(out, sealed.nonce);
  _frame(out, sealed.wrapped);
  out.add((ByteData(4)..setUint32(0, sealed.version)).buffer.asUint8List());
  return out.toBytes();
}

Future<Uint8List> linkMac(Uint8List key, Uint8List input) async {
  final mac = await _hmac.calculateMac(input, secretKey: SecretKey(key));
  return Uint8List.fromList(mac.bytes);
}

/// In constant time over the MAC.
Future<bool> linkMacMatches(
  Uint8List key,
  Uint8List input,
  Uint8List mac,
) async {
  final expected = await linkMac(key, input);
  if (expected.length != mac.length) return false;
  var diff = 0;
  for (var i = 0; i < mac.length; i++) {
    diff |= expected[i] ^ mac[i];
  }
  return diff == 0;
}

// ---------------------------------------------------------------------------
// The grant
// ---------------------------------------------------------------------------

/// What the approving device sends, sealed to the new device.
class LinkGrant {
  LinkGrant({
    required this.masterKey,
    required this.generation,
    required this.accountEmail,
    required this.fromName,
    required this.fromPlatform,
    this.settings,
  });

  final Uint8List masterKey;
  final int generation;
  final String accountEmail;
  final String fromName;
  final String fromPlatform;
  final Map<String, Object?>? settings;

  /// The sealed grant must stay under WIRE.md's 12 KB, and base64 grows it
  /// by a third. Past this, the caret positions go first, then the settings.
  static const int maxPlain = 8000;

  Uint8List encode() {
    Uint8List bytes(Map<String, Object?>? settings) => Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'v': 1,
          'masterKey': b64u(masterKey),
          'generation': generation,
          'accountEmail': accountEmail,
          'fromName': fromName,
          'fromPlatform': fromPlatform,
          'settings': ?settings,
        }),
      ),
    );
    var plain = bytes(settings);
    if (plain.length > maxPlain && settings != null) {
      plain = bytes({...settings!}..remove('caret.v1'));
    }
    if (plain.length > maxPlain) plain = bytes(null);
    return plain;
  }

  static LinkGrant? decode(Uint8List plain) {
    final Object? raw;
    try {
      raw = jsonDecode(utf8.decode(plain));
    } on FormatException {
      return null;
    }
    if (raw is! Map || raw['v'] != 1) return null;
    final key = fromB64u(raw['masterKey'], 32);
    final generation = raw['generation'];
    final email = raw['accountEmail'];
    final name = raw['fromName'];
    final platform = raw['fromPlatform'];
    final settings = raw['settings'];
    if (key == null ||
        generation is! int ||
        generation < 1 ||
        email is! String ||
        name is! String ||
        name.length > 200 ||
        platform is! String ||
        platform.length > 32) {
      return null;
    }
    return LinkGrant(
      masterKey: key,
      generation: generation,
      accountEmail: email,
      fromName: name,
      fromPlatform: platform,
      settings: settings is Map<String, Object?> ? settings : null,
    );
  }

  void wipe() => masterKey.fillRange(0, masterKey.length, 0);
}

// ---------------------------------------------------------------------------
// What the account does for a link
// ---------------------------------------------------------------------------

/// The account's side of a link, so this file never reaches into it.
abstract class LinkHost {
  /// Signed in and unlocked: the only state that can approve.
  bool get ready;

  /// The session, while signed in.
  String? get token;

  /// This device's name, as hello, claim and offer send it.
  Future<String> deviceName();

  /// ios, android, macos, windows or linux.
  String get platform;
  Future<String> appVersion();

  /// The grant for a new device on [toPlatform]: the key this device holds,
  /// checked against the account's current key bundle. A failure is
  /// notReady, lockChanged (the key no longer opens the account), offline or
  /// other.
  Future<(LinkGrant?, LinkFailure?)> grant({
    required bool copySettings,
    required String toPlatform,
  });

  /// Signs in with a collected link, as an email sign-in does, once the
  /// master key has been proven against the account's key bundle. Reports
  /// each step as it starts, with the notes' progress while they come, and
  /// goes on reporting the notes after it returns until they're all here.
  /// Revokes [LinkCollected.token] itself on any failure.
  Future<LinkFailure?> adopt(
    LinkCollected collected,
    LinkGrant grant,
    void Function(LinkStep step, double? notes) report,
  );

  /// Ends a session this device was given but won't keep.
  Future<void> revoke(String token);
}

/// How long things take. Tests shorten them.
@immutable
class LinkTimings {
  const LinkTimings({
    this.unreachableAfter = const Duration(seconds: 20),
    this.retryAfter = const Duration(seconds: 2),
    this.codeLife = const Duration(minutes: 2),
    this.maxCodes = 5,
  });

  /// Waiting with nothing heard for this long reads as "Can't reach it yet".
  final Duration unreachableAfter;

  /// Before the one retry of a wait that got no answer, and between collect
  /// retries, growing.
  final Duration retryAfter;

  /// The most a code can show for, whatever the device's clock says.
  final Duration codeLife;

  /// Codes shown in a row before "This code ran out".
  final int maxCodes;
}

/// [Account.links].
class AccountLinks implements LinkFlows {
  AccountLinks({
    required this.api,
    required this.host,
    this.timings = const LinkTimings(),
    this.kdf = const LinkKdf(),
  });

  final LinkApi api;
  final LinkHost host;
  final LinkTimings timings;
  final LinkKdf kdf;

  @override
  JoiningLink joining() => _Joining(api, host, timings, kdf);

  @override
  ApprovingLink approving() {
    final link = _Approving(api, host, timings, kdf);
    if (!host.ready) link._fail(LinkFailure.notReady);
    return link;
  }
}

// ---------------------------------------------------------------------------
// The two sides
// ---------------------------------------------------------------------------

final Random _random = Random.secure();

/// Every linkId, S and C a device draws. Tests wrap it to see that each code
/// gets fresh ones; nothing else replaces it.
@visibleForTesting
Uint8List Function(int length) linkRandomBytes = (length) =>
    Uint8List.fromList(List<int>.generate(length, (_) => _random.nextInt(256)));

Uint8List _randomBytes(int length) => linkRandomBytes(length);

void _zero(Uint8List? bytes) => bytes?.fillRange(0, bytes.length, 0);

/// The other device as the view shows it, its name cleaned of control
/// characters and direction marks.
LinkPeer? _clean(LinkPeer? peer) => peer == null
    ? null
    : LinkPeer(name: cleanLinkName(peer.name), platform: peer.platform);

/// Everything both sides share: the view, the live link, its wait loop, its
/// timers and its secrets.
abstract class _Link extends ChangeNotifier
    implements ValueListenable<LinkView> {
  _Link(this._api, this._host, this._timings, this._kdf);

  final LinkApi _api;
  final LinkHost _host;
  final LinkTimings _timings;
  final LinkKdf _kdf;

  LinkPhase _phase = LinkPhase.idle;
  LinkCode? _code;
  LinkPeer? _peer;
  LinkFailure? _failure;
  Duration? _retryAfter;
  LinkStep? _step;
  List<LinkStep> _steps = const [];
  double? _notes;
  bool _unreachable = false;
  LinkVia? _via;
  LinkView _view = const LinkView();
  bool _disposed = false;

  /// Bumped by every new attempt and by cancel, so work still in flight for
  /// an older one stops at its next await.
  int _run = 0;
  bool _visible = true;

  /// A wait on the live link went unanswered at some point.
  bool _missed = false;
  int _codes = 0;

  /// The live link: its id, how this device speaks for it, and the last
  /// state heard.
  Uint8List? _linkId;
  LinkAuth? _auth;
  LinkState _since = LinkState.open;

  /// S and C of a code this device shows, and the MAC key in use.
  Uint8List? _s;
  Uint8List? _c;
  Uint8List? _key;

  Timer? _expiry;
  Timer? _quiet;

  @override
  LinkView get value => _view;

  void _emit() {
    if (_disposed) return;
    _view = LinkView(
      phase: _phase,
      code: _code,
      peer: _peer,
      failure: _failure,
      retryAfter: _retryAfter,
      step: _step,
      steps: _steps,
      notesProgress: _notes,
      unreachable: _unreachable,
      via: _via,
    );
    notifyListeners();
  }

  void _to(LinkPhase phase) {
    _phase = phase;
    _emit();
  }

  set visible(bool value) => _visible = value;

  bool get _live => switch (_phase) {
    LinkPhase.working ||
    LinkPhase.showing ||
    LinkPhase.claimed ||
    LinkPhase.asking ||
    LinkPhase.sent => true,
    _ => false,
  };

  /// Starts a new attempt: anything live before it is voided. A refresh
  /// keeps the old code on screen until the new one is ready.
  int _begin({bool refresh = false}) {
    _voidLive(LinkVoidReason.cancelled);
    _stopTimers();
    _wipe();
    _linkId = null;
    _auth = null;
    _since = LinkState.open;
    _peer = null;
    _via = null;
    _failure = null;
    _retryAfter = null;
    _step = null;
    _steps = const [];
    _notes = null;
    _unreachable = false;
    _missed = false;
    if (!refresh) {
      _code = null;
      _phase = LinkPhase.working;
      _emit();
    }
    return ++_run;
  }

  void _voidLive(LinkVoidReason reason) {
    final linkId = _linkId;
    final auth = _auth;
    if (linkId == null || auth == null || !_live) return;
    unawaited(
      _api
          .voidLink(linkId: linkId, reason: reason, auth: auth)
          .catchError((Object _) {}),
    );
  }

  void _stopTimers() {
    _expiry?.cancel();
    _expiry = null;
    _quiet?.cancel();
    _quiet = null;
  }

  @mustCallSuper
  void _wipe() {
    _zero(_s);
    _zero(_c);
    _zero(_key);
    _s = null;
    _c = null;
    _key = null;
  }

  void _fail(LinkFailure failure, {Duration? retryAfter}) {
    ++_run;
    _stopTimers();
    _wipe();
    _failure = failure;
    _retryAfter = retryAfter;
    _unreachable = false;
    _to(LinkPhase.failed);
  }

  /// Fails with what the server said, voiding first where this device is the
  /// one that knows something went wrong.
  void _failWith(LinkApiException error, {LinkFailure? instead}) =>
      _fail(instead ?? error.failure, retryAfter: error.retryAfter);

  void _voidAndFail(LinkVoidReason reason, LinkFailure failure) {
    _voidLive(reason);
    _fail(failure);
  }

  /// A code's local end: the server's, but never later than [codeLife] from
  /// now, so a device whose clock is behind doesn't show a stale code.
  LinkCode _newCode(String url, String typed, DateTime serverExpiry) {
    final now = DateTime.now();
    var left = serverExpiry.difference(now.toUtc());
    if (left > _timings.codeLife || left.isNegative) left = _timings.codeLife;
    return LinkCode(
      url: url,
      typed: typed,
      issuedAt: now,
      expiresAt: now.add(left),
    );
  }

  void _expireAt(int run, LinkCode code) {
    _expiry?.cancel();
    _expiry = Timer(code.expiresAt.difference(DateTime.now()), () {
      if (run == _run) _codeRanOut();
    });
  }

  /// The shown code's time is up: show the next, unless the screen is hidden
  /// or five came and went.
  void _codeRanOut() {
    if (_phase != LinkPhase.showing) return;
    if (!_visible || _codes >= _timings.maxCodes) {
      _fail(LinkFailure.ranOut);
    } else {
      unawaited(_showNext(refresh: true));
    }
  }

  Future<void> _showNext({bool refresh = false});

  /// Waiting on the other device: after [LinkTimings.unreachableAfter] with
  /// nothing heard, say it can't be reached yet.
  void _listenQuiet(int run) {
    _quiet?.cancel();
    _quiet = Timer(_timings.unreachableAfter, () {
      if (run != _run) return;
      _unreachable = true;
      _emit();
    });
  }

  /// Long-polls the live link until a state ends it or a newer attempt
  /// takes over. A wait that got no answer is tried once more after
  /// [LinkTimings.retryAfter]; a second miss fails the link as offline (or
  /// other, for a server error), so a dead server doesn't leave a code on
  /// screen that nothing can read.
  Future<void> _watch(int run) async {
    var misses = 0;
    while (run == _run) {
      final linkId = _linkId;
      final auth = _auth;
      if (linkId == null || auth == null) return;
      LinkWaited got;
      try {
        got = await _api.wait(linkId: linkId, since: _since, auth: auth);
        misses = 0;
      } on LinkApiException catch (error) {
        if (run != _run) return;
        if (error.unanswered || (error.status ?? 0) >= 500) {
          _missed = true;
          if (++misses > 1) {
            _failWith(error);
            return;
          }
          await Future<void>.delayed(_timings.retryAfter);
          continue;
        }
        got = switch (error.code) {
          'expired' => const LinkWaited(
            state: LinkState.expired,
            expiresAt: null,
          ),
          'voided' => LinkWaited(
            state: LinkState.voided,
            expiresAt: null,
            reason: error.reason,
          ),
          'declined' => const LinkWaited(
            state: LinkState.declined,
            expiresAt: null,
          ),
          _ => const LinkWaited(state: LinkState.voided, expiresAt: null),
        };
      }
      if (run != _run) return;
      if (got.state == _since) continue;
      _since = got.state;
      if (_unreachable) {
        _unreachable = false;
        _emit();
      }
      _quiet?.cancel();
      if (!await _onState(run, got)) return;
    }
  }

  /// One change of state. False once the link is over for this device.
  Future<bool> _onState(int run, LinkWaited got);

  Future<void> cancel() async {
    if (_phase == LinkPhase.progressing) return;
    _voidLive(LinkVoidReason.cancelled);
    ++_run;
    _stopTimers();
    _wipe();
    _linkId = null;
    _auth = null;
    _code = null;
    _peer = null;
    _via = null;
    _failure = null;
    _retryAfter = null;
    _unreachable = false;
    _to(LinkPhase.idle);
  }

  @override
  void dispose() {
    if (_phase != LinkPhase.progressing) {
      _voidLive(LinkVoidReason.cancelled);
      ++_run;
    }
    _stopTimers();
    _wipe();
    _disposed = true;
    super.dispose();
  }
}

/// The new, signed-out device.
class _Joining extends _Link implements JoiningLink {
  _Joining(super.api, super.host, super.timings, super.kdf);

  /// J: X25519, made for each attempt.
  Uint8List? _jPrivate;
  Uint8List? _jPublic;

  /// The second MAC key of a code this device shows: it accepts a grant
  /// under either, since it can't know which way the code was read.
  Uint8List? _keyTyped;

  @override
  void _wipe() {
    super._wipe();
    _zero(_jPrivate);
    _zero(_keyTyped);
    _jPrivate = null;
    _jPublic = null;
    _keyTyped = null;
  }

  Future<LinkHello> _hello() async {
    final pair = await X25519().newKeyPair();
    _jPrivate = Uint8List.fromList(await pair.extractPrivateKeyBytes());
    _jPublic = Uint8List.fromList((await pair.extractPublicKey()).bytes);
    final name = cleanLinkName(await _host.deviceName());
    final version = (await _host.appVersion()).trim();
    return LinkHello(
      joinPublic: _jPublic!,
      name: name.isEmpty
          ? 'New device'
          : name.length > 80
          ? name.substring(0, 80)
          : name,
      platform: _host.platform,
      appVersion: version.isEmpty
          ? 'unknown'
          : version.length > 32
          ? version.substring(0, 32)
          : version,
    );
  }

  @override
  Future<void> show() async {
    _codes = 0;
    await _showNext();
  }

  @override
  Future<void> _showNext({bool refresh = false}) async {
    final run = _begin(refresh: refresh);
    try {
      for (var attempt = 0; ; attempt++) {
        final linkId = _randomBytes(16);
        final s = _randomBytes(32);
        final c = _randomBytes(5);
        final locator = drawLocator();
        final hello = await _hello();
        final qr = await qrLinkKeys(s, linkId);
        final typed = await typedLinkKeys(c, locator, kdf: _kdf);
        final macQr = await linkMac(qr.key, helloMacInput(linkId, hello));
        final macTyped = await linkMac(typed.key, helloMacInput(linkId, hello));
        final proofQr = await proofHash(qr.proof);
        final proofTyped = await proofHash(typed.proof);
        _zero(qr.proof);
        _zero(typed.proof);
        if (run != _run) return;
        final LinkCreated created;
        try {
          created = await _api.create(
            linkId: linkId,
            locator: locator,
            hello: hello,
            macQr: macQr,
            macTyped: macTyped,
            proofQr: proofQr,
            proofTyped: proofTyped,
          );
        } on LinkApiException catch (error) {
          if (error.code == 'taken' && attempt < 4) continue;
          rethrow;
        }
        if (run != _run) return;
        _linkId = linkId;
        _auth = PollAuth(created.pollToken!);
        _since = LinkState.open;
        _s = s;
        _c = c;
        _key = qr.key;
        _keyTyped = typed.key;
        _codes++;
        _code = _newCode(
          linkCodeUrl(linkId, s),
          formatTypedLinkCode(locator, c),
          created.expiresAt,
        );
        _to(LinkPhase.showing);
        _expireAt(run, _code!);
        unawaited(_watch(run));
        return;
      }
    } on LinkApiException catch (error) {
      if (run == _run) _failWith(error);
    }
  }

  @override
  Future<bool> readScanned(String text) async {
    final read = parseLinkCodeUrl(text);
    if (read == null) return false;
    final run = _begin();
    try {
      final hello = await _hello();
      final qr = await qrLinkKeys(read.secret, read.linkId);
      final mac = await linkMac(qr.key, helloMacInput(read.linkId, hello));
      if (run != _run) return true;
      final joined = await _api.join(
        linkId: read.linkId,
        hello: hello,
        mac: mac,
        via: LinkReadBy.qr,
        proof: qr.proof,
      );
      _joined(run, read.linkId, qr.key, joined, LinkVia.scanned);
    } on LinkApiException catch (error) {
      if (run != _run) return true;
      // A square code the server doesn't know, or whose proof doesn't
      // check, has gone as far as this device can tell.
      _failWith(
        error,
        instead: error.code == 'not_found' ? LinkFailure.ranOut : null,
      );
    } finally {
      _zero(read.secret);
    }
    return true;
  }

  @override
  Future<void> readTyped(String typed) async {
    final code = parseTypedLinkCode(typed);
    final run = _begin();
    if (code == null) return _fail(LinkFailure.wrongCode);
    try {
      final hello = await _hello();
      final keys = await typedLinkKeys(code.secret, code.locator, kdf: _kdf);
      // linkId isn't known until the server answers, so the locator binds.
      final mac = await linkMac(
        keys.key,
        helloMacInput(locatorBind(code.locator), hello),
      );
      if (run != _run) return;
      final joined = await _api.join(
        locator: code.locator,
        hello: hello,
        mac: mac,
        via: LinkReadBy.typed,
        proof: keys.proof,
      );
      _joined(run, joined.linkId!, keys.key, joined, LinkVia.typed);
    } on LinkApiException catch (error) {
      if (run == _run) _failWith(error);
    } finally {
      _zero(code.secret);
    }
  }

  void _joined(
    int run,
    Uint8List linkId,
    Uint8List key,
    LinkJoined joined,
    LinkVia via,
  ) {
    if (run != _run) return;
    _linkId = linkId;
    _auth = PollAuth(joined.pollToken);
    _since = LinkState.claimed;
    _key = key;
    _peer = _clean(joined.peer);
    _via = via;
    _to(LinkPhase.claimed);
    _listenQuiet(run);
    unawaited(_watch(run));
  }

  @override
  Future<bool> _onState(int run, LinkWaited got) async {
    switch (got.state) {
      case LinkState.open:
        return true;
      case LinkState.claimed:
        _expiry?.cancel();
        _peer = _clean(got.peer) ?? _peer;
        _to(LinkPhase.claimed);
        _listenQuiet(run);
        return true;
      case LinkState.approved:
        await _collect(run);
        return false;
      case LinkState.expired:
        if (_phase == LinkPhase.showing) {
          _codeRanOut();
        } else {
          // Out of touch meanwhile, it may have missed a yes it never
          // collected: "This link ran out". In touch throughout, the other
          // device never answered.
          _fail(_missed ? LinkFailure.notCollected : LinkFailure.noAnswer);
        }
        return false;
      case LinkState.declined:
        _fail(LinkFailure.declined);
        return false;
      case LinkState.voided:
        // The signed-in device backing out of its own prompt is a no.
        _fail(
          got.reason == LinkVoidReason.cancelled
              ? LinkFailure.declined
              : failureFor(got.reason),
        );
        return false;
      case LinkState.done:
        _fail(LinkFailure.other);
        return false;
    }
  }

  Future<void> _collect(int run) async {
    _stopTimers();
    _unreachable = false;
    _steps = const [LinkStep.signingIn, LinkStep.unlocking, LinkStep.notes];
    _step = LinkStep.signingIn;
    _to(LinkPhase.progressing);

    LinkCollected? got;
    for (var misses = 0; got == null; misses++) {
      try {
        got = await _api.collect(
          linkId: _linkId!,
          pollToken: (_auth! as PollAuth).pollToken,
        );
      } on LinkApiException catch (error) {
        if (run != _run) return;
        if (error.unanswered && misses < 5) {
          await Future<void>.delayed(_timings.retryAfter * (misses + 1));
          continue;
        }
        return _failWith(
          error,
          instead: error.code == 'expired' ? LinkFailure.notCollected : null,
        );
      }
    }

    final grant = await _open(got);
    if (grant == null) {
      _wipe();
      await _host.revoke(got.token);
      return _fail(LinkFailure.didntMatch);
    }
    // Nothing in the code is needed again.
    _wipe();
    if (grant.settings != null) {
      _steps = [..._steps, LinkStep.settings];
      _emit();
    }
    final failure = await _host.adopt(got, grant, (step, notes) {
      if (run != _run) return;
      if (_phase == LinkPhase.progressing) {
        _step = step;
        _notes = notes;
        _emit();
      } else if (_phase == LinkPhase.done && step == LinkStep.notes) {
        // All set, with the notes still arriving.
        _notes = notes;
        _emit();
      }
    });
    grant.wipe();
    if (failure != null) return _fail(failure);
    _step = null;
    _to(LinkPhase.done);
  }

  /// macGrant first, then the seal, then the plain grant's own sense.
  Future<LinkGrant?> _open(LinkCollected got) async {
    final input = grantMacInput(_linkId!, got.sealed);
    var matches = false;
    for (final key in [_key, _keyTyped]) {
      if (key != null && await linkMacMatches(key, input, got.macGrant)) {
        matches = true;
      }
    }
    if (!matches) return null;
    final plain = await openSealedPayload(got.sealed, _jPrivate!, _jPublic!);
    if (plain == null) return null;
    final grant = LinkGrant.decode(plain);
    _zero(plain);
    if (grant == null) return null;
    if (grant.accountEmail.trim().toLowerCase() !=
        got.user.email.trim().toLowerCase()) {
      grant.wipe();
      return null;
    }
    return grant;
  }
}

/// The signed-in, ready device.
class _Approving extends _Link implements ApprovingLink {
  _Approving(super.api, super.host, super.timings, super.kdf);

  /// The new device, once its MAC checked.
  LinkHello? _hello;

  /// The locator of a code this device shows.
  String? _locator;

  /// The typed code's key of a code this device shows; [_key] holds K_qr.
  Uint8List? _keyTyped;

  String? _ready() => _host.ready ? _host.token : null;

  @override
  void _wipe() {
    super._wipe();
    _zero(_keyTyped);
    _keyTyped = null;
  }

  Future<String> _name() async {
    final name = cleanLinkName(await _host.deviceName());
    return name.isEmpty
        ? 'Signed-in device'
        : name.length > 80
        ? name.substring(0, 80)
        : name;
  }

  @override
  Future<void> offer() async {
    _codes = 0;
    await _showNext();
  }

  @override
  Future<void> _showNext({bool refresh = false}) async {
    final run = _begin(refresh: refresh);
    final token = _ready();
    if (token == null) return _fail(LinkFailure.notReady);
    try {
      final name = await _name();
      for (var attempt = 0; ; attempt++) {
        final linkId = _randomBytes(16);
        final s = _randomBytes(32);
        final c = _randomBytes(5);
        final locator = drawLocator();
        final qr = await qrLinkKeys(s, linkId);
        final typed = await typedLinkKeys(c, locator, kdf: _kdf);
        final proofQr = await proofHash(qr.proof);
        final proofTyped = await proofHash(typed.proof);
        _zero(qr.proof);
        _zero(typed.proof);
        if (run != _run) return;
        final LinkCreated created;
        try {
          created = await _api.offer(
            token: token,
            linkId: linkId,
            locator: locator,
            name: name,
            proofQr: proofQr,
            proofTyped: proofTyped,
          );
        } on LinkApiException catch (error) {
          if (error.code == 'taken' && attempt < 4) continue;
          rethrow;
        }
        if (run != _run) return;
        _linkId = linkId;
        _auth = SessionAuth(token);
        _since = LinkState.open;
        _s = s;
        _c = c;
        _key = qr.key;
        _keyTyped = typed.key;
        _locator = locator;
        _codes++;
        _code = _newCode(
          linkCodeUrl(linkId, s),
          formatTypedLinkCode(locator, c),
          created.expiresAt,
        );
        _to(LinkPhase.showing);
        _expireAt(run, _code!);
        unawaited(_watch(run));
        return;
      }
    } on LinkApiException catch (error) {
      if (run == _run) _failWith(error);
    }
  }

  @override
  Future<bool> readScanned(String text) async {
    final read = parseLinkCodeUrl(text);
    if (read == null) return false;
    final run = _begin();
    final token = _ready();
    if (token == null) {
      _fail(LinkFailure.notReady);
      return true;
    }
    try {
      final qr = await qrLinkKeys(read.secret, read.linkId);
      final claimed = await _api.claim(
        token: token,
        linkId: read.linkId,
        name: await _name(),
        proof: qr.proof,
      );
      if (run != _run) return true;
      _claimed(token, claimed, LinkVia.scanned);
      await _check(run, qr.key, claimed.linkId, claimed.hello, claimed.macQr);
    } on LinkApiException catch (error) {
      if (run != _run) return true;
      _failWith(
        error,
        instead: error.code == 'not_found' ? LinkFailure.ranOut : null,
      );
    } finally {
      _zero(read.secret);
    }
    return true;
  }

  @override
  Future<void> readTyped(String typed) async {
    final code = parseTypedLinkCode(typed);
    final run = _begin();
    if (code == null) return _fail(LinkFailure.wrongCode);
    final token = _ready();
    if (token == null) return _fail(LinkFailure.notReady);
    try {
      final keys = await typedLinkKeys(code.secret, code.locator, kdf: _kdf);
      if (run != _run) return;
      final claimed = await _api.claim(
        token: token,
        locator: code.locator,
        name: await _name(),
        proof: keys.proof,
      );
      if (run != _run) return;
      _claimed(token, claimed, LinkVia.typed);
      await _check(
        run,
        keys.key,
        claimed.linkId,
        claimed.hello,
        claimed.macTyped,
      );
    } on LinkApiException catch (error) {
      if (run == _run) _failWith(error);
    } finally {
      _zero(code.secret);
    }
  }

  void _claimed(String token, LinkClaimed claimed, LinkVia via) {
    _linkId = claimed.linkId;
    _auth = SessionAuth(token);
    _since = LinkState.claimed;
    _peer = _clean(claimed.peer);
    _via = via;
  }

  /// The hello's MAC under the code's key; on a match, ask.
  Future<void> _check(
    int run,
    Uint8List key,
    Uint8List bind,
    LinkHello hello,
    Uint8List mac,
  ) async {
    final matches = await linkMacMatches(key, helloMacInput(bind, hello), mac);
    if (run != _run) return;
    if (!matches) {
      _zero(key);
      return _voidAndFail(LinkVoidReason.mismatch, LinkFailure.didntMatch);
    }
    _key = key;
    _hello = hello;
    _to(LinkPhase.asking);
    unawaited(_watch(run));
  }

  @override
  Future<bool> _onState(int run, LinkWaited got) async {
    switch (got.state) {
      case LinkState.open:
      case LinkState.approved:
        return true;
      case LinkState.claimed:
        // A new device read this device's own code.
        _expiry?.cancel();
        _peer = _clean(got.peer) ?? _peer;
        final hello = got.hello;
        final mac = got.mac;
        final via = got.via;
        final linkId = _linkId!;
        if (hello == null || mac == null || via == null) {
          _voidAndFail(LinkVoidReason.mismatch, LinkFailure.didntMatch);
          return false;
        }
        final scanned = via == LinkReadBy.qr;
        final key = scanned ? _key! : _keyTyped!;
        final bind = scanned ? linkId : locatorBind(_locator!);
        final matches = await linkMacMatches(
          key,
          helloMacInput(bind, hello),
          mac,
        );
        if (run != _run) return false;
        if (!matches) {
          _voidAndFail(LinkVoidReason.mismatch, LinkFailure.didntMatch);
          return false;
        }
        // Keep only the key the new device used; the code is done with.
        _key = Uint8List.fromList(key);
        _hello = hello;
        _via = scanned ? LinkVia.theyScanned : LinkVia.theyTyped;
        _zero(_s);
        _zero(_c);
        _zero(_keyTyped);
        _s = null;
        _c = null;
        _keyTyped = null;
        _to(LinkPhase.asking);
        return true;
      case LinkState.done:
        _stopTimers();
        _wipe();
        _to(LinkPhase.done);
        return false;
      case LinkState.expired:
        switch (_phase) {
          case LinkPhase.showing:
            _codeRanOut();
          case LinkPhase.sent:
            _fail(LinkFailure.notCollected);
          default:
            // The prompt closes by itself.
            _fail(LinkFailure.noAnswer);
        }
        return false;
      case LinkState.declined:
        return false;
      case LinkState.voided:
        _fail(failureFor(got.reason));
        return false;
    }
  }

  @override
  Future<void> approve({required bool copySettings}) async {
    if (_phase != LinkPhase.asking) return;
    final run = _run;
    final hello = _hello!;
    final linkId = _linkId!;
    final token = _ready();
    if (token == null) {
      return _voidAndFail(LinkVoidReason.cancelled, LinkFailure.notReady);
    }
    _to(LinkPhase.working);
    final (grant, failure) = await _host.grant(
      copySettings: copySettings,
      toPlatform: hello.platform,
    );
    if (run != _run) {
      grant?.wipe();
      return;
    }
    if (grant == null) {
      return switch (failure) {
        LinkFailure.lockChanged => _voidAndFail(
          LinkVoidReason.lockChanged,
          LinkFailure.notReady,
        ),
        LinkFailure.offline => _fail(LinkFailure.offline),
        _ => _voidAndFail(
          LinkVoidReason.cancelled,
          failure ?? LinkFailure.other,
        ),
      };
    }
    final plain = grant.encode();
    grant.wipe();
    final sealed = await sealToPublicKey(plain, hello.joinPublic);
    _zero(plain);
    final macGrant = await linkMac(_key!, grantMacInput(linkId, sealed));
    if (run != _run) return;
    try {
      await _api.approve(
        token: token,
        linkId: linkId,
        sealed: sealed,
        macGrant: macGrant,
      );
    } on LinkApiException catch (error) {
      if (run != _run) return;
      return _failWith(
        error,
        instead: error.code == 'expired' ? LinkFailure.noAnswer : null,
      );
    }
    if (run != _run) return;
    _wipe();
    if (_phase == LinkPhase.working) _to(LinkPhase.sent);
  }

  @override
  Future<void> decline() async {
    if (_phase != LinkPhase.asking) return;
    final linkId = _linkId!;
    final token = _host.token;
    ++_run;
    if (token != null) {
      try {
        await _api.decline(token: token, linkId: linkId);
      } on LinkApiException {
        // Nothing moves without a yes, whether or not this arrived.
      }
    }
    _linkId = null;
    _fail(LinkFailure.declined);
  }
}
