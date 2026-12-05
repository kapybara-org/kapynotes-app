import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'no_network.dart';

void main() {
  test('a request to another machine fails and names the URL', () async {
    await expectLater(
      http.Client().get(Uri.https('itunes.apple.com', '/lookup', {'a': 'b'})),
      throwsA(
        isA<SocketException>().having(
          (e) => e.message,
          'message',
          contains('GET https://itunes.apple.com/lookup?a=b'),
        ),
      ),
    );
    expect(takeNetworkLeaks(), ['GET https://itunes.apple.com/lookup?a=b']);
  });

  test('a socket opened by host and port is refused the same way', () async {
    await expectLater(
      HttpClient().post('example.com', 80, '/x'),
      throwsA(isA<SocketException>()),
    );
    expect(takeNetworkLeaks(), ['POST example.com:80/x']);
  });

  test('a server on this machine still answers', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) {
      request.response
        ..write('here')
        ..close();
    });
    final answer = await http.get(Uri.http('127.0.0.1:${server.port}', '/'));
    expect(answer.body, 'here');
    expect(takeNetworkLeaks(), isEmpty);
  });

  test('a host a test names is let through, for that test only', () async {
    allowNetworkTo(['download.invalid']);
    await expectLater(
      http.get(Uri.https('cdn.download.invalid', '/model')),
      throwsA(
        isA<http.ClientException>().having(
          (e) => e.message,
          'message',
          isNot(contains('A test reached the network')),
        ),
      ),
    );
    expect(takeNetworkLeaks(), isEmpty);
  });

  test('the host is refused again in the next test', () async {
    await expectLater(
      http.get(Uri.https('download.invalid', '/model')),
      throwsA(
        isA<http.ClientException>().having(
          (e) => e.message,
          'message',
          contains('A test reached the network'),
        ),
      ),
    );
    expect(takeNetworkLeaks(), ['GET https://download.invalid/model']);
  });
}
