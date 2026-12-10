import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_region.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const monday24 = CalendarRegion(
    firstWeekday: DateTime.monday,
    use24Hour: true,
  );
  const sunday12 = CalendarRegion(
    firstWeekday: DateTime.sunday,
    use24Hour: false,
  );
  final thursday = DateTime(2026, 12, 10);

  test('a week starts on the region\'s first weekday', () {
    expect(monday24.weekOf(thursday), DateTime(2026, 12, 7));
    expect(sunday12.weekOf(thursday), DateTime(2026, 12, 6));
    expect(monday24.weekOf(DateTime(2026, 12, 7)), DateTime(2026, 12, 7));
    expect(sunday12.weekOf(DateTime(2026, 12, 6)), DateTime(2026, 12, 6));
    expect(monday24.weekOf(DateTime(2026, 12, 6)), DateTime(2026, 11, 30));
    expect(monday24.weekdays, [1, 2, 3, 4, 5, 6, 7]);
    expect(sunday12.weekdays, [7, 1, 2, 3, 4, 5, 6]);
  });

  test('times are written on the region\'s clock', () {
    final evening = DateTime(2026, 12, 10, 18, 40);
    final morning = DateTime(2026, 12, 10, 9, 5);
    expect(monday24.time(evening), '18:40');
    expect(monday24.time(morning), '9:05');
    expect(sunday12.time(evening), '6:40 PM');
    expect(sunday12.time(morning), '9:05 AM');
    expect(sunday12.minute(0), '12:00 AM');
    expect(sunday12.minute(12 * 60), '12:00 PM');
    expect(monday24.hour(9), '9:00');
    expect(sunday12.hour(9), '9 AM');
    expect(sunday12.hour(12), '12 PM');
    expect(
      monday24.span(DateTime(2026, 1, 1, 9, 30), DateTime(2026, 1, 1, 9, 45)),
      '9:30–9:45',
    );
    expect(
      sunday12.span(DateTime(2026, 1, 1, 11), DateTime(2026, 1, 1, 11, 45)),
      '11:00 AM–11:45 AM',
    );
  });

  group('of', () {
    tearDown(() {
      CalendarRegion.debugOverride = null;
      RegionTime.current.value = const RegionTime();
    });

    Future<CalendarRegion> regionIn(
      WidgetTester tester, {
      Locale locale = const Locale('en', 'US'),
      bool always24 = false,
    }) async {
      late CalendarRegion region;
      await tester.pumpWidget(
        MediaQuery(
          data: MediaQueryData(alwaysUse24HourFormat: always24),
          child: Localizations(
            locale: locale,
            delegates: const [
              DefaultMaterialLocalizations.delegate,
              DefaultWidgetsLocalizations.delegate,
            ],
            child: Builder(
              builder: (context) {
                region = CalendarRegion.of(context);
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      return region;
    }

    testWidgets('takes the language\'s week and the 24-hour clock where '
        'the region says nothing', (tester) async {
      expect(
        await regionIn(tester),
        const CalendarRegion(firstWeekday: DateTime.sunday, use24Hour: true),
      );
    });

    testWidgets('follows the device\'s region, and its changes', (
      tester,
    ) async {
      RegionTime.current.value = const RegionTime(
        firstWeekday: DateTime.monday,
        use24Hour: false,
      );
      expect(
        await regionIn(tester),
        const CalendarRegion(firstWeekday: DateTime.monday, use24Hour: false),
      );
      RegionTime.current.value = const RegionTime(
        firstWeekday: DateTime.saturday,
      );
      expect(
        await regionIn(tester),
        const CalendarRegion(firstWeekday: DateTime.saturday, use24Hour: true),
      );
    });

    testWidgets('a pinned region wins', (tester) async {
      CalendarRegion.debugOverride = monday24;
      expect(await regionIn(tester), monday24);
    });
  });
}
