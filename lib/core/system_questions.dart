import 'package:clock/clock.dart';

/// When the app last put one of the system's own questions: the store's
/// rating request, or the system asking leave for notifications or for the
/// device's calendars. Something the app brings up on its own, such as the
/// notice before a Pro trial ends, waits a while after one, so the two never
/// come one on top of or straight after the other.
abstract final class SystemQuestions {
  static DateTime? _last;

  /// How long something of the app's own waits after a question.
  static const Duration quietFor = Duration(minutes: 2);

  /// Puts [question], counting from as it goes out and again from its
  /// answer.
  static Future<T> ask<T>(Future<T> Function() question) async {
    _last = clock.now();
    try {
      return await question();
    } finally {
      _last = clock.now();
    }
  }

  /// Whether a question went out or came back in the last [quietFor].
  static bool get recent => within(quietFor);

  /// Whether a question went out or came back in the last [span].
  static bool within(Duration span) {
    final last = _last;
    return last != null && clock.now().difference(last) < span;
  }

  /// Forgets the last question, between tests.
  static void debugReset() => _last = null;
}
