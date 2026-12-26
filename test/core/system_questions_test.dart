import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/system_questions.dart';

void main() {
  late DateTime now;
  setUp(() {
    now = DateTime(2026, 12, 26, 10);
    SystemQuestions.debugReset();
  });
  tearDown(SystemQuestions.debugReset);

  T at<T>(T Function() body) => withClock(Clock(() => now), body);

  test('quiet until a question goes out', () {
    expect(at(() => SystemQuestions.recent), isFalse);
  });

  test('counts from the question, and again from its answer', () async {
    await at(
      () => SystemQuestions.ask(() async {
        expect(SystemQuestions.recent, isTrue, reason: 'while it is up');
        now = now.add(const Duration(minutes: 10));
      }),
    );
    now = now.add(SystemQuestions.quietFor - const Duration(seconds: 1));
    expect(at(() => SystemQuestions.recent), isTrue);
    now = now.add(const Duration(seconds: 1));
    expect(at(() => SystemQuestions.recent), isFalse);
  });

  test('a question that fails still counts, and its error goes on', () async {
    await expectLater(
      at(() => SystemQuestions.ask<void>(() async => throw StateError('no'))),
      throwsStateError,
    );
    expect(at(() => SystemQuestions.recent), isTrue);
  });
}
