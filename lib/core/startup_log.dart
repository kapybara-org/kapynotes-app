import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'platform.dart';

/// Marks a stage of start-up in the Windows runner's start-up log, beside the
/// notes in the app's own folder (windows/runner/startup_log.h), and in a
/// Mac debug build's, which tool/ci/mac_login_launch.sh reads
/// (macos/Runner/MainFlutterWindow.swift, StartupMarks).
///
/// Stage names only: the runner writes nothing that is not a short name made
/// of a-z, 0-9 and "-", so nothing a person wrote can reach the file.
class StartupLog {
  const StartupLog._();

  static const MethodChannel channel = MethodChannel('kapynotes/startup_log');

  /// Never waits and never throws: a log that cannot be written must not be
  /// the reason a launch stalls.
  static void mark(String stage) {
    if (!AppPlatform.isWindows && !(kDebugMode && AppPlatform.isMacOS)) {
      return;
    }
    unawaited(
      channel
          .invokeMethod<void>('mark', stage)
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }
}
