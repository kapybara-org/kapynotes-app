import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/sync/key_wrap.dart';
import 'package:kapy_notes/sync/link_api.dart';
import 'package:kapy_notes/sync/link_flow.dart';

final _linkId = Uint8List.fromList(List.generate(16, (i) => i));
final _mac = Uint8List(32)..[0] = 1;
final _proof = Uint8List(32)..[0] = 3;
final _hello = LinkHello(
  joinPublic: Uint8List(32)..[0] = 2,
  name: 'Sam’s iPhone',
  platform: 'ios',
  appVersion: '1.36.0',
);
const _expires = '2026-12-10T11:00:00.000Z';

HttpLinkApi _api(
  Future<http.Response> Function(http.Request request) answer, {
  Duration waitTimeout = const Duration(seconds: 35),
}) => HttpLinkApi(
  baseUrl: Uri.parse('https://sync.test/'),
  client: MockClient(answer),
  waitTimeout: waitTimeout,
);

http.Response _json(int status, Object body) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status);

void main() {
  test(
    'create posts v 1, the hello and both MACs, without a session',
    () async {
      late http.Request seen;
      final created =
          await _api((request) async {
            seen = request;
            return _json(201, {
              'locator': 'K7QM',
              'pollToken': 'poll',
              'expiresAt': _expires,
            });
          }).create(
            linkId: _linkId,
            locator: 'K7QM',
            hello: _hello,
            macQr: _mac,
            macTyped: _mac,
            proofQr: _proof,
            proofTyped: _proof,
          );
      expect(seen.method, 'POST');
      expect(seen.url.toString(), 'https://sync.test/link');
      expect(seen.headers.containsKey('authorization'), isFalse);
      final body = jsonDecode(seen.body) as Map;
      expect(body['v'], 1);
      expect(body['linkId'], b64u(_linkId));
      expect(body['linkId'], isNot(contains('=')));
      expect((body['hello'] as Map)['joinPublic'], hasLength(43));
      expect(body['macQr'], hasLength(43));
      expect(body['locator'], 'K7QM');
      expect(body['proofQr'], b64u(_proof));
      expect(body['proofTyped'], b64u(_proof));
      expect(created.locator, 'K7QM');
      expect(created.pollToken, 'poll');
      expect(created.expiresAt, DateTime.parse(_expires));
    },
  );

  test('a session goes as a bearer, a poll token as X-Link-Poll', () async {
    final seen = <http.Request>[];
    final api = _api((request) async {
      seen.add(request);
      return _json(200, {'state': 'claimed', 'expiresAt': _expires});
    });
    await api.wait(
      linkId: _linkId,
      since: LinkState.open,
      auth: const SessionAuth('session'),
    );
    await api.wait(
      linkId: _linkId,
      since: LinkState.open,
      auth: const PollAuth('poll'),
    );
    expect(seen[0].headers['authorization'], 'Bearer session');
    expect(seen[0].url.path, '/link/${b64u(_linkId)}/wait');
    expect(seen[0].url.queryParameters['since'], 'open');
    expect(seen[1].headers['x-link-poll'], 'poll');
    expect(seen[1].headers.containsKey('authorization'), isFalse);
  });

  test('every call names the platform in its User-Agent', () async {
    final agents = <String?>[];
    var asked = 0;
    final api = HttpLinkApi(
      baseUrl: Uri.parse('https://sync.test/'),
      userAgent: () async {
        asked++;
        return 'KapyNotes/1.36.0 (iPhone; ios)';
      },
      client: MockClient((request) async {
        agents.add(request.headers['user-agent']);
        return _json(200, {'state': 'open', 'expiresAt': _expires});
      }),
    );
    for (var i = 0; i < 2; i++) {
      await api.wait(
        linkId: _linkId,
        since: LinkState.claimed,
        auth: const PollAuth('p'),
      );
    }
    expect(agents, [
      'KapyNotes/1.36.0 (iPhone; ios)',
      'KapyNotes/1.36.0 (iPhone; ios)',
    ]);
    expect(asked, 1);
  });

  test('claim by locator, and join by locator learns the linkId', () async {
    final seen = <String>[];
    final api = _api((request) async {
      seen.add(request.url.path);
      if (request.url.path.endsWith('/claim')) {
        return _json(200, {
          'linkId': b64u(_linkId),
          'hello': _hello.toJson(),
          'peer': {'name': 'Sam’s iPhone', 'platform': 'iPhone'},
          'macQr': b64u(_mac),
          'macTyped': b64u(_mac),
          'expiresAt': _expires,
        });
      }
      return _json(200, {
        'pollToken': 'poll',
        'peer': {'name': 'Sam’s Mac', 'platform': 'Mac'},
        'expiresAt': _expires,
        'linkId': b64u(_linkId),
      });
    });
    final claimed = await api.claim(
      token: 't',
      locator: 'K7QM',
      name: 'Mac',
      proof: _proof,
    );
    expect(claimed.hello.name, 'Sam’s iPhone');
    expect(claimed.peer.platform, 'iPhone');
    final joined = await api.join(
      locator: 'K7QM',
      hello: _hello,
      mac: _mac,
      via: LinkReadBy.typed,
      proof: _proof,
    );
    expect(joined.linkId, _linkId);
    expect(seen, ['/link/by-locator/K7QM/claim', '/link/by-locator/K7QM/join']);
  });

  test('collect reads the session, the user and the sealed grant', () async {
    final sealed = await sealToPublicKey(Uint8List(40), Uint8List(32)..[0] = 9);
    final got = await _api(
      (request) async => _json(200, {
        'token': 'new-session',
        'user': {'id': 'u1', 'email': 'sam@example.com', 'name': 'Sam'},
        'sealed': sealed.toJson(),
        'macGrant': b64u(_mac),
      }),
    ).collect(linkId: _linkId, pollToken: 'poll');
    expect(got.token, 'new-session');
    expect(got.user.email, 'sam@example.com');
    expect(got.sealed.wrapped, sealed.wrapped);
    expect(got.macGrant, _mac);
  });

  group('errors map to what the screen says', () {
    Future<LinkApiException> refused(int status, Object body) async {
      try {
        await _api(
          (_) async => _json(status, body),
        ).claim(token: 't', locator: 'K7QM', name: 'Mac', proof: _proof);
      } on LinkApiException catch (error) {
        return error;
      }
      fail('no error');
    }

    test('each code', () async {
      expect(
        (await refused(404, {'error': 'not_found'})).failure,
        LinkFailure.wrongCode,
      );
      expect(
        (await refused(409, {'error': 'second_claim'})).failure,
        LinkFailure.twoDevices,
      );
      expect(
        (await refused(410, {'error': 'expired'})).failure,
        LinkFailure.ranOut,
      );
      expect(
        (await refused(410, {'error': 'declined'})).failure,
        LinkFailure.declined,
      );
      expect(
        (await refused(429, {'error': 'too_many_today'})).failure,
        LinkFailure.tooManyToday,
      );
      expect(
        (await refused(409, {'error': 'wrong_state'})).failure,
        LinkFailure.other,
      );
      expect(
        (await refused(400, {'error': 'bad_request'})).failure,
        LinkFailure.other,
      );
      expect((await refused(503, 'down')).failure, LinkFailure.other);
      final voided = await refused(410, {
        'error': 'voided',
        'reason': 'lock_changed',
      });
      expect(voided.failure, LinkFailure.lockChanged);
      expect(voided.reason, LinkVoidReason.lockChanged);
      final limited = await refused(429, {
        'error': 'rate_limited',
        'retryAfter': 600,
      });
      expect(limited.failure, LinkFailure.tooManyTries);
      expect(limited.retryAfter, const Duration(minutes: 10));
    });

    test('no network is offline', () async {
      try {
        await _api(
          (_) async => throw http.ClientException('Failed host lookup'),
        ).create(
          linkId: _linkId,
          locator: 'K7QM',
          hello: _hello,
          macQr: _mac,
          macTyped: _mac,
          proofQr: _proof,
          proofTyped: _proof,
        );
        fail('no error');
      } on LinkApiException catch (error) {
        expect(error.failure, LinkFailure.offline);
        expect(error.unanswered, isTrue);
      }
    });

    test('a malformed answer is other, not a crash', () async {
      try {
        await _api((_) async => _json(200, {'state': 'nonsense'})).wait(
          linkId: _linkId,
          since: LinkState.open,
          auth: const PollAuth('p'),
        );
        fail('no error');
      } on LinkApiException catch (error) {
        expect(error.failure, LinkFailure.other);
      }
    });
  });

  test('a wait gets longer than the server\'s 25 s hold', () async {
    expect(
      HttpLinkApi(baseUrl: Uri.parse('https://sync.test/')).waitTimeout,
      greaterThan(const Duration(seconds: 25)),
    );
    final never = Completer<http.Response>();
    try {
      await _api(
        (_) => never.future,
        waitTimeout: const Duration(milliseconds: 50),
      ).wait(linkId: _linkId, since: LinkState.open, auth: const PollAuth('p'));
      fail('no error');
    } on LinkApiException catch (error) {
      expect(error.failure, LinkFailure.offline);
    }
  });
}
