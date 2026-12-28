import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding;

import 'platform.dart';

/// The patterns the phone's own controls use, by what they mean. A hold is
/// one of its own: medium on the iPhone, and on Android its long press,
/// the system's pattern for exactly that.
enum _Feel { light, medium, hold, selection, success, error }

/// Every haptic the app plays, named for what the finger just did, so one
/// action feels the same wherever it happens (handoffs/KAP-1056/haptics.md).
///
/// Phones only. Never with Settings' switch off ([on]), during a call, or
/// while the microphone is open: Android is asked first, since its buzz
/// would be recorded, and the iPhone mutes them there itself. The phone's
/// own setting still wins on both. The Mac's trackpad gets one thing, an
/// alignment while a carried thing reaches a new place; Windows, Linux and
/// an iPad (which has no haptics) get nothing.
abstract final class Haptics {
  /// Settings' switch, on until it's turned off.
  static bool on = true;

  static const MethodChannel _channel = MethodChannel('kapynotes/haptics');

  /// A to-do's box ticked.
  static void ticked() => _play(_Feel.light);

  /// A to-do's box unticked: a correction, smaller than the tick.
  static void unticked() => _play(_Feel.selection);

  /// A row swiped past the point where letting go acts, or back.
  static void swipePassed() => _play(_Feel.light);

  /// A hold that opened a menu, or selected a word in a note.
  static void held() => _play(_Feel.hold);

  /// A hold that picked something up to carry.
  static void pickedUp() => _play(_Feel.hold);

  /// Something carried reached a new place it can land.
  static void movedOver() {
    if (AppPlatform.isMacOS) {
      unawaited(_align());
      return;
    }
    _play(_Feel.selection);
  }

  /// Something carried let go where it lands.
  static void dropped() => _play(_Feel.light);

  /// A value moved a step under the finger: the talk-time ruler, the week
  /// strip turning to another week.
  static void stepped() => _play(_Feel.selection);

  /// The talk-time ruler reached either end.
  static void reachedEnd() => _play(_Feel.medium);

  /// An on/off switch turned.
  static void switched() => _play(_Feel.light);

  /// Kapy AI's first words for a question just sent, with the app in front.
  static void answerStarted() => _play(_Feel.light, inFront: true);

  /// Something that took time came out right: an import, a share, a link
  /// between devices, a PIN.
  static void succeeded() => _play(_Feel.success);

  /// A PIN that was wrong.
  static void failed() => _play(_Feel.error);

  static void _play(_Feel feel, {bool inFront = false}) {
    if (!on || !AppPlatform.isMobile) return;
    if (inFront && !_inFront) return;
    if (AppPlatform.isIOS) {
      unawaited(_feel(feel));
    } else if (AppPlatform.isAndroid) {
      unawaited(_whenQuiet(feel));
    }
  }

  static bool get _inFront => switch (WidgetsBinding.instance.lifecycleState) {
    null || AppLifecycleState.resumed => true,
    _ => false,
  };

  static Future<void> _whenQuiet(_Feel feel) async {
    if (await _busy()) return;
    await _feel(feel);
  }

  /// Whether a call or a recording has the phone's audio: Android's audio
  /// mode and its active recordings, which need no permission to read.
  static Future<bool> _busy() async {
    try {
      return await _channel.invokeMethod<bool>('busy') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  static Future<void> _feel(_Feel feel) => switch (feel) {
    _Feel.light => HapticFeedback.lightImpact(),
    _Feel.medium => HapticFeedback.mediumImpact(),
    _Feel.hold when AppPlatform.isAndroid => HapticFeedback.vibrate(),
    _Feel.hold => HapticFeedback.mediumImpact(),
    _Feel.selection => HapticFeedback.selectionClick(),
    _Feel.success => HapticFeedback.successNotification(),
    _Feel.error => HapticFeedback.errorNotification(),
  };

  /// Apple's alignment on the Mac's trackpad, which only a finger on it
  /// feels (MainFlutterWindow.swift).
  static Future<void> _align() async {
    if (!on) return;
    try {
      await _channel.invokeMethod<void>('align');
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }
}
