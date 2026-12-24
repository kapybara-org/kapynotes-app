import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

import '../core/platform.dart';

import 'auth_api.dart';
import 'key_wrap.dart';
import 'link_flow.dart';

/// The HTTP side of linking a device: `/link`, as WIRE.md pins it.
///
/// Every route answers JSON, carries `"v": 1`, and moves bytes as base64url
/// without padding. The server only stores and hands on what the devices
/// send: it never sees the secret in a code, and never checks a MAC.

/// Where a link stands on the server.
enum LinkState { open, claimed, approved, done, declined, voided, expired }

/// Why the server voided a link.
enum LinkVoidReason { cancelled, mismatch, secondClaim, lockChanged }

LinkVoidReason? _reason(Object? raw) => switch (raw) {
  'cancelled' => LinkVoidReason.cancelled,
  'mismatch' => LinkVoidReason.mismatch,
  'second_claim' => LinkVoidReason.secondClaim,
  'lock_changed' => LinkVoidReason.lockChanged,
  _ => null,
};

String _reasonName(LinkVoidReason reason) => switch (reason) {
  LinkVoidReason.cancelled => 'cancelled',
  LinkVoidReason.mismatch => 'mismatch',
  LinkVoidReason.secondClaim => 'second_claim',
  LinkVoidReason.lockChanged => 'lock_changed',
};

/// How the reading device read the code, as the wire names it.
enum LinkReadBy { qr, typed }

final RegExp _unsafeInName = RegExp(
  r'[\p{Cc}\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]',
  unicode: true,
);

/// A device name without control characters or direction marks, which the
/// server refuses in a name sent and which could reorder a name shown.
String cleanLinkName(String name) => name.replaceAll(_unsafeInName, '').trim();

/// Text another device chose, as words show it: cleaned, and set in a
/// first-strong isolate so it reads in its own direction without moving the
/// words around it. Empty when nothing is left of it.
String shownDeviceText(String text) => switch (cleanLinkName(text)) {
  '' => '',
  final clean => '\u2068$clean\u2069',
};

/// base64url with the padding dropped, as every byte field on the wire is.
String b64u(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

/// Null unless [text] is base64url for exactly [length] bytes.
Uint8List? fromB64u(Object? text, int length) {
  if (text is! String || !RegExp(r'^[A-Za-z0-9_-]*$').hasMatch(text)) {
    return null;
  }
  try {
    final bytes = base64Url.decode(base64Url.normalize(text));
    return bytes.length == length ? bytes : null;
  } on FormatException {
    return null;
  }
}

DateTime? _time(Object? raw) =>
    raw is String ? DateTime.tryParse(raw)?.toUtc() : null;

/// The joining device as it introduces itself.
class LinkHello {
  const LinkHello({
    required this.joinPublic,
    required this.name,
    required this.platform,
    required this.appVersion,
  });

  /// X25519, 32 bytes: the grant is sealed to it.
  final Uint8List joinPublic;
  final String name;

  /// ios, android, macos, windows or linux.
  final String platform;
  final String appVersion;

  static const platforms = {'ios', 'android', 'macos', 'windows', 'linux'};

  bool get isComputer =>
      platform == 'macos' || platform == 'windows' || platform == 'linux';

  Map<String, Object?> toJson() => {
    'joinPublic': b64u(joinPublic),
    'name': name,
    'platform': platform,
    'appVersion': appVersion,
  };

  static LinkHello? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final key = fromB64u(raw['joinPublic'], 32);
    final name = raw['name'];
    final platform = raw['platform'];
    final version = raw['appVersion'];
    if (key == null ||
        name is! String ||
        name.isEmpty ||
        name.length > 80 ||
        !platforms.contains(platform) ||
        version is! String ||
        version.length > 32) {
      return null;
    }
    return LinkHello(
      joinPublic: key,
      name: name,
      platform: platform as String,
      appVersion: version,
    );
  }
}

