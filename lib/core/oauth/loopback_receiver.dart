import 'dart:async';
import 'dart:io';

/// A one-shot listener on 127.0.0.1 for a browser sent back to this
/// computer, the way a desktop app signs in (RFC 8252 §7.3).
///
/// Bound to the IPv4 loopback address alone, on a port the system picks.
/// Only a GET to `/` from a loopback address, naming this computer and
/// carrying the expected state, is taken as the answer; anything else is
/// turned away and the wait goes on. It closes after the answer, the
/// timeout, or [close].
class LoopbackReceiver {
  LoopbackReceiver._(this._server, this._state, Duration timeout)
    : port = _server.port {
    _timer = Timer(timeout, () {
      _timedOut = true;
      unawaited(close());
    });
    _server.listen(_handle, onError: (_) {}, cancelOnError: false);
  }

  static Future<LoopbackReceiver> start({
    required String state,
    Duration timeout = const Duration(minutes: 5),
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.autoCompress = false;
    server.serverHeader = null;
    return LoopbackReceiver._(server, state, timeout);
  }

  final HttpServer _server;
  final String _state;
  late final Timer _timer;
  final Completer<Map<String, String>?> _answer = Completer();
  bool _timedOut = false;

  final int port;

  /// The address to send the browser back to. No path: Google's desktop
  /// clients take `http://127.0.0.1` on any port, and the server adds `/`.
  String get redirectUri => 'http://127.0.0.1:$port';

  /// The query the browser came back with, or null when nothing came before
  /// the timeout or [close].
  Future<Map<String, String>?> get answer => _answer.future;

  /// Whether the wait ended because nothing came in time.
  bool get timedOut => _timedOut;

  static const String _closePage =
      '<!doctype html><html><head><meta charset="utf-8">'
      '<meta name="viewport" content="width=device-width">'
      '<title>Kapy Notes</title></head>'
      '<body style="font-family:system-ui,sans-serif;margin:48px">'
      '<p>You can close this tab and go back to Kapy Notes.</p>'
      '</body></html>';

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers
      ..set(HttpHeaders.cacheControlHeader, 'no-store')
      ..set('Referrer-Policy', 'no-referrer')
      ..set(HttpHeaders.connectionHeader, 'close');
    final hostHeader = request.headers.host;
    final fromHere = request.connectionInfo?.remoteAddress.isLoopback ?? false;
    final namedHere =
        hostHeader == InternetAddress.loopbackIPv4.address ||
        hostHeader == 'localhost';
    final query = request.uri.queryParameters;
    final answers =
        request.method == 'GET' &&
        request.uri.path == '/' &&
        fromHere &&
        namedHere &&
        !_answer.isCompleted &&
        query['state'] == _state;
    if (!answers) {
      response.statusCode = request.uri.path == '/'
          ? HttpStatus.badRequest
          : HttpStatus.notFound;
      await _finish(response);
      return;
    }
    // The page goes out before the answer does: whoever waits on it closes
    // the listener, and the browser should still see the page.
    response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.html
      ..write(_closePage);
    await _finish(response);
    if (!_answer.isCompleted) _answer.complete(Map.unmodifiable(query));
    await close();
  }

  Future<void> _finish(HttpResponse response) async {
    try {
      await response.close();
    } catch (_) {}
  }

  Future<void> close() async {
    _timer.cancel();
    if (!_answer.isCompleted) _answer.complete(null);
    await _server.close(force: true);
  }
}
