import 'package:flutter_test/flutter_test.dart';

/// How many of a second's refreshes at 120 Hz found a frame asked for: about
/// 120 for something drawn smoothly, and one a step for something that moves
/// in steps.
Future<int> framesAskedForInASecond(WidgetTester tester) async {
  var asked = 0;
  for (var i = 0; i < 120; i++) {
    if (tester.binding.hasScheduledFrame) asked++;
    await tester.pump(const Duration(microseconds: 8333));
  }
  return asked;
}
