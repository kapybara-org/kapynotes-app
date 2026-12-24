import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/model_day.dart';

void main() {
  test('a day is its weekday and its date', () {
    expect(modelDay(DateTime(2026, 12, 24, 23, 59)), 'Thursday 2026-12-24');
    expect(modelDay(DateTime(2026, 12, 25)), 'Friday 2026-12-25');
    expect(modelDay(DateTime(2027, 1, 3)), 'Sunday 2027-01-03');
    expect(modelDay(DateTime(2028, 2, 29)), 'Tuesday 2028-02-29');
  });
}
