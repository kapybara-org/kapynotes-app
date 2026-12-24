import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/model_day.dart';

void main() {
  test('a day is its weekday and its date, as people say them', () {
    expect(
      modelDay(DateTime(2026, 12, 24, 23, 59)),
      'Thursday 24 December 2026',
    );
    expect(modelDay(DateTime(2026, 12, 25)), 'Friday 25 December 2026');
    expect(modelDay(DateTime(2027, 1, 3)), 'Sunday 3 January 2027');
    expect(modelDay(DateTime(2028, 2, 29)), 'Tuesday 29 February 2028');
  });
}
