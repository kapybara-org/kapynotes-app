import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/sync/device_name.dart';
import 'package:kapy_notes/sync/key_bundle.dart';
import 'package:kapy_notes/sync/sync_api.dart';
import 'package:kapy_notes/ui/account/sync_pane.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final requests = <http.Request>[];
  HttpSyncApi api(http.Response Function() answer) => HttpSyncApi(
    baseUrl: Uri.parse('https://sync.test/'),
    token: () async => 'token',
    deviceId: 'devices-test',
    client: MockClient((request) async {
      requests.add(request);
      return answer();
    }),
    timeout: const Duration(milliseconds: 200),
  );
  http.Response json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  setUp(requests.clear);

  group('GET /keys/devices', () {
    test('reads each device in the order the server sent', () async {
      final devices = await api(
        () => json({
          'devices': [
            {
              'name': 'Sam’s MacBook Pro',
              'platform': 'macos',
              'lastSeenAt': '2026-12-07T04:00:00.000Z',
              'current': true,
            },
            {
              'name': null,
              'platform': 'ios',
              'lastSeenAt': '2026-12-01T10:00:00.000Z',
              'current': false,
            },
            {
              'name': 'Desk PC',
              'platform': null,
              'lastSeenAt': '2026-12-06T23:00:00.000Z',
              'current': false,
            },
          ],
        }),
      ).fetchDevices();

      expect(requests.single.method, 'GET');
      expect(requests.single.url.path, '/keys/devices');
      expect(requests.single.headers['authorization'], 'Bearer token');
      expect(devices, hasLength(3));
      // The server puts this device first and the rest by last seen; the
      // list keeps that order, never re-sorting by date.
      expect(
        [for (final d in devices!) d.name],
        ['Sam’s MacBook Pro', null, 'Desk PC'],
      );
      expect([for (final d in devices) d.current], [true, false, false]);
      expect([for (final d in devices) d.platform], ['macos', 'ios', null]);
      expect(devices.first.lastSeenAt, DateTime.utc(2026, 12, 7, 4).toLocal());
    });

    test('an old server without the route is no list, not an error', () async {
      for (final answer in <http.Response Function()>[
        // Hono's own answer to a route it doesn't have.
        () => http.Response('404 Not Found', 404),
        () => json({'error': 'not-found'}, 404),
        () => json({'error': 'method-not-allowed'}, 405),
      ]) {
        expect(await api(answer).fetchDevices(), isNull);
      }
    });

    test('a body that is not a list of devices is no list', () async {
      for (final answer in <http.Response Function()>[
        () => http.Response('<html>proxy</html>', 200),
        () => json({}),
        () => json({'devices': 'all of them'}),
        () => json([1, 2, 3]),
      ]) {
        expect(await api(answer).fetchDevices(), isNull);
      }
    });

    test('a malformed device is skipped, and the rest still show', () async {
      final devices = await api(
        () => json({
          'devices': [
            'a string',
            {'name': 'No date', 'platform': 'macos', 'current': false},
            {'name': 'Bad date', 'lastSeenAt': 'yesterday', 'current': false},
            {
              'name': '  Phone  ',
              'platform': 'toaster',
              'lastSeenAt': '2026-12-06T23:00:00.000Z',
              'current': 'yes',
            },
          ],
        }),
      ).fetchDevices();
      expect(devices, hasLength(1));
      expect(devices!.single.name, 'Phone');
      expect(devices.single.platform, isNull);
      expect(devices.single.current, isFalse);
    });

    test('a blank name is no name', () {
      final device = SyncDevice.fromJson({
        'name': '   ',
        'platform': 'windows',
        'lastSeenAt': '2026-12-06T23:00:00.000Z',
        'current': false,
      });
      expect(device!.name, isNull);
    });

    test('offline and signed out are still errors for the caller', () async {
      await expectLater(
        api(() => throw http.ClientException('down')).fetchDevices(),
        throwsA(isA<SyncTransientException>()),
      );
      await expectLater(
        api(() => http.Response('', 401)).fetchDevices(),
        throwsA(isA<SyncAuthException>()),
      );
    });
  });

  group('seenAgo', () {
    final now = DateTime(2026, 12, 7, 15, 30);
    test('is coarse', () {
      expect(
        seenAgo(now.subtract(const Duration(seconds: 20)), now: now),
        'Just now',
      );
      expect(
        seenAgo(now.subtract(const Duration(minutes: 12)), now: now),
        '12 min ago',
      );
      expect(
        seenAgo(now.subtract(const Duration(hours: 2)), now: now),
        '2 hr ago',
      );
      expect(seenAgo(DateTime(2026, 12, 6, 23), now: now), 'Yesterday');
      expect(seenAgo(DateTime(2026, 12, 3, 9), now: now), '4 days ago');
      expect(seenAgo(DateTime(2026, 11, 2, 9), now: now), '2 Nov');
      expect(seenAgo(DateTime(2025, 11, 2, 9), now: now), '2 Nov 2025');
    });
  });

  testWidgets('each device shows its mark, its name as plain text with no '
      'direction marks, and when it was last seen; this one says so', (
    tester,
  ) async {
    final now = DateTime(2026, 12, 7, 15, 30);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: DevicesGroup(
            now: now,
            devices: [
              SyncDevice(
                name: 'MacBook Pro',
                platform: 'macos',
                lastSeenAt: now,
                current: true,
              ),
              SyncDevice(
                name: '<b>iPhone</b> \u202Eevil',
                platform: 'ios',
                lastSeenAt: now.subtract(const Duration(hours: 2)),
              ),
              SyncDevice(
                platform: 'windows',
                lastSeenAt: DateTime(2026, 12, 6, 20),
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.text('Devices'), findsOneWidget);
    expect(find.text('MacBook Pro'), findsOneWidget);
    expect(find.text('This $thisDeviceKind'), findsOneWidget);
    expect(find.text('<b>iPhone</b> evil'), findsOneWidget);
    expect(find.textContaining('\u202E'), findsNothing);
    expect(find.text('2 hr ago'), findsOneWidget);
    expect(find.text('Windows PC'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    // Server order, row by row.
    final rows = [
      for (var index = 0; index < 3; index++)
        tester.getTopLeft(find.byKey(ValueKey('device-$index'))).dy,
    ];
    expect(rows, orderedEquals([...rows]..sort()));
  });
}
