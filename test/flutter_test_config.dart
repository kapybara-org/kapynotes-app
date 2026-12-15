import 'dart:async';
import 'dart:io';

import 'package:kapy_notes/data/layout_prefs.dart';

import 'support/no_network.dart';

/// Every test in this directory runs with [blockNetwork], except the live
/// suite (`--tags live`), which has a token in the environment to reach the
/// deployed server on purpose. Each runs at UTC, whatever the machine's time
/// zone, so a plain number's currency does not follow it.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  LayoutPrefs.debugUtcOffset = () => Duration.zero;
  if (Platform.environment['KAPYNOTES_E2E_TOKEN']?.isEmpty ?? true) {
    blockNetwork();
  }
  await testMain();
}
