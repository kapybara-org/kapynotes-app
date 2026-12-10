import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/sync/sync_api.dart';

void main() {
  HttpSyncApi api(Future<http.Response> Function() answer) => HttpSyncApi(
    baseUrl: Uri.parse('https://sync.test/'),
    token: () async => 'token',
    deviceId: 'reach-test',
    client: MockClient((_) => answer()),
    timeout: const Duration(milliseconds: 20),
  );

  Future<SyncTransientException> failure(
    Future<http.Response> Function() answer,
  ) async {
    try {
      await api(answer).fetchSpaces();
    } on SyncTransientException catch (error) {
      return error;
    }
    fail('no SyncTransientException');
  }

  test('no network is offline', () async {
    for (final error in [
      const SocketException("Failed host lookup: 'sync.test'"),
      SocketException(
        'Network is unreachable',
        osError: OSError(
          'Network is unreachable',
          Platform.isWindows ? 10051 : (Platform.isMacOS ? 51 : 101),
        ),
      ),
    ]) {
      expect((await failure(() => throw error)).offline, isTrue);
    }
  });

  test('a server that refuses, drops, is too slow or asks for patience is '
      'not offline', () async {
    for (final answer in <Future<http.Response> Function()>[
      () => throw SocketException(
        'Connection refused',
        osError: OSError(
          'Connection refused',
          Platform.isWindows ? 10061 : (Platform.isMacOS ? 61 : 111),
        ),
      ),
      () => throw http.ClientException('Connection reset by peer'),
      () => Future.delayed(
        const Duration(seconds: 1),
        () => http.Response('', 200),
      ),
      () async => http.Response('{}', 503),
    ]) {
      final error = await failure(answer);
      expect(error.offline, isFalse, reason: error.message);
    }
  });
}