LinkPeer? _peer(Object? raw) {
  if (raw is! Map) return null;
  final name = raw['name'];
  final platform = raw['platform'];
  if (name is! String || platform is! String) return null;
  return LinkPeer(name: name, platform: platform);
}

/// A code made: the locator for the typed code, and (joining device only)
/// the token its waits and its collect go with.
class LinkCreated {
  const LinkCreated({
    required this.locator,
    required this.expiresAt,
    this.pollToken,
  });
  final String locator;
  final DateTime expiresAt;
  final String? pollToken;
}

/// A joining device's code, read by the signed-in device.
class LinkClaimed {
  const LinkClaimed({
    required this.linkId,
    required this.hello,
    required this.peer,
    required this.macQr,
    required this.macTyped,
    required this.expiresAt,
  });
  final Uint8List linkId;
  final LinkHello hello;
  final LinkPeer peer;
  final Uint8List macQr;
  final Uint8List macTyped;
  final DateTime expiresAt;
}

/// A signed-in device's code, read by the joining device.
class LinkJoined {
  const LinkJoined({
    required this.pollToken,
    required this.peer,
    required this.expiresAt,
    this.linkId,
  });
  final String pollToken;
  final LinkPeer peer;
  final DateTime expiresAt;

  /// Only when joined by the typed code's locator.
  final Uint8List? linkId;
}

/// What a wait came back with.
class LinkWaited {
  const LinkWaited({
    required this.state,
    required this.expiresAt,
    this.peer,
    this.hello,
    this.mac,
    this.via,
    this.reason,
  });
  final LinkState state;
  final DateTime? expiresAt;
  final LinkPeer? peer;
  final LinkHello? hello;
  final Uint8List? mac;
  final LinkReadBy? via;
  final LinkVoidReason? reason;
}

/// The approved grant, with the session the server made for this device.
class LinkCollected {
  const LinkCollected({
    required this.token,
    required this.user,
    required this.sealed,
    required this.macGrant,
  });
  final String token;
  final AccountUser user;
  final SealedToPublicKey sealed;
  final Uint8List macGrant;
}

/// A link call that didn't go through: the server's code, and the failure a
/// screen shows for it where nothing more specific applies.
class LinkApiException implements Exception {
  const LinkApiException(
    this.failure, {
    this.code,
    this.status,
    this.retryAfter,
    this.reason,
  });

  final LinkFailure failure;

  /// The server's `error`; null when it never answered.
  final String? code;
  final int? status;
  final Duration? retryAfter;
  final LinkVoidReason? reason;

  /// The server never answered: no network, or no answer in time.
  bool get unanswered => code == null && status == null;

  @override
  String toString() => 'LinkApiException($failure, $code, $status)';
}

/// The failure a void reason shows as.
LinkFailure failureFor(LinkVoidReason? reason) => switch (reason) {
  LinkVoidReason.secondClaim => LinkFailure.twoDevices,
  LinkVoidReason.mismatch => LinkFailure.didntMatch,
  LinkVoidReason.lockChanged => LinkFailure.lockChanged,
  LinkVoidReason.cancelled || null => LinkFailure.other,
};

/// Who is asking: a joining device by its poll token, a signed-in one by its
/// session.
sealed class LinkAuth {
  const LinkAuth();
}

class PollAuth extends LinkAuth {
  const PollAuth(this.pollToken);
  final String pollToken;
}

class SessionAuth extends LinkAuth {
  const SessionAuth(this.token);
  final String token;
}

/// Fakeable, as [AuthApi] and the sync API are. Every method throws
/// [LinkApiException] for anything but a 2xx.
abstract class LinkApi {
  /// 1: a joining device shows a code. [locator] is drawn by the device;
  /// [proofQr] and [proofTyped] are the SHA-256 of the two proofs a reader
  /// must present.
  Future<LinkCreated> create({
    required Uint8List linkId,
    required String locator,
    required LinkHello hello,
    required Uint8List macQr,
    required Uint8List macTyped,
    required Uint8List proofQr,
    required Uint8List proofTyped,
  });

