import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/talk/talk_socket.dart';
import 'package:kapy_notes/sync/sync_api.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main() {
  test('the upgrade names this build, and says nothing when it '
      'cannot', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final named = <String?>[];
    String? protocol;
    server.listen((request) async {
      named.add(request.headers.value(appHeader));
      protocol ??= request.headers.value(protocolHeader);
      request.response.statusCode = HttpStatus.notFound;
      request.response.write('{"error":"voice-off"}');
      await request.response.close();
    });
    addTearDown(() => server.close(force: true));
    final base = Uri.parse('http://${server.address.address}:${server.port}/');

    Future<void> open() => expectLater(
      WebSocketTalkConnection.open(
        baseUrl: base,
        token: 'session',
        deviceId: 'device-1',
      ),
      throwsA(isA<TalkNotOffered>()),
    );

    PackageInfo.setMockInitialValues(
      appName: 'Kapy Notes',
      packageName: 'test',
      version: '1.44.0',
      buildNumber: '126',
      buildSignature: '',
    );
    await open();

    PackageInfo.setMockInitialValues(
      appName: 'Kapy Notes',
      packageName: 'test',
      version: 'not-a-version',
      buildNumber: 'x',
      buildSignature: '',
    );
    await open();

    PackageInfo.setMockInitialValues(
      appName: 'Kapy Notes',
      packageName: 'test',
      version: '1.44.0',
      buildNumber: 'dev',
      buildSignature: '',
    );
    await open();

    expect(protocol, '$protocolVersion');
    expect(named, ['1.44.0+126', null, '1.44.0']);
  });
}
