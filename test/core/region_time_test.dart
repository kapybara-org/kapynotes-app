import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/core/system_region.dart';
import 'package:kapy_notes/data/daily_separator.dart';
import 'package:kapy_notes/ui/notes_grouping.dart';
import 'package:kapy_notes/ui/sidebar_timestamp.dart';
import 'package:material_ui/material_ui.dart';

/// Answers the region channel's `time` with [answer], or with [error].
void answerTime(Object? answer, {Object? error}) {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemRegion.channel, (call) async {
    expect(call.method, 'time');
    if (error != null) throw error;
    return answer;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemRegion.channel, null),
  );
}

/// Shows times and weeks as [region] would until the test ends.
void useRegion(RegionTime region) {
  RegionTime.current.value = region;
  addTearDown(() => RegionTime.current.value = const RegionTime());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('read', () {
    test('takes the week start and the clock the platform gives', () async {
      answerTime({'firstWeekday': DateTime.monday, 'use24Hour': false});
      expect(
        await RegionTime.read(),
        const RegionTime(firstWeekday: DateTime.monday, use24Hour: false),
      );
    });

    test('drops whatever is out of range or the wrong kind', () async {
      for (final weekday in [0, 8, -1, '1', 1.0, null]) {
        answerTime({'firstWeekday': weekday, 'use24Hour': 'yes'});
        expect(
          await RegionTime.read(),
          const RegionTime(),
          reason: 'firstWeekday $weekday',
        );
      }
      answerTime({'firstWeekday': DateTime.sunday});
      expect(
        await RegionTime.read(),
        const RegionTime(firstWeekday: DateTime.sunday),
      );
    });

    test('a platform that will not say is no answer, not a crash', () async {
      answerTime(null);
      expect(await RegionTime.read(), const RegionTime());

      answerTime(null, error: PlatformException(code: 'nope'));
      expect(await RegionTime.read(), const RegionTime());

      // No handler at all: a platform from before the time method.
      expect(await RegionTime.read(), const RegionTime());
    });

    test('refresh publishes only a change', () async {
      addTearDown(() => RegionTime.current.value = const RegionTime());
      var told = 0;
      void count() => told++;
      RegionTime.current.addListener(count);
      addTearDown(() => RegionTime.current.removeListener(count));

      answerTime({'firstWeekday': DateTime.monday, 'use24Hour': false});
      await RegionTime.refresh();
      await RegionTime.refresh();
      expect(told, 1);
      expect(RegionTime.clock24, isFalse);

      answerTime({'firstWeekday': DateTime.monday, 'use24Hour': true});
      await RegionTime.refresh();
      expect(told, 2);
      expect(RegionTime.clock24, isTrue);
    });
  });

  group('firstWeekday', () {
    Future<int> weekStart(WidgetTester tester) async {
      late int start;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              start = firstWeekday(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      return start;
    }

    testWidgets('is Sunday, as the app has always had it, until the '
        'platform says', (tester) async {
      expect(await weekStart(tester), DateTime.sunday);
    });

    testWidgets('is the device setting once there is one', (tester) async {
      useRegion(const RegionTime(firstWeekday: DateTime.monday));
      expect(await weekStart(tester), DateTime.monday);
      useRegion(const RegionTime(firstWeekday: DateTime.saturday));
      expect(await weekStart(tester), DateTime.saturday);
    });
  });

  group('clockTime', () {
    test('is the 24-hour clock until the platform says otherwise', () {
      expect(RegionTime.clock24, isTrue);
      expect(clockTime(DateTime(2026, 11, 30, 9, 5)), '9:05');
      expect(clockTime(DateTime(2026, 11, 30, 9, 5), padHour: true), '09:05');
      expect(clockTime(DateTime(2026, 11, 30, 18, 40)), '18:40');
      expect(clockTime(DateTime(2026, 11, 30)), '0:00');
    });

    test('writes the 12-hour clock with AM and PM after a plain space', () {
      useRegion(const RegionTime(use24Hour: false));
      expect(clockTime(DateTime(2026, 11, 30, 9, 12)), '9:12 AM');
      expect(
        clockTime(DateTime(2026, 11, 30, 9, 12), padHour: true),
        '9:12 AM',
      );
      expect(clockTime(DateTime(2026, 11, 30, 18, 40)), '6:40 PM');
      expect(clockTime(DateTime(2026, 11, 30)), '12:00 AM');
      expect(clockTime(DateTime(2026, 11, 30, 12)), '12:00 PM');
      expect(clockTime(DateTime(2026, 11, 30, 23, 59)), '11:59 PM');
    });

    test('every time the list and a note write follows it', () {
      useRegion(const RegionTime(use24Hour: false));
      final at = DateTime(2026, 11, 30, 18, 40);
      DateTime same(DateTime value) => value;

      expect(SidebarTimestamp.clock(at), '6:40 PM');
      expect(
        SidebarTimestamp.format(at, displayTime: same),
        '30 Nov 2026 · 6:40 PM',
      );
      expect(
        SidebarTimestamp.glance(
          at,
          now: DateTime(2026, 11, 30, 20),
          displayTime: same,
          today: true,
        ),
        'Today, 6:40 PM',
      );
      final separator = DailySeparator.line(at, displayTime: same);
      expect(separator, '// ─ 30 Nov · 6:40 PM ─');
      expect(DailySeparator.isLine(separator), isTrue);
    });
  });
}