  /// 2: a ready device shows a code, bound to its account and session.
  Future<LinkCreated> offer({
    required String token,
    required Uint8List linkId,
    required String locator,
    required String name,
    required Uint8List proofQr,
    required Uint8List proofTyped,
  });

  /// 3 and 4: a ready device read a joining device's code, by its id (the
  /// square code) or its locator (the typed code).
  Future<LinkClaimed> claim({
    required String token,
    Uint8List? linkId,
    String? locator,
    required String name,
    required Uint8List proof,
  });

  /// 5 and 6: a joining device read a ready device's code.
  Future<LinkJoined> join({
    Uint8List? linkId,
    String? locator,
    required LinkHello hello,
    required Uint8List mac,
    required LinkReadBy via,
    required Uint8List proof,
  });

  /// 7: returns at once when the state isn't [since], otherwise holds up to
  /// 25 s and returns the state then.
  Future<LinkWaited> wait({
    required Uint8List linkId,
    required LinkState since,
    required LinkAuth auth,
  });

  /// 8.
  Future<DateTime?> approve({
    required String token,
    required Uint8List linkId,
    required SealedToPublicKey sealed,
    required Uint8List macGrant,
  });

  /// 9.
  Future<void> decline({required String token, required Uint8List linkId});

  /// 10. [reason] is never second_claim: only the server voids for that.
  Future<void> voidLink({
    required Uint8List linkId,
    required LinkVoidReason reason,
    required LinkAuth auth,
  });

  /// 11: once, and only after the approval.
  Future<LinkCollected> collect({
    required Uint8List linkId,
    required String pollToken,
  });
}

/// "KapyNotes/1.36.0 (iPhone; ios)": the server names the other device's
/// platform from this, and a linked session keeps it as its user agent.
Future<String> linkUserAgent() async {
  var version = '';
  try {
    version = (await PackageInfo.fromPlatform()).version;
  } catch (_) {}
  var device = AppPlatform.isIOS
      ? 'iPhone'
      : AppPlatform.isAndroid
      ? 'Android'
      : AppPlatform.isMacOS
      ? 'Macintosh'
      : AppPlatform.isWindows
      ? 'Windows'
      : 'Linux';
  if (AppPlatform.isIOS) {
    try {
      final model = (await DeviceInfoPlugin().iosInfo).model;
      if (model.toLowerCase().contains('ipad')) device = 'iPad';
    } catch (_) {}
  }
  return 'KapyNotes/${version.isEmpty ? '0' : version} '
      '($device; ${Platform.operatingSystem})';
}

class HttpLinkApi implements LinkApi {
  HttpLinkApi({
    required Uri baseUrl,
    http.Client? client,
    Future<String> Function()? userAgent,
    this.timeout = const Duration(seconds: 30),
    this.waitTimeout = const Duration(seconds: 35),
  }) : _baseUrl = baseUrl,
       _client = client ?? http.Client(),
       _userAgent = userAgent;

  final Uri _baseUrl;
  final http.Client _client;
  final Future<String> Function()? _userAgent;
  Future<String>? _agent;
  final Duration timeout;

  /// Above the server's 25 s hold, so a wait that ran its course is never
  /// mistaken for one that got no answer.
  final Duration waitTimeout;

  Uri _url(String path, [Map<String, String>? query]) {
    final url = _baseUrl.resolve('link${path == '/' ? '' : path}');
    return query == null ? url : url.replace(queryParameters: query);
  }

  Map<String, String> _headers(LinkAuth? auth) => {
    'content-type': 'application/json',
    'accept': 'application/json',
    if (auth case SessionAuth(:final token)) 'authorization': 'Bearer $token',
    if (auth case PollAuth(:final pollToken)) 'x-link-poll': pollToken,
  };

