// Screenshots for a reviewer to look at. Under flutter drive with
// test_driver/integration_test.dart each one is saved as
// build/screenshots/<name>.png; under flutter test it is taken and dropped.
//
// This draws the app's own layer tree to a PNG instead of reading the screen
// through the platform with binding.takeScreenshot. On Android that needs the
// Flutter surface turned into an image view, which Impeller never draws into,
// so the capture waits forever. Drawing the layer tree works the same on
// every platform and uses the app's own renderer. The status bar and the
// keyboard are not Flutter's, so they are not in it.
//
// So a reviewer can see the keyboard, a shot taken with `device: true` is
// also read off the simulator's or emulator's own screen by the run's host,
// as build/screenshots/<name>-device.png, when tool/ci/phone_screenshots.sh
// names the device. The test waits until the host has it, so the screen
// holds still meanwhile.
import 'dart:async';
import 'dart:developer' as developer;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:integration_test/integration_test.dart';

/// Takes a screenshot of the app as it is now. [name] is lower-case letters,
/// digits and dashes. With [device], the run's host also saves the device's
/// own screen, keyboard and status bar included, when it reads one.
///
/// Throws in a profile or release build, which keeps no layer tree to draw.
Future<void> screenshot(String name, {bool device = false}) async {
  final binding = IntegrationTestWidgetsFlutterBinding.instance;
  final view = binding.renderViews.first;
  final layer = view.debugLayer;
  if (layer is! OffsetLayer) {
    throw StateError('No layer tree to draw $name from: run a debug build.');
  }
  final image = await layer.toImage(view.paintBounds);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  final reportData = binding.reportData ??= <String, dynamic>{};
  ((reportData['screenshots'] ??= <dynamic>[]) as List<dynamic>).add(
    <String, dynamic>{
      'screenshotName': name,
      'bytes': png!.buffer.asUint8List(),
    },
  );
  if (device) await deviceShot(name);
}

/// Has the run's host save the device's own screen as
/// `build/screenshots/<name>-device.png`, and nothing of the app's: for what
/// the system shows while the app is out of sight. With [island], an iPhone
/// simulator's screen is read with its Dynamic Island, at the cost of exact
/// colours. Does nothing without a host that reads screens.
Future<void> deviceShot(String name, {bool island = false}) async {
  if (!hostReadsScreens) return;
  final shot = _hostShots[name] = Completer<void>();
  developer.postEvent('kapynotes.deviceShot', {'name': name, 'island': island});
  await shot.future.timeout(
    const Duration(minutes: 1),
    onTimeout: () => throw StateError('The host read no screen for $name.'),
  );
}

/// Has the run's host do something to the device the app cannot do itself:
/// lock it, wake it, pull down its shade, press a notification's button. See
/// `_act` in test_driver/integration_test.dart for what each [action] does.
/// Returns why the host could not, or null once it has, giving up after
/// [timeout].
Future<String?> deviceAction(
  String action, {
  Duration timeout = const Duration(minutes: 1),
}) async {
  if (!hostReadsScreens) return 'no host to $action the device';
  final done = _hostActions[action] = Completer<String?>();
  developer.postEvent('kapynotes.deviceAction', {'action': action});
  return done.future.timeout(
    timeout,
    onTimeout: () => 'the host did not $action the device',
  );
}

/// What the host read for [action], or why it could not. Used for a reading
/// the test itself has to judge, which [deviceAction] cannot carry.
Future<String> deviceReading(
  String action, {
  Duration timeout = const Duration(minutes: 1),
}) async {
  if (!hostReadsScreens) return 'no host to $action the device';
  // The reply extension is registered the first time the action map is
  // touched. A reading never writes that map, so touch it or the host's
  // answer has no method to call.
  _hostActions.length;
  final done = _hostReadings[action] = Completer<String>();
  developer.postEvent('kapynotes.deviceAction', {'action': action});
  return done.future.timeout(
    timeout,
    onTimeout: () => 'the host did not $action the device',
  );
}

/// Says [line] in the test's log and, where a host reads the device, in the
/// run's own log too: from Flutter 3.50.4, flutter drive on an iOS simulator
/// shows none of the app's prints, so a file that only prints looks silent to
/// tool/ci/phone_screenshots.sh, which stops it after 240 quiet seconds.
void hostLog(String line) {
  debugPrint(line);
  if (hostReadsScreens) {
    developer.postEvent('kapynotes.deviceLog', {'line': line});
  }
}

/// Whether the run's host reads the device's screen and acts on it, as
/// tool/ci/phone_screenshots.sh has it do.
const hostReadsScreens = String.fromEnvironment('KAPYNOTES_DEVICE_SHOTS') != '';

final Map<String, Completer<String?>> _hostActions = _hearHostAct();
final Map<String, Completer<String>> _hostReadings = {};

Map<String, Completer<String?>> _hearHostAct() {
  final waiting = <String, Completer<String?>>{};
  developer.registerExtension('ext.kapynotes.deviceAction', (_, params) async {
    final action = params['action'];
    waiting.remove(action)?.complete(params['error']);
    _hostReadings
        .remove(action)
        ?.complete(params['reading'] ?? params['error'] ?? 'no reading');
    return developer.ServiceExtensionResponse.result('{}');
  });
  return waiting;
}

/// The device shots the test is waiting on, which the host answers when it
/// has saved one or could not.
final Map<String, Completer<void>> _hostShots = _hearHost();

Map<String, Completer<void>> _hearHost() {
  final waiting = <String, Completer<void>>{};
  developer.registerExtension('ext.kapynotes.deviceShot', (_, params) async {
    final shot = waiting.remove(params['name']);
    final error = params['error'];
    if (error == null) {
      shot?.complete();
    } else {
      shot?.completeError(StateError(error));
    }
    return developer.ServiceExtensionResponse.result('{}');
  });
  return waiting;
}
