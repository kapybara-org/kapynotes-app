import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/usage_counts.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore({this.foundOnDisk = false}) : super(fileName: 'usage-test.json');

  @override
  final bool foundOnDisk;
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
  @override
  void putNow(String key, Object? value) => data[key] = value;
}

class _FakeApi implements UsageCountApi {
  final sent = <Map<String, Object>>[];
  Object? failWith;
  bool accept = true;
  Completer<bool>? hold;
  var aborted = false;

  @override
  Future<bool> send(Map<String, Object> count, {Future<void>? abort}) async {
    sent.add(count);
    unawaited(
      abort?.then((_) {
        aborted = true;
        hold?.completeError(http.RequestAbortedException());
      }),
    );
    if (failWith case final error?) throw error;
    if (hold case final hold?) return hold.future;
    return accept;
  }
}

void main() {
  late _MemoryStore store;
  late LayoutPrefs prefs;
  late _FakeApi api;
  late DateTime clock;
  var version = '1.35.23';

  UsageCounts build({Future<String> Function()? readVersion}) => UsageCounts(
    store: store,
    prefs: prefs,
    api: api,
    platform: 'macos',
    version: readVersion ?? () async => version,
    now: () => clock,
  );

  setUp(() {
    store = _MemoryStore();
    prefs = LayoutPrefs(store)..load();
    api = _FakeApi();
    clock = DateTime(2026, 12, 6, 9);
    version = '1.35.23';
  });

  test(
    'sends exactly the four fields, and nothing that names anyone',
    () async {
      // Things this device does hold, which must never ride along.
      store.data['sync.v1'] = {'deviceId': 'device-1234', 'email': 'a@b.test'};
      store.data['notes.v1'] = [
        {'id': 'note-1', 'body': 'Secret plans'},
      ];
      await build().cameForward();

      expect(api.sent, hasLength(1));
      final count = api.sent.single;
      expect(count, {
        'platform': 'macos',
        'version': '1.35.23',
        'first_open': true,
        'first_open_this_month': true,
      });
      final wire = jsonEncode(count);
      for (final private in ['device-1234', 'a@b.test', 'note-1', 'Secret']) {
        expect(wire, isNot(contains(private)));
      }
    },
  );

  test(
    'keeps only the day it last sent and whether the first open is counted',
    () async {
      await build().cameForward();
      expect(store.data[UsageCounts.storeKey], {
        'day': '2026-12-06',
        'firstOpen': false,
      });
    },
  );

  test('once a calendar day, however often the app comes forward', () async {
    final usage = build();
    await usage.cameForward();
    clock = DateTime(2026, 12, 6, 23, 59);
    await usage.cameForward();
    await usage.cameForward();
    expect(api.sent, hasLength(1));

    clock = DateTime(2026, 12, 7, 0, 1);
    await usage.cameForward();
    expect(api.sent, hasLength(2));
    expect(api.sent.last['first_open'], isFalse);
    expect(api.sent.last['first_open_this_month'], isFalse);
  });

  test('says first this month on the first count of a new month', () async {
    final usage = build();
    await usage.cameForward();
    clock = DateTime(2026, 12, 31, 20);
    await usage.cameForward();
    clock = DateTime(2027, 1, 3, 8);
    await usage.cameForward();
    expect(
      [for (final count in api.sent) count['first_open_this_month']],
      [true, false, true],
    );
  });

  test('an install from before the counts never claims a first open', () async {
    store = _MemoryStore(foundOnDisk: true);
    prefs = LayoutPrefs(store)..load();
    await build().cameForward();
    expect(api.sent.single['first_open'], isFalse);
    expect(api.sent.single['first_open_this_month'], isTrue);
  });

  test(
    'a new install counts its first open even when the first day failed',
    () async {
      api.failWith = const SocketExceptionLike();
      final usage = build();
      await usage.cameForward();
      api.failWith = null;
      clock = clock.add(const Duration(days: 1));
      await usage.cameForward();
      expect(api.sent.last['first_open'], isTrue);
    },
  );

  test('sends nothing while the switch is off', () async {
    prefs.shareUsageCounts = false;
    await build().cameForward();
    clock = clock.add(const Duration(days: 3));
    await build().cameForward();
    expect(api.sent, isEmpty);
  });

  test('turning the switch off stops a count that has not gone yet', () async {
    final versionRead = Completer<String>();
    final usage = build(readVersion: () => versionRead.future);
    final going = usage.cameForward();
    prefs.shareUsageCounts = false;
    versionRead.complete('1.35.23');
    await going;
    expect(api.sent, isEmpty);
    expect(store.data[UsageCounts.storeKey], {'day': null, 'firstOpen': true});
  });

  test('turning the switch off calls off a count on its way', () async {
    api.hold = Completer<bool>();
    final usage = build();
    final going = usage.cameForward();
    await Future<void>.delayed(Duration.zero);
    expect(api.sent, hasLength(1));
    prefs.shareUsageCounts = false;
    await going;
    expect(api.aborted, isTrue);
    expect(store.data[UsageCounts.storeKey], {'day': null, 'firstOpen': true});
  });

  test(
    'turned back on, it sends again from the next time the app comes forward',
    () async {
      prefs.shareUsageCounts = false;
      final usage = build();
      await usage.cameForward();
      prefs.shareUsageCounts = true;
      await usage.cameForward();
      expect(api.sent, hasLength(1));
    },
  );

  test(
    'offline or refused, it throws nothing, keeps nothing and queues nothing',
    () async {
      final usage = build();
      for (final fail in <void Function()>[
        () => api.failWith = const SocketExceptionLike(),
        () => api.failWith = TimeoutException('slow'),
        () {
          api.failWith = null;
          api.accept = false;
        },
      ]) {
        fail();
        await expectLater(usage.cameForward(), completes);
        expect(store.data[UsageCounts.storeKey], {
          'day': null,
          'firstOpen': true,
        });
        // Not again straight away: the next try waits out retryAfter.
        final before = api.sent.length;
        await usage.cameForward();
        expect(api.sent, hasLength(before));
        clock = clock.add(usage.retryAfter);
      }
      expect(api.sent, hasLength(3));

      api.accept = true;
      await usage.cameForward();
      expect(api.sent, hasLength(4));
      expect(store.data[UsageCounts.storeKey], {
        'day': '2026-12-06',
        'firstOpen': false,
      });
    },
  );

  test(
    'a count that never answers holds nothing up, and sends no second one',
    () async {
      api.hold = Completer<bool>();
      final usage = build();
      final first = usage.cameForward();
      await usage.cameForward().timeout(const Duration(seconds: 1));
      expect(api.sent, hasLength(1));
      api.hold!.complete(true);
      await first;
    },
  );

  test('never sends from a test run', () {
    expect(UsageCounts.allowedInThisBuild, isFalse);
  });

  test('sends only from a release build with a server, off CI', () {
    bool allowed({
      bool release = true,
      bool sync = true,
      bool usage = true,
      bool test = false,
      bool ci = false,
    }) => UsageCounts.allowedWhere(
      release: release,
      sync: sync,
      usage: usage,
      test: test,
      ci: ci,
    );
    expect(allowed(), isTrue);
    expect(allowed(release: false), isFalse, reason: 'debug or profile');
    expect(allowed(sync: false), isFalse, reason: 'KAPYNOTES_SYNC=false');
    expect(allowed(usage: false), isFalse, reason: 'KAPYNOTES_USAGE=false');
    expect(allowed(test: true), isFalse, reason: 'a test run');
    expect(allowed(ci: true), isFalse, reason: 'CI');
  });

  group('the request', () {
    test('posts the count as JSON to /usage, with no credentials', () async {
      late http.Request seen;
      final api = HttpUsageCountApi(
        baseUrl: Uri.parse('https://api.kapynotes.test/'),
        client: MockClient((request) async {
          seen = request;
          return http.Response('', 202);
        }),
      );
      final count = <String, Object>{
        'platform': 'ios',
        'version': '1.35.23',
        'first_open': false,
        'first_open_this_month': true,
      };
      expect(await api.send(count), isTrue);
      expect(seen.method, 'POST');
      expect(seen.url.toString(), 'https://api.kapynotes.test/usage');
      expect(seen.headers['content-type'], startsWith('application/json'));
      expect(
        seen.headers.keys.map((k) => k.toLowerCase()),
        isNot(contains('authorization')),
      );
      expect(
        seen.headers.keys.map((k) => k.toLowerCase()),
        isNot(contains('cookie')),
      );
      expect(seen.headers.keys.map((k) => k.toLowerCase()), [
        'content-type',
      ], reason: 'nothing rides along in a header');
      expect(jsonDecode(seen.body), count);
    });

    test('anything but 202 is a count not taken', () async {
      for (final status in [200, 400, 429, 503]) {
        final api = HttpUsageCountApi(
          baseUrl: Uri.parse('https://api.kapynotes.test/'),
          client: MockClient((_) async => http.Response('', status)),
        );
        expect(
          await api.send(const {'platform': 'ios'}),
          isFalse,
          reason: '$status',
        );
      }
    });
  });
}

class SocketExceptionLike implements Exception {
  const SocketExceptionLike();
}
