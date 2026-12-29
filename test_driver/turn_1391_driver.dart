// One-off for 1.39.1 (KAPY-303), never merged: the host side of
// integration_test/turn_1391_test.dart on an iOS simulator, named by
// KAPYNOTES_DEVICE_SHOTS.
//
//   rotate:left, rotate:right     axe rotate, as Simulator's Rotate menu does
//   displays:<name>               axe displays, kept as <name>-displays.txt
//   expect-landscape:<name>       the same, failing unless the active screen
//   expect-portrait:<name>        is in that orientation
//   openurl:notebooks|calendar    simctl openurl kapynotes://<that>, then Open on its prompt
//
// A device shot is the simulator's own screen, from simctl. Everything AXe
// answers goes to the job's log and build/screenshots/turn-<device>.log.
import 'dart:async';
import 'dart:io';

import 'package:flutter_driver/flutter_driver.dart';
import 'package:integration_test/integration_test_driver_extended.dart';

final _name = RegExp(r'^[a-z0-9-]+$');

Future<void> main() async {
  final driver = await FlutterDriver.connect();
  final device = Platform.environment['KAPYNOTES_DEVICE_SHOTS'] ?? '';
  await Directory('build/screenshots').create(recursive: true);
  final log = File('build/screenshots/turn-$device.log');
  void note(String line) {
    final stamped = '${DateTime.now().toUtc().toIso8601String()} $line';
    stdout.writeln(stamped);
    log.writeAsStringSync('$stamped\n', mode: FileMode.append);
  }

  // Every host command has a time limit, and one AXe says "timed out" on
  // (52486700981: "Display enumeration timed out", then nothing for 18
  // minutes) is tried again, so a stuck tool can't hold the Mac.
  Future<(int, String)> once(
    String executable,
    List<String> arguments,
    Duration limit,
  ) async {
    final process = await Process.start(executable, arguments);
    final out = process.stdout.transform(systemEncoding.decoder).join();
    final err = process.stderr.transform(systemEncoding.decoder).join();
    final code = await process.exitCode.timeout(
      limit,
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        return 124;
      },
    );
    final said = code == 124
        ? 'no answer within ${limit.inSeconds} s'
        : '${await out}${await err}'.trim();
    return (code, said);
  }

  Future<(int, String)> run(
    String executable,
    List<String> arguments, {
    Duration limit = const Duration(seconds: 60),
    bool quiet = false,
  }) async {
    var (code, said) = (0, '');
    for (var attempt = 1; attempt <= 3; attempt++) {
      (code, said) = await once(executable, arguments, limit);
      if (!quiet || code != 0) {
        note(
          '\$ $executable ${arguments.join(' ')} -> $code'
          '${attempt > 1 ? ' (try $attempt)' : ''}\n$said',
        );
      }
      final stuck = code == 124 || said.toLowerCase().contains('timed out');
      if (!stuck) break;
      await Future<void>.delayed(const Duration(seconds: 3));
    }
    return (code, said);
  }

  Future<String?> displays(String name, {String? wanted}) async {
    var said = '';
    for (var attempt = 0; attempt < 5; attempt++) {
      if (attempt > 0) await Future<void>.delayed(const Duration(seconds: 2));
      final (code, out) = await run('axe', ['displays', '--udid', device]);
      said = out;
      if (code != 0) continue;
      await File('build/screenshots/$name-displays.txt').writeAsString(out);
      if (wanted == null) return null;
      final active = out
          .split('\n')
          .firstWhere((line) => line.contains('Active'), orElse: () => out)
          .toLowerCase();
      final landscape = active.contains('landscape');
      if (wanted == 'landscape'
          ? landscape
          : !landscape && active.contains('portrait')) {
        return null;
      }
    }
    return wanted == null
        ? 'axe displays failed: $said'
        : 'the simulator is not $wanted: $said';
  }

  Future<String?> act(String action) async {
    final colon = action.indexOf(':');
    final verb = colon < 0 ? action : action.substring(0, colon);
    final what = colon < 0 ? '' : action.substring(colon + 1);
    switch (verb) {
      case 'rotate' when what == 'left' || what == 'right':
        final (code, out) = await run('axe', [
          'rotate',
          what,
          '--udid',
          device,
        ]);
        return code == 0 ? null : 'axe rotate $what exited $code: $out';
      case 'displays' when _name.hasMatch(what):
        return displays(what);
      case 'expect-landscape' when _name.hasMatch(what):
        return displays(what, wanted: 'landscape');
      case 'expect-portrait' when _name.hasMatch(what):
        return displays(what, wanted: 'portrait');
      case 'openurl' when what == 'notebooks' || what == 'calendar':
        final (code, out) = await run('xcrun', [
          'simctl',
          'openurl',
          device,
          'kapynotes://$what',
        ]);
        if (code != 0) return 'simctl openurl $what exited $code: $out';
        // simctl's custom-scheme link asks "Open in “Kapy Notes”?" first,
        // which a link from Safari or an App Store event never does.
        for (var attempt = 0; attempt < 12; attempt++) {
          await Future<void>.delayed(const Duration(milliseconds: 500));
          final (_, screen) = await run('axe', [
            'describe-ui',
            '--udid',
            device,
          ], quiet: true);
          if (!screen.contains('Open in “Kapy Notes”?')) continue;
          final (tapped, said) = await run('axe', [
            'tap',
            '--label',
            'Open',
            '--udid',
            device,
          ]);
          if (tapped != 0) {
            return 'answering Open for $what exited $tapped: $said';
          }
          await Future<void>.delayed(const Duration(seconds: 1));
          return null;
        }
        return null;
    }
    return 'no such action: $action';
  }

  final service = driver.serviceClient;
  service.onExtensionEvent.listen((event) async {
    switch (event.extensionKind) {
      case 'kapynotes.deviceShot':
        final name = '${event.extensionData?.data['name']}';
        String? error;
        if (_name.hasMatch(name)) {
          final (code, out) = await run('xcrun', [
            'simctl',
            'io',
            device,
            'screenshot',
            'build/screenshots/$name-device.png',
          ]);
          if (code != 0) error = out;
        } else {
          error = 'not a screenshot name: $name';
        }
        await service.callServiceExtension(
          'ext.kapynotes.deviceShot',
          isolateId: event.isolate!.id,
          args: {'name': name, 'error': ?error},
        );
      case 'kapynotes.deviceAction':
        final action = '${event.extensionData?.data['action']}';
        final error = await act(action);
        note('$action: ${error ?? 'done'}');
        await service.callServiceExtension(
          'ext.kapynotes.deviceAction',
          isolateId: event.isolate!.id,
          args: {'action': action, 'error': ?error},
        );
    }
  });
  await service.streamListen('Extension');
  await integrationDriver(
    driver: driver,
    responseDataCallback: null,
    onScreenshot: (name, bytes, [args]) async {
      if (!_name.hasMatch(name)) return false;
      await File('build/screenshots/$name.png').writeAsBytes(bytes);
      return true;
    },
  );
}
