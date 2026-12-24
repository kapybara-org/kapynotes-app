import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/oauth/loopback_receiver.dart';

Future<int> _get(Uri uri, {String? host}) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(uri);
    if (host != null) request.headers.host = host;
    final response = await request.close();
    await response.drain<void>();
    return response.statusCode;
  } finally {
    client.close(force: true);
  }
}

void main() {
  test('listens on 127.0.0.1 and names it in the redirect', () async {
    final receiver = await LoopbackReceiver.start(state: 's' * 43);
    expect(receiver.redirectUri, 'http://127.0.0.1:${receiver.port}');
    expect(receiver.port, greaterThan(0));
    await receiver.close();
  });

  test('takes the answer with its state and nothing else', () async {
    final state = 's' * 43;
    final receiver = await LoopbackReceiver.start(state: state);
    final base = Uri.parse(receiver.redirectUri);

    expect(
      await _get(
        base.replace(
          path: '/',
          queryParameters: {'state': 'other', 'handoff': 'x'},
        ),
      ),
      HttpStatus.badRequest,
    );
    expect(await _get(base.replace(path: '/favicon.ico')), HttpStatus.notFound);
    expect(
      await _get(
        base.replace(
          path: '/favicon.ico',
          queryParameters: {'state': state, 'code': 'c'},
        ),
      ),
      HttpStatus.notFound,
    );
    final post = HttpClient();
    try {
      final request = await post.postUrl(
        base.replace(path: '/', queryParameters: {'state': state, 'code': 'c'}),
      );
      final response = await request.close();
      await response.drain<void>();
      expect(response.statusCode, HttpStatus.badRequest);
    } finally {
      post.close(force: true);
    }
    expect(
      await _get(
        base.replace(path: '/', queryParameters: {'state': state, 'code': 'c'}),
        host: 'evil.example',
      ),
      HttpStatus.badRequest,
    );

    expect(
      await _get(
        base.replace(
          path: '/',
          queryParameters: {'handoff': 'h' * 20, 'state': state},
        ),
      ),
      HttpStatus.ok,
    );
    expect(await receiver.answer, {'handoff': 'h' * 20, 'state': state});
    expect(receiver.timedOut, isFalse);
  });

  test('nothing in time ends the wait as timed out', () async {
    final receiver = await LoopbackReceiver.start(
      state: 's' * 43,
      timeout: const Duration(milliseconds: 50),
    );
    expect(await receiver.answer, isNull);
    expect(receiver.timedOut, isTrue);
  });

  test('closing it ends the wait with nothing, and not as timed out', () async {
    final receiver = await LoopbackReceiver.start(state: 's' * 43);
    await receiver.close();
    expect(await receiver.answer, isNull);
    expect(receiver.timedOut, isFalse);
  });

  test('localhost, as Microsoft names this computer, is answered too, and '
      'then it closes', () async {
    final receiver = await LoopbackReceiver.start(state: 's');
    final answer = Uri.parse(
      receiver.redirectUri,
    ).replace(path: '/', queryParameters: {'code': 'c', 'state': 's'});
    expect(await _get(answer, host: 'localhost'), HttpStatus.ok);
    expect(await receiver.answer, {'code': 'c', 'state': 's'});
    await expectLater(_get(answer), throwsA(isA<SocketException>()));
  });

  test('it listens on the loopback address alone', () async {
    final receiver = await LoopbackReceiver.start(state: 's');
    addTearDown(receiver.close);
    final outside = [
      for (final interface in await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      ))
        for (final address in interface.addresses)
          if (!address.isLoopback) address,
    ];
    for (final address in outside) {
      await expectLater(
        Socket.connect(
          address,
          receiver.port,
          timeout: const Duration(seconds: 2),
        ),
        throwsA(isA<SocketException>()),
      );
    }
  });
}
