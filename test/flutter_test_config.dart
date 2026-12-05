import 'dart:async';
import 'dart:io';

import 'support/no_network.dart';

/// Every test in this directory runs with [blockNetwork], except the live
/// suite (`--tags live`), which has a token in the environment to reach the
/// deployed server on purpose.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  if (Platform.environment['KAPYNOTES_E2E_TOKEN']?.isEmpty ?? true) {
    blockNetwork();
  }
  await testMain();
}
