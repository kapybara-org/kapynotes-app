import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Makes a real HTTP request fail, loudly, wherever a test starts one.
///
/// A client the app makes for itself is a real client, and a simulator or an
/// emulator has the network (KAP-690: the App Store update check lost its
/// connection after phone_voice_chip_test had finished). So every request that
/// leaves for anything but this machine throws a [SocketException] naming the
/// method and the URL, which the code under test meets as it would a lost
/// connection, and fails the test that was running, or the file when none was,
/// with that same line. A test that needs an answer hands the code a fake
/// client; one that needs a real server of its own runs it on loopback.
///
/// The few tests whose point is a real download name its hosts with
/// [allowNetworkTo].
///
/// Call it once from `main()`, as `flutter_test_config.dart` does for `test/`.
void blockNetwork() {
  setUp(() {
    HttpOverrides.global = _blocked;
  });
  tearDown(_failOnLeaks);
  tearDownAll(_failOnLeaks);
}

/// Lets the running test reach [hosts], and their subdomains, for real. For a
/// test whose point is the download itself, such as the noise model's on a
/// device (the model is too big to ship with the test). Ends with the test.
void allowNetworkTo(Iterable<String> hosts) {
  final added = hosts.toList();
  _allowed.addAll(added);
  addTearDown(() => added.forEach(_allowed.remove));
}

final _allowed = <String>[];

var _quiet = false;

/// For the one test that runs the app's own `main()`, whose launch starts
/// clients no test can hand a fake: from here on in this process a request to
/// another machine is refused as a lost connection, as before, but is no
/// longer reported as a leak.
void refuseQuietly() => _quiet = true;

/// The requests refused since the last call, which a test of this guard takes
/// so they don't fail it.
List<String> takeNetworkLeaks() {
  final reached = _leaks.toList();
  _leaks.clear();
  return reached;
}

void _failOnLeaks() {
  final reached = takeNetworkLeaks();
  if (reached.isEmpty) return;
  fail(
    'This test reached the network:\n  ${reached.join('\n  ')}\n'
    'Give the code a fake client (test/support/no_network.dart).',
  );
}

final _leaks = <String>[];
final _blocked = _NoNetwork();

class _NoNetwork extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _GuardedClient(super.createHttpClient(context));
}

bool _isHere(String host) =>
    host == 'localhost' ||
    (InternetAddress.tryParse(host)?.isLoopback ?? false) ||
    _allowed.any((name) => host == name || host.endsWith('.$name'));

class _GuardedClient implements HttpClient {
  _GuardedClient(this._real);

  final HttpClient _real;

  Future<HttpClientRequest> _refuse(String method, String url) {
    final line = '$method $url';
    if (!_quiet) _leaks.add(line);
    return Future.error(SocketException('A test reached the network: $line'));
  }

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      _isHere(url.host) ? _real.openUrl(method, url) : _refuse(method, '$url');

  @override
  Future<HttpClientRequest> open(
    String method,
    String host,
    int port,
    String path,
  ) => _isHere(host)
      ? _real.open(method, host, port, path)
      : _refuse(method, '$host:$port$path');

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);

  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);

  @override
  Future<HttpClientRequest> putUrl(Uri url) => openUrl('PUT', url);

  @override
  Future<HttpClientRequest> deleteUrl(Uri url) => openUrl('DELETE', url);

  @override
  Future<HttpClientRequest> patchUrl(Uri url) => openUrl('PATCH', url);

  @override
  Future<HttpClientRequest> headUrl(Uri url) => openUrl('HEAD', url);

  @override
  Future<HttpClientRequest> get(String host, int port, String path) =>
      open('GET', host, port, path);

  @override
  Future<HttpClientRequest> post(String host, int port, String path) =>
      open('POST', host, port, path);

  @override
  Future<HttpClientRequest> put(String host, int port, String path) =>
      open('PUT', host, port, path);

  @override
  Future<HttpClientRequest> delete(String host, int port, String path) =>
      open('DELETE', host, port, path);

  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      open('PATCH', host, port, path);

  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      open('HEAD', host, port, path);

  @override
  Duration get idleTimeout => _real.idleTimeout;

  @override
  set idleTimeout(Duration value) => _real.idleTimeout = value;

  @override
  Duration? get connectionTimeout => _real.connectionTimeout;

  @override
  set connectionTimeout(Duration? value) => _real.connectionTimeout = value;

  @override
  int? get maxConnectionsPerHost => _real.maxConnectionsPerHost;

  @override
  set maxConnectionsPerHost(int? value) => _real.maxConnectionsPerHost = value;

  @override
  bool get autoUncompress => _real.autoUncompress;

  @override
  set autoUncompress(bool value) => _real.autoUncompress = value;

  @override
  String? get userAgent => _real.userAgent;

  @override
  set userAgent(String? value) => _real.userAgent = value;

  @override
  set authenticate(
    Future<bool> Function(Uri url, String scheme, String? realm)? f,
  ) => _real.authenticate = f;

  @override
  set authenticateProxy(
    Future<bool> Function(String host, int port, String scheme, String? realm)?
    f,
  ) => _real.authenticateProxy = f;

  @override
  set connectionFactory(
    Future<ConnectionTask<Socket>> Function(
      Uri url,
      String? proxyHost,
      int? proxyPort,
    )?
    f,
  ) => _real.connectionFactory = f;

  @override
  set findProxy(String Function(Uri url)? f) => _real.findProxy = f;

  @override
  set badCertificateCallback(
    bool Function(X509Certificate cert, String host, int port)? callback,
  ) => _real.badCertificateCallback = callback;

  @override
  set keyLog(Function(String line)? callback) => _real.keyLog = callback;

  @override
  void addCredentials(
    Uri url,
    String realm,
    HttpClientCredentials credentials,
  ) => _real.addCredentials(url, realm, credentials);

  @override
  void addProxyCredentials(
    String host,
    int port,
    String realm,
    HttpClientCredentials credentials,
  ) => _real.addProxyCredentials(host, port, realm, credentials);

  @override
  void close({bool force = false}) => _real.close(force: force);
}
