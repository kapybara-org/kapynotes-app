import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'key_wrap.dart';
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
      ),
    _ => null,
  };

  static String unknownClient(String host) => 'An app at $host';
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

  /// [absent] reads a 404 as nothing, for a route a server from before it
  /// doesn't have.
  Future<Map<String, Object?>> _send(
    String method,
    String path, [
    Map<String, Object?>? payload,
    bool absent = false,
  ]) async {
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
}
