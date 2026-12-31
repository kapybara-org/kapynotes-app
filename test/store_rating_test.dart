import 'dart:async';

import 'package:clock/clock.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/permissions.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/system_questions.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/store_rating.dart';
import 'package:kapy_notes/data/store_updates.dart';
import 'package:kapy_notes/notify/reminder_scheduler.dart';

import 'calendar/calendar_fakes.dart' as calendars;
import 'notify/fakes.dart' as reminders;

class _Store extends LocalStore {
  _Store() : super(fileName: 'store-rating-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

/// The day before the tests' today, when this phone first opened the app.
final _firstDay = DateTime(2026, 12, 23, 9);
final _today = DateTime(2026, 12, 24, 10);

/// A phone's rating, with what it asks the store written down in [requests].
class _Phone {
  _Phone(
    FakeAsync async, {
    this.version = '1.35.53',
    bool reviewable = true,
    _Store? store,
  }) : store = store ?? _Store() {
    rating = StoreRating(
      this.store,
      calm: () => calm,
      version: () async => version,
      reviewable: () async => reviewable,
      request: () async => requests.add(clock.now()),
    );
    addTearDown(rating.dispose);
  }

  final _Store store;
  late final StoreRating rating;
  String version;
  bool calm = true;
  final List<DateTime> requests = [];

  /// The app in front for long enough that nothing is at launch.
  void settled(FakeAsync async) {
    rating.foreground();
    async.elapse(StoreRating.awakeFor);
  }
}

/// Runs [body] on a phone, at [start], with the app first opened on
/// [_firstDay].
void _onPhone(
  void Function(FakeAsync async, _Phone phone) body, {
  DateTime? start,
  TargetPlatform platform = TargetPlatform.iOS,
  bool reviewable = true,
  String version = '1.35.53',
}) {
  AppPlatform.debugTargetPlatformOverride = platform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  fakeAsync((async) {
    final store = _Store();
    withClock(Clock.fixed(_firstDay), () {
      StoreRating(store, calm: () => true).foreground();
    });
    final phone = _Phone(
      async,
      store: store,
      reviewable: reviewable,
      version: version,
    );
    body(async, phone);
    async.flushMicrotasks();
  }, initialTime: start ?? _today);
}

void _waitOut(FakeAsync async) {
  async.elapse(StoreRating.lookEvery * 2);
  async.flushMicrotasks();
}

/// A good moment waiting as [question] goes out and is answered. When the
/// system [asks], the moment is let go and nothing comes up for ten minutes
/// from the answer, after which a new moment asks again. When it doesn't, the
/// moment asks as usual.
void _momentAround(Future<void> Function() question, {required bool asks}) {
  _onPhone((async, phone) {
    phone.settled(async);
    phone.rating.recapOpened();
    expect(phone.rating.waiting, isTrue);
    unawaited(question());
    async.flushMicrotasks();
    final answered = clock.now();
    _waitOut(async);
    if (!asks) {
      expect(phone.requests, hasLength(1));
      return;
    }
    expect(phone.rating.waiting, isFalse, reason: 'the moment is let go');
    async.elapse(StoreRating.awakeFor);
    expect(phone.requests, isEmpty);

    async.elapse(
      answered
          .add(const Duration(minutes: 10))
          .subtract(const Duration(seconds: 1))
          .difference(clock.now()),
    );
    phone.rating.recapOpened();
    _waitOut(async);
    expect(phone.requests, isEmpty, reason: 'still within the quiet');

    phone.rating.recapOpened();
    _waitOut(async);
    expect(phone.requests, hasLength(1));
  });
}

void main() {
  test('Not now after a call also holds back the native prompt for a week', () {
    _onPhone((async, phone) {
      phone.settled(async);
      StoreRating.notNow(phone.store);
      async.elapse(const Duration(days: 6));
      phone.rating.recapOpened();
      _waitOut(async);
      expect(phone.requests, isEmpty);
      async.elapse(const Duration(days: 1));
      phone.rating.recapOpened();
      _waitOut(async);
      expect(phone.requests, hasLength(1));
    });
  });

  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(SystemQuestions.debugReset);
  tearDown(SystemQuestions.debugReset);

  group('a good moment', () {
    test('is the third finished summary, and each one after it', () {
      _onPhone((async, phone) {
        phone.settled(async);
        phone.rating.summaryFinished();
        phone.rating.summaryFinished();
        _waitOut(async);
        expect(phone.requests, isEmpty);
        expect(phone.rating.summaries, 2);

        phone.rating.summaryFinished();
        _waitOut(async);
        expect(phone.requests, hasLength(1));
      });
    });

    test("quiets the app's own notices for a while after it asks", () {
      SystemQuestions.debugReset();
      addTearDown(SystemQuestions.debugReset);
      _onPhone((async, phone) {
        phone.settled(async);
        for (var i = 0; i < 3; i++) {
          phone.rating.summaryFinished();
        }
        expect(SystemQuestions.recent, isFalse);
        _waitOut(async);
        expect(phone.requests, hasLength(1));
        expect(SystemQuestions.recent, isTrue);
        async.elapse(SystemQuestions.quietFor);
        expect(SystemQuestions.recent, isFalse);
      });
    });

    test('is a fifth different day with a note', () {
      _onPhone((async, phone) {
        phone.settled(async);
        phone.rating.writingDays(3);
        phone.rating.writingDays(4);
        _waitOut(async);
        expect(phone.requests, isEmpty);

        phone.rating.writingDays(5);
        _waitOut(async);
        expect(phone.requests, hasLength(1));
      });
    });

    test('is a new day for somebody who already wrote on five, but not the '
        'count read as the app opens', () {
      _onPhone((async, phone) {
        phone.settled(async);
        phone.rating.writingDays(40);
        phone.rating.writingDays(40);
        _waitOut(async);
        expect(phone.requests, isEmpty);

        phone.rating.writingDays(41);
        _waitOut(async);
        expect(phone.requests, hasLength(1));
      });
    });

    test('is a recap opened', () {
      _onPhone((async, phone) {
        phone.settled(async);
        phone.rating.recapOpened();
        _waitOut(async);
        expect(phone.requests, hasLength(1));
      });
    });

    test('asks the same on Android', () {
      _onPhone(platform: TargetPlatform.android, (async, phone) {
        phone.settled(async);
        phone.rating.recapOpened();
        _waitOut(async);
        expect(phone.requests, hasLength(1));
      });
    });
  });

  group('after the system asks leave', () {
    test('for notifications, as a reminder is first set, a waiting moment '
        'is let go and nothing comes up for ten minutes', () {
      _momentAround(asks: true, () async {
        final scheduler = ReminderScheduler(
          host: reminders.FakeHost(),
          store: reminders.MemoryStore(),
          read: () => const [],
        );
        await scheduler.askPermission();
        scheduler.dispose();
      });
    });

    test('but once it has asked for notifications, setting another reminder '
        'asks nothing and leaves the moment', () {
      final host = reminders.FakeHost();
      final store = reminders.MemoryStore();
      _momentAround(asks: false, () async {
        final scheduler = ReminderScheduler(
          host: host,
          store: store,
          read: () => const [],
        );
        await scheduler.askPermission();
        SystemQuestions.debugReset();
        await scheduler.askPermission();
        scheduler.dispose();
      });
      expect(host.asked, 1);
    });

    test("for the device's calendars, as they are turned on, a waiting "
        'moment is let go and nothing comes up for ten minutes', () {
      final device = calendars.FakeDeviceCalendar();
      _momentAround(asks: true, () async {
        final source = calendars.fakeSource(
          keychain: calendars.MemorySecureStore(),
          device: device,
        );
        await source.setDeviceCalendars(true);
        source.dispose();
      });
      expect(device.requests, 1);
    });

    test("but calendars the system already allowed ask nothing, and leave "
        'the moment', () {
      final device = calendars.FakeDeviceCalendar(
        access: PermissionState.allowed,
      );
      _momentAround(asks: false, () async {
        final source = calendars.fakeSource(
          keychain: calendars.MemorySecureStore(),
          device: device,
        );
        await source.setDeviceCalendars(true);
        source.dispose();
      });
      expect(device.requests, 0);
    });

    test('that went wrong, the same', () {
      _momentAround(
        asks: true,
        () => SystemQuestions.ask<void>(
          () async => throw StateError('no'),
        ).onError<StateError>((error, stack) {}),
      );
    });

    test('a moment that comes during the quiet is let go too', () {
      _onPhone((async, phone) {
        phone.settled(async);
        unawaited(SystemQuestions.ask(() async {}));
        async.elapse(const Duration(minutes: 5));
        phone.rating.recapOpened();
        expect(phone.rating.waiting, isFalse);
        async.elapse(StoreRating.momentLasts);
        expect(phone.requests, isEmpty);
      });
    });
  });

  group('never', () {
    test('as the app opens: it waits until the app has been in front a '
        'while', () {
      _onPhone((async, phone) {
        phone.rating.foreground();
        phone.rating.recapOpened();
        async.elapse(StoreRating.awakeFor - const Duration(seconds: 1));
        expect(phone.requests, isEmpty);
        _waitOut(async);
        expect(phone.requests, hasLength(1));
      });
    });

    test('as the app comes back from behind others', () {
      _onPhone((async, phone) {
        phone.settled(async);
        phone.rating.background();
        phone.rating.foreground();
        phone.rating.recapOpened();
        async.elapse(const Duration(seconds: 10));
        expect(phone.requests, isEmpty);
      });
    });

    test('on the first day', () {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      fakeAsync((async) {
        final phone = _Phone(async);
        phone.settled(async);
        phone.rating.recapOpened();
        _waitOut(async);
        expect(phone.requests, isEmpty);

        async.elapse(const Duration(days: 1));
        phone.settled(async);
        phone.rating.recapOpened();
        _waitOut(async);
        expect(phone.requests, hasLength(1));
      }, initialTime: _today);
    });

    test('while the first-run steps are still due', () {
      _onPhone((async, phone) {
        phone.store.data[Onboarding.setupKey] = false;
        phone.settled(async);
        phone.rating.recapOpened();
        _waitOut(async);
        expect(phone.requests, isEmpty);

        Onboarding(phone.store).markSetupDone();
        phone.rating.recapOpened();
        _waitOut(async);
        expect(phone.requests, hasLength(1));
      });
    });

    test('while something is in the way, such as typing, recording or a '
        'sheet: it waits for it to go', () {
      _onPhone((async, phone) {
        phone.settled(async);
        phone.calm = false;
        phone.rating.recapOpened();
        async.elapse(const Duration(minutes: 3));
        expect(phone.requests, isEmpty);
        expect(phone.rating.waiting, isTrue);

        phone.calm = true;
        _waitOut(async);
        expect(phone.requests, hasLength(1));
      });
    });

    test('when something comes in the way while the store says whether it '
        'can rate this copy', () {
      _onPhone((async, phone) {
        final answer = Completer<bool>();
        final rating = StoreRating(
          phone.store,
          calm: () => phone.calm,
          version: () async => phone.version,
          reviewable: () => answer.future,
          request: () async => phone.requests.add(clock.now()),
        );
        addTearDown(rating.dispose);
        rating.foreground();
        async.elapse(StoreRating.awakeFor);
        rating.recapOpened();
        _waitOut(async);
        phone.calm = false;
        answer.complete(true);
        async.flushMicrotasks();
        expect(phone.requests, isEmpty);
        expect(rating.asked, isEmpty);
      });
    });

    test('once the moment has gone by', () {
      _onPhone((async, phone) {
        phone.settled(async);
        phone.calm = false;
        phone.rating.recapOpened();
        async.elapse(StoreRating.momentLasts + StoreRating.lookEvery);
        expect(phone.rating.waiting, isFalse);
        phone.calm = true;
        _waitOut(async);
        expect(phone.requests, isEmpty);
      });
    });

    test('once the app has gone behind others', () {
      _onPhone((async, phone) {
        phone.settled(async);
        phone.calm = false;
        phone.rating.recapOpened();
        phone.rating.background();
        phone.calm = true;
        phone.settled(async);
        expect(phone.requests, isEmpty);
      });
    });

    test('within a day of an error or a message about paying', () {
      _onPhone((async, phone) {
        phone.settled(async);
        phone.rating.holdBack();
        phone.rating.recapOpened();
        _waitOut(async);
        expect(phone.requests, isEmpty);

        async.elapse(const Duration(hours: 23));
        phone.rating.recapOpened();
        _waitOut(async);
        expect(phone.requests, isEmpty);

        async.elapse(const Duration(hours: 1));
        phone.rating.recapOpened();
        _waitOut(async);
        expect(phone.requests, hasLength(1));
      });
    });

    test('after an error that comes while a moment waits', () {
      _onPhone((async, phone) {
        phone.settled(async);
        phone.calm = false;
        phone.rating.recapOpened();
        async.elapse(const Duration(seconds: 5));
        phone.rating.holdBack();
        expect(phone.rating.waiting, isFalse);
        phone.calm = true;
        _waitOut(async);
        expect(phone.requests, isEmpty);
      });
    });

    test('twice for the same version', () {
      _onPhone((async, phone) {
        phone.settled(async);
        phone.rating.recapOpened();
        _waitOut(async);
        expect(phone.requests, hasLength(1));

        async.elapse(const Duration(days: 60));
        phone.rating.recapOpened();
        _waitOut(async);
        expect(phone.requests, hasLength(1));

        phone.version = '1.35.54';
        phone.rating.recapOpened();
        _waitOut(async);
        expect(phone.requests, hasLength(2));
      });
    });

    test('more than twice a year', () {
      _onPhone((async, phone) {
        for (final version in ['1.35.53', '1.36.0', '1.37.0']) {
          phone.version = version;
          phone.settled(async);
          phone.rating.recapOpened();
          _waitOut(async);
          async.elapse(const Duration(days: 100));
        }
        expect(phone.requests, hasLength(2));

        // A year after the first, there is room for one more.
        async.elapse(const Duration(days: 66));
        phone.version = '1.38.0';
        phone.settled(async);
        phone.rating.recapOpened();
        _waitOut(async);
        expect(phone.requests, hasLength(3));
        expect(phone.rating.asked.map((ask) => ask.version), [
          '1.36.0',
          '1.38.0',
        ]);
      });
    });

    test('from a test build the store would not rate', () {
      _onPhone(reviewable: false, (async, phone) {
        phone.settled(async);
        phone.rating.recapOpened();
        _waitOut(async);
        expect(phone.requests, isEmpty);
        // Nothing was spent.
        expect(phone.rating.asked, isEmpty);
      });
    });

    test('on a computer', () {
      for (final platform in [
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        _onPhone(platform: platform, (async, phone) {
          phone.settled(async);
          phone.rating.recapOpened();
          phone.rating.summaryFinished();
          _waitOut(async);
          expect(phone.requests, isEmpty, reason: '$platform');
        });
      }
    });
  });

  group('a clock set back', () {
    test('still counts a request made at the later time, from now', () {
      _onPhone((async, phone) {
        // Asked while the clock read September 2027.
        phone.store.data[StoreRating.storeKey] = {
          ...phone.store.data[StoreRating.storeKey]! as Map<String, Object?>,
          'asked': [
            {
              'at': DateTime(2027, 9, 1).toIso8601String(),
              'version': '1.35.52',
            },
            {
              'at': DateTime(2027, 9, 2).toIso8601String(),
              'version': '1.35.51',
            },
          ],
        };
        phone.settled(async);
        phone.rating.recapOpened();
        _waitOut(async);
        // Both still count: neither lapses nor waits until 2028.
        expect(phone.requests, isEmpty);
        expect(
          phone.rating.asked.every((ask) => !ask.at.isAfter(clock.now())),
          isTrue,
        );

        async.elapse(StoreRating.year);
        phone.settled(async);
        phone.rating.recapOpened();
        _waitOut(async);
        expect(phone.requests, hasLength(1));
      });
    });

    test('keeps an error a day from now, not from the later time', () {
      _onPhone((async, phone) {
        phone.store.data[StoreRating.storeKey] = {
          ...phone.store.data[StoreRating.storeKey]! as Map<String, Object?>,
          'trouble': DateTime(2028, 1, 1).toIso8601String(),
        };
        phone.settled(async);
        phone.rating.recapOpened();
        _waitOut(async);
        expect(phone.requests, isEmpty);

        async.elapse(StoreRating.quietAfterTrouble);
        phone.settled(async);
        phone.rating.recapOpened();
        _waitOut(async);
        expect(phone.requests, hasLength(1));
      });
    });

    test('takes a first day ahead of it as today', () {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      fakeAsync((async) {
        final store = _Store();
        withClock(Clock.fixed(DateTime(2027, 3, 1)), () {
          StoreRating(store, calm: () => true).foreground();
        });
        final phone = _Phone(async, store: store);
        phone.settled(async);
        phone.rating.recapOpened();
        _waitOut(async);
        expect(phone.requests, isEmpty);

        async.elapse(const Duration(days: 1));
        phone.settled(async);
        phone.rating.recapOpened();
        _waitOut(async);
        expect(phone.requests, hasLength(1));
      }, initialTime: _today);
    });
  });

  test('keeps only a count and dates on the device', () {
    _onPhone((async, phone) {
      phone.settled(async);
      for (var i = 0; i < 3; i++) {
        phone.rating.summaryFinished();
      }
      phone.rating.holdBack();
      async.elapse(const Duration(days: 2));
      phone.rating.recapOpened();
      phone.settled(async);
      _waitOut(async);
      expect(phone.requests, hasLength(1));
      final kept = phone.store.data[StoreRating.storeKey]! as Map;
      expect(kept.keys.toSet(), {'summaries', 'firstDay', 'trouble', 'asked'});
      expect(kept['summaries'], 3);
      expect(kept['asked'], [
        {'at': phone.requests.single.toIso8601String(), 'version': '1.35.53'},
      ]);
    });
  });

  test('a store that fails the request still counts it', () {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    fakeAsync((async) {
      final store = _Store();
      withClock(Clock.fixed(_firstDay), () {
        StoreRating(store, calm: () => true).foreground();
      });
      var tries = 0;
      final rating = StoreRating(
        store,
        calm: () => true,
        version: () async => '1.35.53',
        reviewable: () async => true,
        request: () async {
          tries++;
          throw StateError('Play could not');
        },
      );
      addTearDown(rating.dispose);
      rating.foreground();
      async.elapse(StoreRating.awakeFor);
      rating.recapOpened();
      _waitOut(async);
      rating.recapOpened();
      _waitOut(async);
      expect(tries, 1);
      expect(rating.asked, hasLength(1));
    }, initialTime: _today);
  });

  test('a debug build never reaches the store', () {
    final calls = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(StoreUpdates.channel, (call) async {
      calls.add(call.method);
      return true;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(StoreUpdates.channel, null),
    );
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    fakeAsync((async) {
      final store = _Store();
      withClock(Clock.fixed(_firstDay), () {
        StoreRating(store, calm: () => true).foreground();
      });
      final rating = StoreRating(
        store,
        calm: () => true,
        version: () async => '1.35.53',
      );
      addTearDown(rating.dispose);
      rating.foreground();
      async.elapse(StoreRating.awakeFor);
      rating.recapOpened();
      _waitOut(async);
      expect(calls, isEmpty);
      expect(rating.asked, isEmpty);
    }, initialTime: _today);
  });
}
