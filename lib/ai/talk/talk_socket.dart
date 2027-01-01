import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:package_info_plus/package_info_plus.dart';

import '../../sync/sync_api.dart'
    show appHeader, deviceHeader, protocolHeader, protocolVersion;
import 'talk_protocol.dart';

/// This build, as [appHeader] carries it. Null when it can't be read: the
/// server then offers no call.
Future<String?> appVersion() async {
  try {
    final info = await PackageInfo.fromPlatform();
    final version = RegExp(r'^\d+\.\d+\.\d+').stringMatch(info.version);
    if (version == null) return null;
    return RegExp(r'^\d+$').hasMatch(info.buildNumber)
        ? '$version+${info.buildNumber}'
        : version;
  } on Exception {
    return null;
  }
}

/// Why a talk couldn't open: what the server said before the socket did.
sealed class TalkRefused implements Exception {
  const TalkRefused();
}

/// Voice mode is off on this server, or the server is from before it.
class TalkNotOffered extends TalkRefused {
  const TalkNotOffered();
}

/// The services a talk needs aren't there just now, or the server is full.
class TalkNotNow extends TalkRefused {
  const TalkNotNow();
}

/// This account is talking on another device.
class TalkElsewhere extends TalkRefused {
  const TalkElsewhere();
}

/// The talk time is spent: the trial's, or the balance.
class TalkTimeUsedUp extends TalkRefused {
  const TalkTimeUsedUp(this.usage);
  final TalkUsage? usage;
}

/// Not signed in, or the session ended.
class TalkSignedOut extends TalkRefused {
  const TalkSignedOut();
}

/// Talking is for Pro.
class TalkProNeeded extends TalkRefused {
  const TalkProNeeded();
}

/// The server couldn't be reached.
class TalkOffline extends TalkRefused {
  const TalkOffline();
}

/// One open talk with the server: JSON both ways, and sound both ways as
/// binary frames.
abstract class TalkConnection {
  /// What the server says, in order. Ends when the socket closes.
  Stream<TalkMessage> get messages;

  /// The `n` of the last numbered frame the server sent here, read or not:
  /// what a rejoin says it got. 0 before any.
  int get lastNumber;

  /// Kapy's voice, by turn.
  Stream<({int turn, Uint8List pcm})> get voice;

  void send(Map<String, Object?> message);

  /// 16 kHz mono 16-bit PCM, at most [talkFrameMaxBytes] a frame.
  void sendSound(Uint8List pcm);

  Future<void> close();
}

/// Opens a [TalkConnection], or throws a [TalkRefused].
typedef TalkConnector = Future<TalkConnection> Function();

/// The socket over `dart:io`. The upgrade is made by hand so a refusal's
/// status and body can be read: `WebSocket.connect` keeps them to itself.
class WebSocketTalkConnection implements TalkConnection {
  WebSocketTalkConnection._(this._socket) {
    _socket.listen(
      (data) {
        if (data is String) {
          Object? decoded;
          try {
            decoded = jsonDecode(data);
          } on FormatException {
            return;
          }
          if (decoded is Map && decoded['n'] is int) {
            _lastNumber = decoded['n'] as int;
          }
          final message = TalkMessage.fromJson(decoded);
          if (message != null && !_messages.isClosed) _messages.add(message);
        } else if (data is List<int>) {
          final frame = talkAudioOf(
            data is Uint8List ? data : Uint8List.fromList(data),
          );
          if (frame != null && !_voice.isClosed) _voice.add(frame);
        }
      },
      onError: (_) => _done(),
      onDone: _done,
      cancelOnError: true,
    );
  }

  static Future<TalkConnection> open({
    required Uri baseUrl,
    required String? token,
    required String deviceId,
    HttpClient? client,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (token == null) throw const TalkSignedOut();
    final http = client ?? HttpClient();
    final url = baseUrl.resolve(talkPath);
    final key = base64.encode(
      List<int>.generate(16, (_) => Random.secure().nextInt(256)),
    );
    try {
      final version = await appVersion();
      final request = await http.getUrl(url).timeout(timeout);
      request.headers
        ..set('authorization', 'Bearer $token')
        ..set(deviceHeader, deviceId)
        ..set(protocolHeader, '$protocolVersion');
      if (version != null) request.headers.set(appHeader, version);
      request.headers
        ..set('connection', 'Upgrade')
        ..set('upgrade', 'websocket')
        ..set('sec-websocket-version', '13')
        ..set('sec-websocket-key', key);
      final response = await request.close().timeout(timeout);
      if (response.statusCode != HttpStatus.switchingProtocols) {
        throw await _refusal(response);
      }
      final socket = WebSocket.fromUpgradedSocket(
        await response.detachSocket(),
        serverSide: false,
      );
      socket.pingInterval = const Duration(seconds: 20);
      return WebSocketTalkConnection._(socket);
    } on TalkRefused {
      rethrow;
    } on Object {
      throw const TalkOffline();
    }
  }

  static Future<TalkRefused> _refusal(HttpClientResponse response) async {
    Object? body;
    try {
      body = jsonDecode(await utf8.decodeStream(response));
    } on Object {
      body = null;
    }
    final error = body is Map ? body['error'] : null;
    return switch (response.statusCode) {
      401 => const TalkSignedOut(),
      402 => const TalkProNeeded(),
      404 => const TalkNotOffered(),
      409 when error == talkBusy => const TalkElsewhere(),
      409 when error == talkUsedUp => TalkTimeUsedUp(
        TalkUsage.fromJson((body as Map)['usage']),
      ),
      _ => const TalkNotNow(),
    };
  }

  final WebSocket _socket;
  int _lastNumber = 0;

  @override
  int get lastNumber => _lastNumber;

  final _messages = StreamController<TalkMessage>.broadcast(sync: true);
  final _voice = StreamController<({int turn, Uint8List pcm})>.broadcast(
    sync: true,
  );

  void _done() {
    if (!_messages.isClosed) unawaited(_messages.close());
    if (!_voice.isClosed) unawaited(_voice.close());
  }

  @override
  Stream<TalkMessage> get messages => _messages.stream;

  @override
  Stream<({int turn, Uint8List pcm})> get voice => _voice.stream;

  @override
  void send(Map<String, Object?> message) {
    if (_socket.readyState != WebSocket.open) return;
    _socket.add(jsonEncode(message));
  }

  @override
  void sendSound(Uint8List pcm) {
    if (_socket.readyState != WebSocket.open) return;
    for (var at = 0; at < pcm.length; at += talkFrameMaxBytes) {
      _socket.add(
        Uint8List.sublistView(pcm, at, min(at + talkFrameMaxBytes, pcm.length)),
      );
    }
  }

  @override
  Future<void> close() async {
    await _socket.close(WebSocketStatus.normalClosure);
    _done();
  }
}