  Future<Map<String, Object?>> _send(
    String method,
    String path, {
    LinkAuth? auth,
    Map<String, Object?>? body,
    Map<String, String>? query,
    Duration? within,
  }) async {
    final http.Response response;
    try {
      final request = http.Request(method, _url(path, query))
        ..headers.addAll(_headers(auth));
      if (_userAgent case final agent?) {
        request.headers['user-agent'] = await (_agent ??= agent());
      }
      if (body != null) request.body = jsonEncode({'v': 1, ...body});
      response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(within ?? timeout);
    } on TimeoutException {
      throw const LinkApiException(LinkFailure.offline);
    } on SocketException {
      throw const LinkApiException(LinkFailure.offline);
    } on http.ClientException {
      throw const LinkApiException(LinkFailure.offline);
    } on HandshakeException {
      throw const LinkApiException(LinkFailure.offline);
    }

    Map<String, Object?> decoded = const {};
    if (response.bodyBytes.isNotEmpty) {
      try {
        final json = jsonDecode(utf8.decode(response.bodyBytes));
        if (json is Map<String, Object?>) decoded = json;
      } on FormatException {
        // Read by status below.
      }
    }
    final status = response.statusCode;
    if (status >= 200 && status < 300) return decoded;
    throw _error(status, decoded);
  }

  static LinkApiException _error(int status, Map<String, Object?> body) {
    final code = body['error'] is String ? body['error'] as String : null;
    final after = body['retryAfter'];
    final reason = _reason(body['reason']);
    final failure = switch (code) {
      'not_found' => LinkFailure.wrongCode,
      'second_claim' => LinkFailure.twoDevices,
      'expired' => LinkFailure.ranOut,
      'voided' => failureFor(reason),
      'declined' => LinkFailure.declined,
      'rate_limited' => LinkFailure.tooManyTries,
      'too_many_today' => LinkFailure.tooManyToday,
      _ => LinkFailure.other,
    };
    return LinkApiException(
      failure,
      code: code ?? 'http_$status',
      status: status,
      retryAfter: after is num && after > 0
          ? Duration(seconds: after.ceil())
          : null,
      reason: reason,
    );
  }

  static Never _malformed() =>
      throw const LinkApiException(LinkFailure.other, code: 'malformed');

  static DateTime _expires(Map<String, Object?> body) =>
      _time(body['expiresAt']) ?? _malformed();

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
    final body = await _send(
      'POST',
      '/',
      body: {
        'linkId': b64u(linkId),
        'locator': locator,
        'hello': hello.toJson(),
        'macQr': b64u(macQr),
        'macTyped': b64u(macTyped),
        'proofQr': b64u(proofQr),
        'proofTyped': b64u(proofTyped),
      },
    );
    final poll = body['pollToken'];
    if (poll is! String) _malformed();
    return LinkCreated(
      locator: locator,
      pollToken: poll,
      expiresAt: _expires(body),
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
    final body = await _send(
      'POST',
      '/',
      auth: SessionAuth(token),
      body: {
        'linkId': b64u(linkId),
        'offer': true,
        'locator': locator,
        'name': name,
        'proofQr': b64u(proofQr),
        'proofTyped': b64u(proofTyped),
      },
    );
    return LinkCreated(locator: locator, expiresAt: _expires(body));
  }

  @override
  Future<LinkClaimed> claim({
    required String token,
    Uint8List? linkId,
    String? locator,
    required String name,
    required Uint8List proof,
  }) async {
    final path = linkId != null
        ? '/${b64u(linkId)}/claim'
        : '/by-locator/${Uri.encodeComponent(locator!)}/claim';
    final body = await _send(
      'POST',
      path,
      auth: SessionAuth(token),
      body: {'name': name, 'proof': b64u(proof)},
    );
    final id = fromB64u(body['linkId'], 16);
    final hello = LinkHello.fromJson(body['hello']);
    final peer = _peer(body['peer']);
    final macQr = fromB64u(body['macQr'], 32);
    final macTyped = fromB64u(body['macTyped'], 32);
    if (id == null ||
        hello == null ||
        peer == null ||
        macQr == null ||
        macTyped == null) {
      _malformed();
    }
    return LinkClaimed(
      linkId: id,
      hello: hello,
      peer: peer,
      macQr: macQr,
      macTyped: macTyped,
      expiresAt: _expires(body),
    );
  }

