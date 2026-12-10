import 'dart:async';

import '../sync/mcp_web_api.dart';
import '../sync/sync_socket.dart';
import 'mcp_tools.dart';

/// One tool call an assistant on the web made, as the server relays it.
/// [client] names the assistant when the server knows its [host], and
/// otherwise says it is an app at that host; either way it names it and
/// nothing more.
typedef McpRelayCall = ({
  String grant,
  String client,
  String host,
  McpLevel level,
  String name,
  Map<String, Object?> args,
});

/// The connection this app keeps open to Kapy Notes' server while the
/// person lets assistants on the web reach their notes.
///
/// The server holds no notes it can read, so it hands each call from an
/// assistant on the web to this app, which runs it with the same tools,
/// rules, Undo and Recent changes as an assistant on this computer, and
/// sends the answer back the same way. Calls run one at a time, in the order
/// they came. A frame that isn't one of the relay's is ignored, and nothing
/// that arrives here is logged.
class McpRelay {
  McpRelay({
    required SyncSocket socket,
    required this.appVersion,
    required this.run,
    this.onGrants,
    this.onReady,
  }) : _socket = socket;

  final SyncSocket _socket;
  final String appVersion;

  /// Runs one call and gives MCP's answer to it.
  final Future<Map<String, Object?>> Function(McpRelayCall call) run;

  /// Told when the server says the list of assistants changed.
  final void Function()? onGrants;

  /// Told when [ready] changes.
  final void Function()? onReady;

  static const int version = 1;
  static const int maxIdLength = 64;

  StreamSubscription<SocketEvent>? _events;
  Future<void> _queue = Future<void>.value();
  bool _ready = false;

  /// Whether the server has this app's tools and sends it calls.
  bool get ready => _ready;

  set _readyNow(bool ready) {
    if (ready == _ready) return;
    _ready = ready;
    onReady?.call();
  }

  void start() {
    _events ??= _socket.events.listen(_on);
    _socket.connect();
  }

  /// Tells the server the person is using this computer, so calls come here
  /// rather than to another one of theirs.
  void active() {
    if (_ready) _socket.send(const {'t': 'active'});
  }

  Future<void> close() async {
    _ready = false;
    await _events?.cancel();
    _events = null;
    await _socket.close();
  }

  void _on(SocketEvent event) {
    switch (event.kind) {
      case SocketEventKind.connected:
        _readyNow = false;
        _socket.send({
          't': 'hello',
          'v': version,
          'app': appVersion,
          'tools': McpTools.all,
        });
      case SocketEventKind.disconnected:
        _readyNow = false;
      case SocketEventKind.message:
        final message = event.message!;
        switch (message['t']) {
          case 'ready':
            _readyNow = true;
            active();
          case 'grants':
            onGrants?.call();
          case 'call':
            final id = message['id'];
            if (id is! String || id.isEmpty || id.length > maxIdLength) return;
            final call = _callOf(message);
            _queue = _queue.then((_) => _answer(id, call));
        }
    }
  }

  Future<void> _answer(String id, McpRelayCall? call) async {
    Map<String, Object?> result;
    try {
      if (call == null) throw const FormatException();
      result = await run(call);
    } catch (_) {
      // The details stay here: an error can carry note text.
      result = const {
        'content': [
          {'type': 'text', 'text': 'Kapy Notes couldn’t do that.'},
        ],
        'isError': true,
      };
    }
    _socket.send({'t': 'result', 'id': id, 'result': result});
  }

  static McpRelayCall? _callOf(Map<String, Object?> message) =>
      switch (message) {
        {
          'grant': final String grant,
          'client': final String? client,
          'host': final String host,
          'level': final String level,
          'name': final String name,
          'args': Map<String, Object?>(),
        }
            when McpLevel.named(level) != null =>
          (
            grant: grant,
            client: client ?? McpWebGrant.unknownClient(host),
            host: host,
            level: McpLevel.named(level)!,
            name: name,
            args: message['args']! as Map<String, Object?>,
          ),
        _ => null,
      };
}
