import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'key_wrap.dart';
import 'sealed_box.dart';
import 'sync_api.dart';
import 'sync_socket.dart';

/// One assistant on the web the person let in, as the server keeps it: who
/// it said it is, where it signs in from, what it may do, and when it was
/// let in and last used. Mirrors `McpGrant` in packages/contract/src/mcp.ts.
class McpWebGrant {
  const McpWebGrant({
    required this.id,
    required this.client,
    required this.host,
    required this.level,
    required this.createdAt,
    this.lastUsedAt,
    this.readAnytimeOffered = false,
    this.readAnytime,
  });

  final String id;

  /// The assistant's name, or [unknownClient] when the server doesn't know
  /// the host it signs in from.
  final String client;
  final String host;

  /// `read` or `change`.
  final String level;
  final DateTime createdAt;
  final DateTime? lastUsedAt;

  /// Whether the server keeps read copies: false for one from before.
  final bool readAnytimeOffered;

  /// The folders it may read at any time, sealed; null while that's off.
  final McpReadAnytime? readAnytime;

  static McpWebGrant? fromJson(Object? raw) => switch (raw) {
    {
      'id': final String id,
      'client': final String? client,
      'host': final String host,
      'level': final String level,
      'created_at': final String created,
    }
        when (level == 'read' || level == 'change') &&
            DateTime.tryParse(created) != null =>
      McpWebGrant(
        id: id,
        client: client ?? unknownClient(host),
        host: host,
        level: level,
        createdAt: DateTime.parse(created),
        lastUsedAt: switch (raw['last_used_at']) {
          final String at => DateTime.tryParse(at),
          _ => null,
        },
        readAnytimeOffered: raw.containsKey('read_anytime'),
        readAnytime: McpReadAnytime.fromJson(raw['read_anytime']),
      ),
    _ => null,
  };

  static String unknownClient(String host) => 'An app at $host';
}

/// One connection's read copy as its devices see it: the copy key, sealed
/// to the account's identity key, and the folders chosen, sealed with it;
/// and the assistant's tokens no device has sealed the key to yet. Mirrors
/// `McpReadAnytime` in packages/contract/src/mcp.ts.
class McpReadAnytime {
  const McpReadAnytime({
    required this.keyId,
    required this.key,
    required this.choice,
    required this.needs,
  });

  final String keyId;
  final SealedToPublicKey key;
  final SealedBox choice;

  /// Each token's id and the public key to seal the copy key to.
  final List<({String id, Uint8List publicKey})> needs;

  static McpReadAnytime? fromJson(Object? raw) => switch (raw) {
    {
      'key_id': final String keyId,
      'key': final Object key,
      'choice': final Object choice,
      'needs': final List<Object?> needs,
    } =>
      switch ((SealedToPublicKey.fromJson(key), SealedBox.fromJson(choice))) {
        (final key?, final choice?) => McpReadAnytime(
          keyId: keyId,
          key: key,
          choice: choice,
          needs: [
            for (final need in needs)
              if (need case {
                'id': final String id,
                'public_key': final String public,
              })
                if (_bytes(public) case final bytes? when bytes.length == 32)
                  (id: id, publicKey: bytes),
          ],
        ),
        _ => null,
      },
    _ => null,
  };

  static Uint8List? _bytes(String base64Text) {
    try {
      return base64.decode(base64Text);
    } on FormatException {
      return null;
    }
  }
}

/// How writing a read copy went.
enum McpReadWrite {
  done,

  /// The connection, or its copy, is gone.
  gone,

  /// Another device gave it a new key since.
  stale,

  /// The copy is over the server's size.
  tooBig,
}

/// A change an assistant on the web asked for while no device answered,
/// sealed to this account's identity key; or, once it waited too long, only
/// which assistant asked and when. Mirrors `McpWaitingChange`.
class McpWaitingChange {
  const McpWaitingChange({
    required SealedToPublicKey this.sealed,
    required this.id,
  }) : expiredClient = null,
       askedAt = null;

  const McpWaitingChange.expired({
    required this.id,
    required String client,
    required DateTime this.askedAt,
  }) : sealed = null,
       expiredClient = client;

  final String id;
  final SealedToPublicKey? sealed;

  /// The assistant whose change expired unmade, and when it asked.
  final String? expiredClient;
  final DateTime? askedAt;

