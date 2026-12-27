import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ui/billing/talk_time_format.dart';

void main() {
  test('talk time reads in hours and minutes, rounded down', () {
    expect(talkTimeLength(Duration.zero), '0 min');
    expect(talkTimeLength(const Duration(seconds: -5)), '0 min');
    expect(talkTimeLength(const Duration(seconds: 59)), 'Less than 1 min');
    expect(talkTimeLength(const Duration(minutes: 1)), '1 min');
    expect(talkTimeLength(const Duration(minutes: 30, seconds: 59)), '30 min');
    expect(talkTimeLength(const Duration(hours: 1)), '1 h');
    expect(talkTimeLength(const Duration(minutes: 150)), '2 h 30 min');
    expect(talkTimeLength(const Duration(hours: 6, minutes: 12)), '6 h 12 min');
    expect(talkTimeLength(const Duration(hours: 10)), '10 h');
  });

  test('talk time for sale names its steps, and no month or amount Pro '
      'brings', () {
    expect(
      talkTimeAddOnDetail,
      '5 to 50 hours, in steps of 5. Added to the time you have, and kept '
      'until you use it.',
    );
  });
}
