import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Keeps the window out of screenshots, recordings and screen sharing while a
/// link code shows, where the system allows (spec §5): FLAG_SECURE on
/// Android, WDA_EXCLUDEFROMCAPTURE on Windows and sharingType none on a Mac.
/// An iPhone can't leave one view out, so it says while the screen is being
/// recorded or mirrored, and the code hides itself meanwhile. Linux has none
/// of these, and the code shows as it is.
class ScreenCapture {
  const ScreenCapture._();

  static const MethodChannel channel = MethodChannel(
    'kapynotes/screen_capture',
  );

  /// Whether the screen is being recorded or mirrored now, while held. Only
  /// an iPhone or iPad says.
  static final ValueNotifier<bool> captured = ValueNotifier(false);

  static int _holds = 0;

  static void _hold() {
    if (_holds++ == 0) unawaited(_protect(true));
  }

  static void _release() {
    if (_holds == 0) return;
    if (--_holds == 0) unawaited(_protect(false));
  }

  static Future<void> _protect(bool on) async {
    channel.setMethodCallHandler(
      on
          ? (call) async {
              if (call.method == 'captured') {
                captured.value = _holds > 0 && call.arguments == true;
              }
            }
          : null,
    );
    try {
      final now = await channel.invokeMethod<bool>('protect', on);
      captured.value = on && _holds > 0 && (now ?? false);
    } on MissingPluginException {
      // Linux, and tests: nothing keeps the code off a screenshot.
    } on PlatformException {
      // A system that refuses still shows the code.
    }
  }
}

/// Holds the window out of screenshots while it is on screen, and shows
/// [hidden] in place of [child] while an iPhone's screen is being captured.
class OffScreenshots extends StatefulWidget {
  const OffScreenshots({super.key, required this.child, required this.hidden});

  final Widget child;
  final Widget hidden;

  @override
  State<OffScreenshots> createState() => _OffScreenshotsState();
}

class _OffScreenshotsState extends State<OffScreenshots> {
  @override
  void initState() {
    super.initState();
    ScreenCapture._hold();
  }

  @override
  void dispose() {
    ScreenCapture._release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
    valueListenable: ScreenCapture.captured,
    builder: (context, captured, _) => captured ? widget.hidden : widget.child,
  );
}