  static McpWaitingChange? fromJson(Object? raw) => switch (raw) {
    {
      'id': final String id,
      'sealed': null,
      'created_at': final String at,
      'expired': {'host': final String host},
    }
        when DateTime.tryParse(at) != null =>
      McpWaitingChange.expired(
        id: id,
        client: switch ((raw['expired']! as Map)['client']) {
          final String client => client,
          _ => McpWebGrant.unknownClient(host),
        },
        askedAt: DateTime.parse(at).toLocal(),
      ),
    {'id': final String id, 'sealed': final Object sealed} =>
      switch (SealedToPublicKey.fromJson(sealed)) {
        final opened? => McpWaitingChange(id: id, sealed: opened),
        null => null,
      },
    _ => null,
  };
}

/// The server's side of assistants on the web: the relay this app keeps
/// open for them, the list of the ones the person let in, and the changes
/// that waited for a device.
abstract interface class McpWebApi {
  /// The relay. Tool calls arrive on it and their answers go back on it.
  SyncSocket openRelay();
  Future<List<McpWebGrant>> grants();
  Future<void> setLevel(String id, String level);
  Future<void> revoke(String id);

  /// The oldest changes waiting for this account's devices, held for this
  /// one for a while. None from a server that keeps none.
  Future<List<McpWaitingChange>> claimWaiting();

  /// The claimed changes this device is about to make, or found it can't:
  /// the server lets go of each it still holds for this device, and those
  /// are the ones to make. None from a server that keeps none.
  Future<List<String>> takeWaiting(List<String> ids);

  /// Opens a waiting change, once this device has unlocked the account's
  /// identity key; null before then, or for a box not sealed to it.
  Future<Uint8List?> openWaiting(SealedToPublicKey sealed);

  /// Whether [openWaiting] can open anything yet.
  bool get canOpenWaiting;

  /// The account's identity public key, once this device has unlocked.
  Uint8List? get identityPublic;

  /// A connection's copy key, opened with the identity key; null before
  /// this device has unlocked, or for one not sealed to it.
  Future<Uint8List?> openReadKey(SealedToPublicKey sealed);

  /// Turns reading at any time on for [grant], or gives it a new key.
  Future<McpReadWrite> putReadCopy(String grant, Map<String, Object?> body);

  /// A newer copy, or a new choice of folders, under the same key.
  Future<McpReadWrite> patchReadCopy(String grant, Map<String, Object?> body);

  /// The copy key, sealed to tokens issued since.
  Future<McpReadWrite> addReadKeys(String grant, Map<String, Object?> body);

  /// Turns reading at any time off: the copy and every token's key go.
  Future<void> deleteReadCopy(String grant);
}

class HttpMcpWebApi implements McpWebApi {
  HttpMcpWebApi({
    required Uri baseUrl,
    required Future<String?> Function() token,
    required String deviceId,
    required int Function() keyGeneration,
    ({Uint8List private, Uint8List public})? Function()? identity,
    http.Client? client,
    this.timeout = const Duration(seconds: 30),
  }) : _baseUrl = baseUrl,
       _token = token,
       _deviceId = deviceId,
       _keyGeneration = keyGeneration,
       _identity = identity ?? (() => null),
       _client = client ?? http.Client();

  final Uri _baseUrl;
  final Future<String?> Function() _token;
  final String _deviceId;
  final int Function() _keyGeneration;

  /// The account's X25519 identity keypair, once this device has unlocked.
  final ({Uint8List private, Uint8List public})? Function() _identity;
  final http.Client _client;
  final Duration timeout;

  Map<String, String> get _headers => {
    deviceHeader: _deviceId,
    protocolHeader: '$protocolVersion',
    keyGenerationHeader: '${_keyGeneration()}',
  };

  @override
  SyncSocket openRelay() => WebSocketSyncSocket(
    url: _baseUrl.resolve('mcp/relay'),
    token: _token,
    headers: _headers,
  );

  @override
  Future<List<McpWebGrant>> grants() async {
    final body = await _send('GET', 'mcp/grants');
    final raw = body['grants'];
    return [
      if (raw is List)
        for (final each in raw) ?McpWebGrant.fromJson(each),
    ];
  }

