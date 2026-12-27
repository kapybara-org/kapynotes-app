import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/window_chrome.dart';
import 'package:kapy_notes/data/layout_prefs.dart';

import 'support/no_network.dart';

/// Every test in this directory runs with [blockNetwork], except the live
/// suite (`--tags live`), which has a token in the environment to reach the
/// deployed server on purpose. Each runs at UTC, whatever the machine's time
/// zone, so a plain number's currency does not follow it. Each starts on an
/// iPhone-sized screen, so a phone reads as a phone; a test of a tablet sets
/// `tester.view.display.size` too, since the device word goes by the screen.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  LayoutPrefs.debugUtcOffset = () => Duration.zero;
  setUp(_phoneScreen);
  // A Mac's pictures show its close, minimise and zoom buttons where macOS
  // draws them, so nothing of ours goes under them unseen.
  setUp(() {
    WindowChrome.debugReset();
    WindowChrome.debugPaintButtons = true;
  });
  if (Platform.environment['KAPYNOTES_E2E_TOKEN']?.isEmpty ?? true) {
    blockNetwork();
  }
  await testMain();
}

/// An iPhone's 393 by 852 for the display under the test's window, in
/// pixels, so it is a phone's at whatever pixel ratio a test sets.
/// flutter_tester's own is 800 by 600 points, a tablet's.
void _phoneScreen() {
  final WidgetsBinding binding;
  try {
    binding = WidgetsBinding.instance;
  } catch (_) {
    return;
  }
  final display = binding.platformDispatcher.implicitView?.display;
  if (display is! TestDisplay) return;
  display.size = const Size(393, 852);
}
