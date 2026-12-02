import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// A recording as the phone shows it outside the app: its name, as its card
/// shows it, and the note a tap on the finished notice opens, or null where
/// no note may be opened from outside.
typedef NoiseRecording = ({String name, String? noteId});

/// Keeps a run of Remove noise going while the app is out of sight, and shows
/// it there.
///
/// On Android a foreground service holds the app up, with a notification
/// that names the recording and says how far along it is, and says so when
/// it is done. On the iPhone a continued processing task does the same with
/// the system's own progress from iOS 26, and a background task before it;
/// the end is told by a notification only where the person already allows
/// them. Nowhere else: a computer does not stop an app it cannot see.
class NoiseBackground {
  NoiseBackground({required this.describe});

  static const MethodChannel _channel = MethodChannel(
    'kapynotes/noise_background',
  );

  final NoiseRecording Function(String hash) describe;

  /// A run of [hash] has started. [asked] is whether the person did
  /// something just now that started it, which the iPhone's continued
  /// processing needs; a run picked up at launch did not.
  Future<void> begin(String hash, {required bool asked}) {
    final recording = describe(hash);
    return _call('begin', {
      'hash': hash,
      'name': recording.name,
      'note': recording.noteId,
      'asked': asked,
    });
  }

  /// [fraction] of the way through, from 0 to 1.
  Future<void> progress(String hash, double fraction) =>
      _call('progress', {'hash': hash, 'percent': (fraction * 100).floor()});

  /// The run is over. [removed] says the copy was made, which is told by a
  /// notification only while the app is out of sight: in front, the card and
  /// the toast already say so.
  Future<void> end(String hash, {required bool removed}) {
    final recording = describe(hash);
    final away =
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed;
    return _call('end', {
      'hash': hash,
      'removed': removed,
      'notify': removed && away,
      'name': recording.name,
      'note': recording.noteId,
    });
  }

  Future<void> _call(String method, Map<String, Object?> arguments) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } catch (error) {
      debugPrint('KapyNotes: noise removal could not tell the system: $error');
    }
  }
}