  @override
  Future<void> setLevel(String id, String level) =>
      _send('PATCH', 'mcp/grants/${Uri.encodeComponent(id)}', {'level': level});

  @override
  Future<void> revoke(String id) =>
      _send('DELETE', 'mcp/grants/${Uri.encodeComponent(id)}');

  @override
  Future<List<McpWaitingChange>> claimWaiting() async {
    final body = await _send('POST', 'mcp/waiting/claim', null, true);
    final raw = body['changes'];
    return [
      if (raw is List)
        for (final each in raw) ?McpWaitingChange.fromJson(each),
    ];
  }

  @override
  Future<List<String>> takeWaiting(List<String> ids) async {
    if (ids.isEmpty) return const [];
    final body = await _send('POST', 'mcp/waiting/take', {'ids': ids}, true);
    return [
      if (body['ids'] case final List<Object?> taken)
        for (final id in taken)
          if (id is String && ids.contains(id)) id,
    ];
  }

  @override
  bool get canOpenWaiting => _identity() != null;

  @override
  Future<Uint8List?> openWaiting(SealedToPublicKey sealed) async {
    final identity = _identity();
    if (identity == null) return null;
    return openSealedPayload(sealed, identity.private, identity.public);
  }

  @override
  Uint8List? get identityPublic => _identity()?.public;

  @override
  Future<Uint8List?> openReadKey(SealedToPublicKey sealed) async {
    final identity = _identity();
    if (identity == null) return null;
    return openSealedToPublicKey(sealed, identity.private, identity.public);
  }

  String _read(String grant) => 'mcp/read/${Uri.encodeComponent(grant)}';

  @override
  Future<McpReadWrite> putReadCopy(String grant, Map<String, Object?> body) =>
      _write('PUT', _read(grant), body);

  @override
  Future<McpReadWrite> patchReadCopy(String grant, Map<String, Object?> body) =>
      _write('PATCH', _read(grant), body);

  @override
  Future<McpReadWrite> addReadKeys(String grant, Map<String, Object?> body) =>
      _write('POST', '${_read(grant)}/keys', body);

  @override
  Future<void> deleteReadCopy(String grant) async {
    if (await _write('DELETE', _read(grant)) case McpReadWrite.stale) {
      throw const SyncTransientException('status 409');
    }
  }

  Future<McpReadWrite> _write(
    String method,
    String path, [
    Map<String, Object?>? payload,
  ]) async {
    final status = await _status(method, path, payload);
    return switch (status) {
      404 => McpReadWrite.gone,
      409 => McpReadWrite.stale,
      413 => McpReadWrite.tooBig,
      < 300 => McpReadWrite.done,
      _ => throw SyncTransientException('status $status'),
    };
  }

  /// [absent] reads a 404 as nothing, for a route a server from before it
  /// doesn't have.
  Future<Map<String, Object?>> _send(
    String method,
    String path, [
    Map<String, Object?>? payload,
    bool absent = false,
  ]) async {
    final response = await _request(method, path, payload);
    if (absent && response.statusCode == 404) return const {};
    if (response.statusCode >= 300) {
      throw SyncTransientException('status ${response.statusCode}');
    }
    try {
      final body = jsonDecode(response.body);
      return body is Map<String, Object?> ? body : const {};
    } on FormatException {
      return const {};
    }
  }

  Future<int> _status(
    String method,
    String path, [
    Map<String, Object?>? payload,
  ]) async => (await _request(method, path, payload)).statusCode;

  Future<http.Response> _request(
    String method,
    String path,
    Map<String, Object?>? payload,
  ) async {
    final token = await _token();
    if (token == null) throw const SyncAuthException('not signed in');
    final request = http.Request(method, _baseUrl.resolve(path))
      ..headers.addAll(_headers)
      ..headers['authorization'] = 'Bearer $token'
      ..headers['accept'] = 'application/json';
    if (payload != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(payload);
    }
    final http.Response response;
    try {
      response = await http.Response.fromStream(
        await _client.send(request).timeout(timeout),
      );
    } on TimeoutException {
      throw const SyncTransientException('timed out');
    } catch (error) {
      throw SyncTransientException('$error');
    }
    if (response.statusCode == 401) {
      throw const SyncAuthException('session rejected');
    }
    return response;
  }
}