  @override
  Future<LinkJoined> join({
    Uint8List? linkId,
    String? locator,
    required LinkHello hello,
    required Uint8List mac,
    required LinkReadBy via,
    required Uint8List proof,
  }) async {
    final path = linkId != null
        ? '/${b64u(linkId)}/join'
        : '/by-locator/${Uri.encodeComponent(locator!)}/join';
    final body = await _send(
      'POST',
      path,
      body: {
        'hello': hello.toJson(),
        'mac': b64u(mac),
        'via': via.name,
        'proof': b64u(proof),
      },
    );
    final poll = body['pollToken'];
    final peer = _peer(body['peer']);
    if (poll is! String || peer == null) _malformed();
    final id = linkId ?? fromB64u(body['linkId'], 16) ?? _malformed();
    return LinkJoined(
      pollToken: poll,
      peer: peer,
      expiresAt: _expires(body),
      linkId: id,
    );
  }

  @override
  Future<LinkWaited> wait({
    required Uint8List linkId,
    required LinkState since,
    required LinkAuth auth,
  }) async {
    final body = await _send(
      'GET',
      '/${b64u(linkId)}/wait',
      auth: auth,
      query: {'since': since.name},
      within: waitTimeout,
    );
    final state = LinkState.values.asNameMap()[body['state']];
    if (state == null) _malformed();
    final via = body['via'];
    return LinkWaited(
      state: state,
      expiresAt: _time(body['expiresAt']),
      peer: _peer(body['peer']),
      hello: LinkHello.fromJson(body['hello']),
      mac: fromB64u(body['mac'], 32),
      via: via == 'qr'
          ? LinkReadBy.qr
          : via == 'typed'
          ? LinkReadBy.typed
          : null,
      reason: _reason(body['reason']),
    );
  }

  @override
  Future<DateTime?> approve({
    required String token,
    required Uint8List linkId,
    required SealedToPublicKey sealed,
    required Uint8List macGrant,
  }) async {
    final body = await _send(
      'POST',
      '/${b64u(linkId)}/approve',
      auth: SessionAuth(token),
      body: {'sealed': sealed.toJson(), 'macGrant': b64u(macGrant)},
    );
    return _time(body['expiresAt']);
  }

  @override
  Future<void> decline({required String token, required Uint8List linkId}) =>
      _send(
        'POST',
        '/${b64u(linkId)}/decline',
        auth: SessionAuth(token),
        body: const {},
      );

  @override
  Future<void> voidLink({
    required Uint8List linkId,
    required LinkVoidReason reason,
    required LinkAuth auth,
  }) => _send(
    'POST',
    '/${b64u(linkId)}/void',
    auth: auth,
    body: {'reason': _reasonName(reason)},
  );

  @override
  Future<LinkCollected> collect({
    required Uint8List linkId,
    required String pollToken,
  }) async {
    final body = await _send(
      'POST',
      '/${b64u(linkId)}/collect',
      auth: PollAuth(pollToken),
      body: const {},
    );
    final token = body['token'];
    final user = AccountUser.fromJson(body['user']);
    final sealed = SealedToPublicKey.fromJson(body['sealed']);
    final mac = fromB64u(body['macGrant'], 32);
    if (token is! String ||
        token.isEmpty ||
        user == null ||
        sealed == null ||
        mac == null) {
      _malformed();
    }
    return LinkCollected(
      token: token,
      user: user,
      sealed: sealed,
      macGrant: mac,
    );
  }

  void close() => _client.close();
}
