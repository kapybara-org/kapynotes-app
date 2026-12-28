import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// The haptics the app asks the phone for from here on, as Flutter's
/// platform channel names them ('HapticFeedbackType.lightImpact' and so
/// on), with HapticFeedback.vibrate's plain call, Android's long press, as
/// 'long press'. [busy] is Android's answer to whether a call or a
/// recording has the audio; null leaves the question unanswered, as a
/// platform without it does.
List<String> listenForHaptics({bool? busy}) {
  final played = <String>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'HapticFeedback.vibrate') {
      played.add(call.arguments as String? ?? 'long press');
    }
    return null;
  });
  const quiet = MethodChannel('kapynotes/haptics');
  messenger.setMockMethodCallHandler(
    quiet,
    busy == null ? null : (call) async => call.method == 'busy' ? busy : null,
  );
  addTearDown(() {
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    messenger.setMockMethodCallHandler(quiet, null);
  });
  return played;
}

/// What [listenForHaptics] lists for each pattern.
abstract final class Felt {
  static const light = 'HapticFeedbackType.lightImpact';
  static const medium = 'HapticFeedbackType.mediumImpact';
  static const selection = 'HapticFeedbackType.selectionClick';
  static const success = 'HapticFeedbackType.successNotification';
  static const error = 'HapticFeedbackType.errorNotification';
  static const longPress = 'long press';
}
