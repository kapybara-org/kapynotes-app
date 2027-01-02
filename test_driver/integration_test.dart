// Runs one integration test under flutter drive and saves its screenshots:
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/phone_v2_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
//
// Each screenshot the test takes (integration_test/screenshot.dart) lands in
// build/screenshots/<name>.png. With KAPYNOTES_DEVICE_SHOTS naming the iOS
// simulator or Android emulator in the environment, as
// tool/ci/phone_screenshots.sh does, each one taken with `device: true` is
// also read off that device's own screen into
// build/screenshots/<name>-device.png. With `macos` or `windows` there,
// under `flutter drive -d macos` or `-d windows`, it is the app's own window
// that is read.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_driver/flutter_driver.dart';
import 'package:integration_test/integration_test_driver_extended.dart';

final _name = RegExp(r'^[a-z0-9-]+$');

Future<void> main() async {
  final driver = await FlutterDriver.connect();
  if (int.tryParse(Platform.environment['KAPYNOTES_FILM'] ?? '')
      case final seconds? when Platform.isMacOS) {
    await _filmMac(seconds);
  }
  final device = Platform.environment['KAPYNOTES_DEVICE_SHOTS'] ?? '';
  if (device.isNotEmpty) {
    final service = driver.serviceClient;
    service.onExtensionEvent.listen((event) async {
      switch (event.extensionKind) {
        case 'kapynotes.deviceShot':
          final name = '${event.extensionData?.data['name']}';
          final island = event.extensionData?.data['island'] == true;
          final error = _name.hasMatch(name)
              ? await _readScreen(device, name, island: island)
              : 'not a screenshot name: $name';
          await service.callServiceExtension(
            'ext.kapynotes.deviceShot',
            isolateId: event.isolate!.id,
            args: {'name': name, 'error': ?error},
          );
        case 'kapynotes.deviceLog':
          // What the app has to say, in the run's own log: an app built
          // once for every test prints nowhere a run reads.
          stderr.writeln('app: ${event.extensionData?.data['line']}');
        case 'kapynotes.deviceAction':
          final action = '${event.extensionData?.data['action']}';
          String? error;
          String? reading;
          try {
            if (action == 'flinger') {
              reading = await _ringReading(device);
            } else {
              error = await _act(device, action);
            }
          } on Object catch (thrown) {
            // Answered all the same, so the test is never left waiting.
            error = '$thrown';
          }
          if (error != null) stderr.writeln('Could not $action: $error');
          try {
            await service.callServiceExtension(
              'ext.kapynotes.deviceAction',
              isolateId: event.isolate!.id,
              args: {'action': action, 'error': ?error, 'reading': ?reading},
            );
          } on Object catch (thrown) {
            stderr.writeln('Could not answer $action: $thrown');
          }
      }
    });
    await service.streamListen('Extension');
  }
  await integrationDriver(
    driver: driver,
    responseDataCallback: null,
    onScreenshot: (name, bytes, [args]) async {
      if (!_name.hasMatch(name)) return false;
      final file = File('build/screenshots/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes);
      return true;
    },
  );
}

/// Films the Mac's whole screen for [seconds] from now, for a person to
/// watch, as `build/screenshots/mac-film-START.mov`, where START is the
/// time it began in milliseconds since the epoch, so a test's own times
/// place what it did in the film. The recorder ends by itself: it outlasts
/// integrationDriver, which exits the moment the test is done, and the
/// workflow waits for it before uploading.
Future<void> _filmMac(int seconds) async {
  await Directory('build/screenshots').create(recursive: true);
  final start = DateTime.now().millisecondsSinceEpoch;
  await Process.start('screencapture', [
    '-v',
    '-x',
    '-V',
    '$seconds',
    'build/screenshots/mac-film-$start.mov',
  ], mode: ProcessStartMode.detached);
  stdout.writeln('MAC_FILM started=$start seconds=$seconds');
}

/// For osascript: each item of the app's menu named by its first argument,
/// one a line, as the menu bar holds it now: its title, whether it can be
/// chosen, its tick and its keys; a line between groups is "-".
const _listMenu = '''
on run {menuName}
  tell application "System Events"
    tell (first application process whose name is "Kapy Notes")
      set out to ""
      repeat with anItem in menu items of menu 1 of menu bar item menuName of menu bar 1
        set itemName to name of anItem
        if itemName is missing value then
          set out to out & "-" & linefeed
        else
          set mark to ""
          try
            set mark to (value of attribute "AXMenuItemMarkChar" of anItem) as text
          end try
          set keyChar to ""
          try
            set keyChar to (value of attribute "AXMenuItemCmdChar" of anItem) as text
          end try
          set mods to ""
          try
            set mods to (value of attribute "AXMenuItemCmdModifiers" of anItem) as text
          end try
          set out to out & itemName & " | enabled " & (enabled of anItem) & " | mark " & mark & " | key " & keyChar & " mods " & mods & linefeed
        end if
      end repeat
      return out
    end tell
  end tell
end run
''';

/// For osascript: brings the app to the front, so a menu opened next is not
/// closed again by the app becoming active.
const _frontMac = '''
tell application "System Events"
  set frontmost of (first application process whose name is "Kapy Notes") to true
end tell
''';

/// For osascript: opens the app's menu named by its first argument, as a
/// click on the menu bar does, without waiting for the menu to close.
const _openMenu = '''
on run {menuName}
  tell application "System Events"
    tell (first application process whose name is "Kapy Notes")
      ignoring application responses
        click menu bar item menuName of menu bar 1
      end ignoring
    end tell
  end tell
end run
''';

/// For osascript: whether the app's menu named by its first argument is open,
/// and the middle of its title on the screen: `true 212 12`.
const _menuState = '''
on run {menuName}
  tell application "System Events"
    tell (first application process whose name is "Kapy Notes")
      set barItem to menu bar item menuName of menu bar 1
      set {x, y} to position of barItem
      set {w, h} to size of barItem
      set isOpen to false
      try
        set isOpen to (value of attribute "AXSelected" of barItem)
      end try
      return (isOpen as text) & " " & ((x + w / 2) as integer) & " " & ((y + h / 2) as integer)
    end tell
  end tell
end run
''';

/// For osascript, in JavaScript: a click of the mouse at the point its two
/// arguments give, as a hand on the trackpad makes.
const _clickAt = r'''
ObjC.import('CoreGraphics');
function run(argv) {
  const at = $.CGPointMake(Number(argv[0]), Number(argv[1]));
  for (const type of [5, 1, 2]) {
    $.CGEventPost(0, $.CGEventCreateMouseEvent(null, type, at, 0));
    delay(0.1);
  }
}
''';

/// The app's menu [title] as the menu bar has it now: whether it is open,
/// and where its title is; null when System Events does not say within a
/// few seconds, as when it is still pressing the title.
Future<(bool, String, String)?> _macMenuState(String title) async {
  final asked = await Process.start('osascript', ['-e', _menuState, title]);
  final out = asked.stdout.transform(const SystemEncoding().decoder).join();
  final code = await asked.exitCode.timeout(
    const Duration(seconds: 4),
    onTimeout: () {
      asked.kill();
      return -1;
    },
  );
  final words = (await out).trim().split(' ');
  if (code != 0 || words.length != 3) {
    stdout.writeln('MAC_MENU_STATE $title: exit $code, ${words.join(' ')}');
    return null;
  }
  return (words[0] == 'true', words[1], words[2]);
}

/// Waits up to [tries] half seconds for the app's menu [title] to be open:
/// true once it is, false while it is not, null once nothing says.
Future<bool?> _macMenuOpens(String title, {int tries = 6}) async {
  for (var i = 0; i < tries; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final state = await _macMenuState(title);
    if (state == null) return null;
    if (state.$1) return true;
  }
  return false;
}

/// Does what [action] names to the Mac's menu bar, for a test that pictures
/// it. `menu:<title>` prints the menu's items as `MAC_MENU <title>: …` lines,
/// opens it, reads the whole screen with it open into
/// build/screenshots/mac-menu-<title>-device.png and closes it with esc, all
/// here, since the app may not answer while a menu is open. The menu opens
/// as Accessibility clicks its title or, failing that, as the mouse does;
/// one that opens neither way is an error. It needs the host's permission to
/// control the computer.
Future<String?> _actOnMac(String action) async {
  if (!action.startsWith('menu:')) return 'no $action on a Mac';
  final title = action.substring(5);
  await Process.run('osascript', ['-e', _frontMac]);
  await Future<void>.delayed(const Duration(seconds: 1));
  final listed = await Process.run('osascript', ['-e', _listMenu, title]);
  if (listed.exitCode != 0) return '$title: ${listed.stderr}'.trim();
  for (final line in '${listed.stdout}'.trim().split(RegExp(r'[\r\n]+'))) {
    stdout.writeln('MAC_MENU $title: $line');
  }
  final file = File(
    'build/screenshots/mac-menu-${title.toLowerCase()}-device.png',
  );
  await file.parent.create(recursive: true);
  final at = await _macMenuState(title);
  final opener = await Process.start('osascript', ['-e', _openMenu, title]);
  try {
    var how = 'Accessibility';
    var open = await _macMenuOpens(title);
    if (open == null) how = 'Accessibility, with System Events still busy';
    if (open == false && at != null) {
      how = 'the mouse';
      final clicked = await Process.run('osascript', [
        '-l',
        'JavaScript',
        '-e',
        _clickAt,
        at.$2,
        at.$3,
      ]);
      if (clicked.exitCode != 0) {
        stdout.writeln('MAC_MENU_CLICK $title: ${clicked.stderr}'.trim());
      }
      open = await _macMenuOpens(title);
    }
    if (open == false) how = '';
    stdout.writeln('MAC_MENU_OPEN $title: ${how.isEmpty ? 'no' : how}');
    await Future<void>.delayed(const Duration(milliseconds: 700));
    final read = await Process.run('screencapture', ['-x', '-m', file.path]);
    if (read.exitCode != 0) return '$title: ${read.stderr}'.trim();
    return how.isEmpty ? '$title did not open' : null;
  } finally {
    await Process.run('osascript', [
      '-e',
      'tell application "System Events" to key code 53',
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    opener.kill();
  }
}

/// The app, by its Android package and its iOS bundle identifier alike.
const _app = 'com.kapybara.kapynotes';

/// A simulator goes by its UDID, an emulator by its adb serial.
bool _isSimulator(String device) => RegExp(
  r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
  caseSensitive: false,
).hasMatch(device);

/// For osascript: chooses the menu item named by its first argument in the
/// menus of the app whose bundle identifier is its second, or says which
/// items there are when none is called that.
const _chooseMenuItem = '''
on run {wanted, hubId}
  delay 3
  set AppleScript's text item delimiters to ", "
  tell application "System Events"
    set hub to first application process whose bundle identifier is hubId
    set frontmost of hub to true
    set seen to {}
    repeat with candidate in (entire contents of menu bar 1 of hub)
      if class of candidate is menu item then
        set itemName to name of candidate
        if itemName is wanted then
          if not (enabled of candidate) then error wanted & " is greyed out"
          click candidate
          return
        end if
        if itemName is not missing value then set end of seen to itemName
      end if
    end repeat
    error "no " & wanted & " among " & (seen as text)
  end tell
end run
''';

/// The output thread's signal power, and each track's usage, frames and
/// underruns, from `adb shell dumpsys media.audio_flinger`. One line, so the
/// test can judge the connecting ring from the sound that came out.
Future<String> _ringReading(String device) async {
  final result = await Process.run('adb', [
    '-s',
    device,
    'shell',
    'dumpsys',
    'media.audio_flinger',
  ]);
  if (result.exitCode != 0) {
    throw StateError('adb dumpsys: ${result.stderr}'.trim());
  }
  return _flingerLine('${result.stdout}');
}

/// One AudioFlinger track row. This image prints a type letter before the id,
/// usage as hex (`2` is voice communication), and the server frame position
/// as hex. Groups: id, active, usage, server frames, frame count, underruns.
final _trackLine = RegExp(
  r'^\s*(?:[A-Za-z][A-Za-z0-9]*\s+)?(\d+)\s+(yes|no)\s+\d+/\s*\d+\s+\d+\s+'
  r'\d+\s+\S+\s+0x[0-9a-fA-F]+\s+[0-9a-fA-F]+\s+[0-9a-fA-F]+\s+\d+\s+\d+\s+'
  r'([0-9a-fA-F]+)\s+\d+\s+\S+\s+\S+\s+\S+\s+\S+\s+\S+\s+(?:true|false)\s+'
  r'([0-9A-Fa-f]+)\s+(\d+)\s+\d+\s+\S+\s+(\d+)',
);

String _flingerLine(String dump) {
  final start = dump.indexOf('Output thread ');
  final thread = start < 0
      ? ''
      : dump.substring(
          start,
          dump.indexOf('Output thread ', start + 14) == -1
              ? null
              : dump.indexOf('Output thread ', start + 14),
        );
  final standby =
      RegExp(r'Standby:\s+(yes|no)').firstMatch(thread)?.group(1) ?? 'no';
  final wrote =
      RegExp(
        r'Last write occurred \(msecs\):\s+(\d+)',
      ).firstMatch(thread)?.group(1) ??
      '';
  final newest = _newestPower(thread);
  final age = newest == null
      ? ''
      : '${DateTime.now().difference(newest).inMilliseconds}';
  final tracksAt = thread.indexOf('Tracks of which');
  final tracksEnd = tracksAt < 0
      ? -1
      : thread.indexOf('Effect Chains', tracksAt);
  final trackText = tracksAt < 0
      ? ''
      : thread.substring(tracksAt, tracksEnd < 0 ? null : tracksEnd);
  final tracks = <String>[];
  for (final line in trackText.split('\n')) {
    final match = _trackLine.firstMatch(line);
    if (match == null) continue;
    final usage = int.tryParse(match.group(3)!, radix: 16) ?? -1;
    final frames = int.tryParse(match.group(4)!, radix: 16) ?? 0;
    tracks.add('$usage:${match.group(2)}:$frames:${match.group(6)}');
  }
  return 'standby=$standby wroteMs=$wrote powerAgeMs=$age '
      'power=${_power50(thread, newest).join(',')} tracks=${tracks.join(',')}';
}

final _powerStamp = RegExp(r'(\d{2})-(\d{2}) (\d{2}):(\d{2}):(\d{2})\.(\d+)');

/// When the newest 50 ms power line began, or null when this image printed none.
DateTime? _newestPower(String thread) {
  DateTime? newest;
  var on = false;
  for (final line in thread.split('\n')) {
    if (line.contains('Signal power history (resolution: 50.0 ms)')) {
      on = true;
      continue;
    }
    if (!on) continue;
    if (!line.contains('[')) {
      if (line.trim().isEmpty) continue;
      break;
    }
    final when = _powerWhen(line);
    if (when == null) continue;
    if (newest == null || when.isAfter(newest)) newest = when;
  }
  return newest;
}

/// When a 50 ms power line began, or null when the line has no stamp.
DateTime? _powerWhen(String line) {
  final match = _powerStamp.firstMatch(line);
  if (match == null) return null;
  final millis = int.parse(match.group(6)!.padRight(3, '0').substring(0, 3));
  return DateTime(
    DateTime.now().year,
    int.parse(match.group(1)!),
    int.parse(match.group(2)!),
    int.parse(match.group(3)!),
    int.parse(match.group(4)!),
    int.parse(match.group(5)!),
    millis,
  );
}

/// The 50 ms signal power from lines within 2.5 s of the newest. Older lines
/// are a previous sound still sitting in the history. Empty when this image
/// printed none.
List<String> _power50(String thread, DateTime? newest) {
  final lines = thread.split('\n');
  final values = <String>[];
  var on = false;
  for (final line in lines) {
    if (line.contains('Signal power history (resolution: 50.0 ms)')) {
      on = true;
      continue;
    }
    if (!on) continue;
    final bracket = RegExp(r'\[([^\]]*)\]').firstMatch(line);
    if (bracket == null) {
      if (line.trim().isEmpty) continue;
      break;
    }
    final when = _powerWhen(line);
    if (when == null ||
        newest == null ||
        newest.difference(when).inMilliseconds > 2500) {
      continue;
    }
    for (final raw in bracket.group(1)!.split(RegExp(r'\s+'))) {
      if (raw.isNotEmpty) values.add(raw);
    }
  }
  return values;
}

/// Does what [action] names to [device], for a test that needs the phone
/// itself handled (integration_test/screenshot.dart's `deviceAction`), and
/// returns why it could not, or null.
///
/// A simulator's Lock and Home buttons are pressed with AXe
/// (https://github.com/cameroncooke/AXe) when it is on the PATH, as on CI:
/// from Xcode 27 a simulator takes button presses only through its own HID
/// service, which simctl has no command for, and Device Hub shows a script on
/// CI no menus. Without AXe they are chosen from the menus of Simulator, or of
/// Device Hub, which needs the host's permission to control the computer.
///
/// Nor is a simulator's microphone granted here: an iPhone ends an app whose
/// permissions change while it runs, so tool/ci/phone_screenshots.sh grants
/// it before the app starts. Pressing a notification's button reads the
/// emulator's screen for the button's label, `tap:Pause`, and unfolding a
/// folded notification reads it for the notification's title,
/// `expand:Recording paused`. An emulator's keyboard is swiped with
/// `swipe:` and a key pressed with `key:`, as each says below.
Future<String?> _act(String device, String action) async {
  if (device == 'macos') return _actOnMac(action);
  if (action.startsWith('record:') &&
      Platform.environment['KAPYNOTES_NO_RECORDING'] == '1') {
    return 'no recording in a run that counts';
  }
  if (action.startsWith('record:')) {
    return _record(device, action.substring(7));
  }
  if (action == 'record-stop') return _stopRecording(device);
  Future<String?> run(String executable, List<String> arguments) async {
    final result = await Process.run(executable, arguments);
    if (result.exitCode == 0) return null;
    return '$executable ${arguments.join(' ')}: ${result.stderr}'.trim();
  }

  Future<String?> adb(List<String> arguments) =>
      run('adb', ['-s', device, 'shell', ...arguments]);
  Future<String?> adbBoth(List<String> first, List<String> second) async =>
      await adb(first) ?? await adb(second);
  Future<String?> simctl(List<String> arguments) =>
      run('xcrun', ['simctl', ...arguments]);
  Future<String?> simulatorMenu(String item) async {
    // Simulator, with this device in its window, or from Xcode 27, where
    // Device Hub took Simulator's place, Device Hub. Each is found by its
    // path in the Xcode in use: Launch Services may know neither by name, as
    // on CI, where DEVELOPER_DIR picks the Xcode.
    final xcode =
        Platform.environment['DEVELOPER_DIR'] ??
        '${(await Process.run('xcode-select', ['-p'])).stdout}'.trim();
    var host = '$xcode/Applications/Simulator.app';
    final String? opened;
    if (Directory(host).existsSync()) {
      opened = await run('open', [
        '-a',
        host,
        '--args',
        '-CurrentDeviceUDID',
        device,
      ]);
    } else {
      host = '$xcode/../Applications/DeviceHub.app';
      opened =
          await run('open', [host]) ??
          await run('open', ['devices://device/open?id=$device']);
    }
    if (opened != null) return opened;
    final id = await Process.run('defaults', [
      'read',
      '$host/Contents/Info',
      'CFBundleIdentifier',
    ]);
    final chosen = await Process.run('osascript', [
      '-e',
      _chooseMenuItem,
      item,
      '${id.stdout}'.trim(),
    ]);
    return chosen.exitCode == 0 ? null : '$item: ${chosen.stderr}'.trim();
  }

  Future<String?> press(String button) async {
    try {
      return await run('axe', ['button', button, '--udid', device]);
    } on ProcessException {
      return simulatorMenu(button == 'lock' ? 'Lock' : 'Home');
    }
  }

  // A touch at [x], [y] on the simulator's screen, in points, lifted after
  // [hold] seconds. AXe readies the simulator's accessibility for each
  // touch, which ran out of time on the Lock Screen, so a touch gets three
  // tries.
  Future<String?> touch(int x, int y, {double hold = 0.1}) async {
    String? error;
    for (var attempt = 0; attempt < 3; attempt++) {
      if (attempt > 0) await Future<void>.delayed(const Duration(seconds: 2));
      try {
        error = await run('axe', [
          'touch',
          '-x',
          '$x',
          '-y',
          '$y',
          '--down',
          '--up',
          '--delay',
          '$hold',
          '--udid',
          device,
        ]);
      } on ProcessException catch (missing) {
        return 'a touch needs AXe: ${missing.message}';
      }
      if (error == null) return null;
    }
    return error;
  }

  Future<String?> answer(String label) async {
    try {
      return await run('axe', ['tap', '--label', label, '--udid', device]);
    } on ProcessException catch (missing) {
      return 'answering needs AXe: ${missing.message}';
    }
  }

  // What SpringBoard tells whoever asks about the simulator's screen:
  // `hasBlankedScreen` once it has gone dark, `lockstate` while it is locked.
  Future<bool> springBoard(String state) async {
    final result = await Process.run('xcrun', [
      'simctl',
      'spawn',
      device,
      'notifyutil',
      '-g',
      'com.apple.springboard.$state',
    ]);
    return '${result.stdout}'.trim().endsWith(' 1');
  }

  // Lock, pressed once and then waited for. On a busy simulator AXe's press
  // can take minutes to come back, and SpringBoard can lock before it does,
  // so the screen is asked every 2 s while the press is still going, for up
  // to five minutes. One press only: a second one landing late would wake
  // the phone again. Each step's time, and the Mac's load every 30 s, go to
  // the run's log.
  Future<String?> lockSimulator() async {
    final started = DateTime.now();
    String took() => '${DateTime.now().difference(started).inSeconds} s';
    String? error;
    var pressed = false;
    unawaited(
      press('lock').catchError((Object thrown) => '$thrown').then((result) {
        error = result;
        pressed = true;
        stderr.writeln(
          'host: lock press came back after ${took()}'
          '${result == null ? '' : ': $result'}',
        );
      }),
    );
    var loadAt = started;
    while (DateTime.now().difference(started) < const Duration(minutes: 5)) {
      if (await springBoard('lockstate')) {
        stderr.writeln('host: locked after ${took()}');
        return null;
      }
      if (DateTime.now().difference(loadAt) >= const Duration(seconds: 30)) {
        loadAt = DateTime.now();
        final load = await Process.run('sysctl', ['-n', 'vm.loadavg']);
        stderr.writeln(
          'host: not locked yet after ${took()}, load ${'${load.stdout}'.trim()}',
        );
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    return 'still not locked after ${took()}'
        '${pressed && error != null ? ': $error' : ''}';
  }

  // Sets the simulator's appearance, and reads it back for the run's log.
  Future<String?> appearance(String wanted) async {
    final error = await simctl(['ui', device, 'appearance', wanted]);
    if (error != null) return error;
    final read = await Process.run('xcrun', [
      'simctl',
      'ui',
      device,
      'appearance',
    ]);
    final now = '${read.stdout}'.trim();
    stderr.writeln('Appearance: $now');
    return now == wanted ? null : 'the appearance is $now, not $wanted';
  }

  // A test's warning for the run's log. On Android a test's own words reach
  // the log behind logcat's prefix, where GitHub doesn't see a warning.
  if (action.startsWith('warn:')) {
    stdout.writeln('::warning::${action.substring(5)}');
    return null;
  }
  if (_isSimulator(device)) {
    // Not before share: or back, which run while Kapy Notes is behind
    // another app: a look there could outlast the time iOS gives it before
    // suspending it, and the test in it could then never ask to come back.
    if (action.startsWith('share-sheet')) {
      await _refusePhotosNotifications(device);
    }
    return switch (action) {
      'lock' => lockSimulator(),
      // Lock again lights a screen that locking turned off, as the side
      // button does.
      'wake' => springBoard(
        'hasBlankedScreen',
      ).then((off) => off ? press('lock') : null),
      // An app's first Live Activity asks under its card on the Lock Screen
      // whether to allow the app's Live Activities. Its Allow sits at 290, 710
      // on CI's iPhone 17; should the press open the phone, it is locked and
      // lit again.
      'allow' => touch(290, 710).then(
        (error) async =>
            error ??
            (await springBoard('lockstate')
                ? null
                : await press('lock') ?? await press('lock')),
      ),
      // Held, the Dynamic Island opens to all it shows.
      'hold-island' => touch(201, 32, hold: 1),
      // A button of the system's own question over the app, such as Allow on
      // its question about Reminders, pressed by its label.
      _ when action.startsWith('answer:') => answer(action.substring(7)),
      // A first Home lights a dark Lock Screen, and with no passcode either
      // press opens the phone; one more on the Home Screen does nothing.
      'unlock' => press(
        'home',
      ).then((error) async => error ?? await press('home')),
      'other-app' => simctl(['launch', device, 'com.apple.Preferences']),
      'back' => simctl(['launch', device, _app]).then((error) async {
        if (error == null) await _refusePhotosNotifications(device);
        return error;
      }),
      _ when action.startsWith('share:') => _shareInGroup(
        device,
        action.substring(6).split(','),
      ),
      _ when action.startsWith('share-text:') => _shareInGroup(
        device,
        action.substring(11).split('+').skip(1).toList(),
        text: _sharedTexts[action.substring(11).split('+').first],
      ),
      _ when action.startsWith('share-sheet-safari:') => _shareFromSafari(
        device,
        action.substring(19),
        answer,
      ),
      _ when action.startsWith('share-sheet:') => _shareFromPhotos(
        device,
        action.substring(12),
        answer,
        touch,
      ),
      'light' || 'dark' => appearance(action),
      'system-log' => _systemLog(device),
      _ => Future.value('a simulator cannot $action'),
    };
  }
  // A finger's swipe from x1,y1 to x2,y2 over ms milliseconds, in the
  // emulator's pixels, as on its keyboard: `swipe:x1,y1,x2,y2,ms`.
  if (action.startsWith('swipe:')) {
    return adb(['input', 'swipe', ...action.substring(6).split(',')]);
  }
  // A key of a keyboard plugged into the emulator, by its key code, as
  // `key:KEYCODE_DPAD_RIGHT`.
  if (action.startsWith('key:')) {
    return adb(['input', 'keyevent', action.substring(4)]);
  }
  if (action.startsWith('tap:')) return _tapLabel(device, action.substring(4));
  if (action.startsWith('expand:')) {
    return _tapLabel(device, action.substring(7), expand: true);
  }
  if (action == 'tap-again') return _tapAgain(device);
  if (action.startsWith('foreground:')) {
    return _inForeground(device, action.substring(11));
  }
  if (action.startsWith('notification:')) {
    return _notified(device, action.substring(13));
  }
  if (action.startsWith('share:')) {
    return _share(device, action.substring(6).split(','));
  }
  if (action.startsWith('share-text:')) {
    final [name, ...files] = action.substring(11).split('+');
    final text = _sharedTexts[name];
    if (text == null) return 'no shared text "$name"';
    return files.isEmpty
        ? _shareText(device, text)
        : _share(device, files, text: text);
  }
  return switch (action) {
    'keyboard-shown' => _keyboardShown(device),
    'system-dialog' => _putAwaySystemDialog(device),
    'forged-share' => adb([
      'am',
      'start',
      '-n',
      '$_app/.ShareTestSender',
      '--ez',
      'forge',
      'true',
    ]),
    'grant' => adbBoth(
      ['pm', 'grant', _app, 'android.permission.RECORD_AUDIO'],
      ['pm', 'grant', _app, 'android.permission.POST_NOTIFICATIONS'],
    ),
    'lock' => _lock(device),
    'wake' => adb(['input', 'keyevent', 'KEYCODE_WAKEUP']),
    'collapse' => adb(['cmd', 'statusbar', 'collapse']),
    'shade' => adb(['cmd', 'statusbar', 'expand-notifications']),
    'unlock' => _unlock(device),
    'other-app' => adb(['am', 'start', '-a', 'android.settings.SETTINGS']),
    'film' => _film(device),
    'cut' => _cut(device),
    'back' => adb(['am', 'start', '-n', '$_app/.MainActivity']),
    'light' || 'dark' => adb([
      'cmd',
      'uimode',
      'night',
      if (action == 'dark') 'yes' else 'no',
    ]),
    _ => Future.value('no such action: $action'),
  };
}

/// Null when the app's [service] is running in the foreground on [device],
/// else why not.
Future<String?> _inForeground(String device, String service) async {
  final state = await _adbShell(device, [
    'dumpsys',
    'activity',
    'services',
    '$_app/.$service',
  ]);
  return '${state.stdout}'.contains('isForeground=true')
      ? null
      : '$service is not running in the foreground';
}

/// Null when a notification of the app's on [device] says [text], else why
/// not. Read unredacted, so a private notification's words count.
Future<String?> _notified(String device, String text) async {
  final shown = await _adbShell(device, [
    'dumpsys',
    'notification',
    '--noredact',
  ]);
  final ours = '${shown.stdout}'
      .split('NotificationRecord(')
      .where((record) => record.contains('pkg=$_app'));
  return ours.any((record) => record.contains(text))
      ? null
      : 'no notification says "$text"';
}

/// Words another app shares in the phone share test, by name, as
/// `share-text:NAME` shares them, or `share-text:NAME+FILE` with a file of
/// integration_test/share_fixtures: the text, and the title the app gives.
const _sharedTexts = <String, ({String text, String? subject})>{
  'link': (text: 'https://example.com/bread', subject: 'Best bread'),
  'note': (
    text:
        'Trip to Lisbon 🇵🇹\n\n- Book the tram tour\n- [ ] Pack sun cream ☀️'
        '\n\nرحلة سعيدة إلى لشبونة',
    subject: null,
  ),
};

/// [text] as an argument of a command `adb shell` runs.
String _quoted(String text) => "'${text.replaceAll("'", "'\\''")}'";

/// Another app sharing [text] with Kapy Notes on [device], as Chrome shares
/// a page or a selection: `android.intent.action.SEND` of text/plain, with
/// the words as its text and the title as its subject.
Future<String?> _shareText(
  String device,
  ({String text, String? subject}) text,
) async {
  final sent = await _adbShell(device, [
    'am',
    'start',
    '-a',
    'android.intent.action.SEND',
    '-t',
    'text/plain',
    '--es',
    'android.intent.extra.TEXT',
    _quoted(text.text),
    if (text.subject case final subject?) ...[
      '--es',
      'android.intent.extra.SUBJECT',
      _quoted(subject),
    ],
    '-n',
    '$_app/.ShareActivity',
  ]);
  return sent.exitCode == 0 && !'${sent.stderr}'.contains('Error')
      ? null
      : 'am start SEND text: ${sent.stderr}'.trim();
}

/// Another app sharing [names], files of integration_test/share_fixtures,
/// with Kapy Notes on [device], as Android's share sheet hands them over:
/// each is put in the emulator's Downloads, where the media store gives it
/// an address, and sent with a read grant for that address alone. One file
/// goes as `android.intent.action.SEND` straight from `am start`; several go
/// as `SEND_MULTIPLE` through the debug build's ShareTestSender, since
/// `am start` can't put a list of files on an intent.
Future<String?> _share(
  String device,
  List<String> names, {
  ({String text, String? subject})? text,
}) async {
  const types = {'jpg': 'image/jpeg', 'mp4': 'video/mp4', 'm4a': 'audio/mp4'};
  final uris = <String>[];
  for (final name in names) {
    final local = 'integration_test/share_fixtures/$name';
    final remote = '/sdcard/Download/$name';
    final push = await Process.run('adb', [
      '-s',
      device,
      'push',
      local,
      remote,
    ]);
    if (push.exitCode != 0) return 'adb push $name: ${push.stderr}'.trim();
    await _adbShell(device, [
      'am',
      'broadcast',
      '-a',
      'android.intent.action.MEDIA_SCANNER_SCAN_FILE',
      '-d',
      'file://$remote',
    ]);
    String? id;
    for (var i = 0; i < 20 && id == null; i++) {
      final found = await _adbShell(device, [
        'content',
        'query',
        '--uri',
        'content://media/external/file',
        '--projection',
        '_id',
        '--where',
        '"_data LIKE \'%/Download/$name\'"',
      ]);
      id = RegExp(r'_id=(\d+)').firstMatch('${found.stdout}')?.group(1);
      if (id == null) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
    if (id == null) return 'the media store never listed $name';
    uris.add('content://media/external/file/$id');
  }
  final kinds = {for (final name in names) types[name.split('.').last]};
  final type = kinds.length == 1 ? kinds.single ?? '*/*' : '*/*';
  if (uris.length == 1 && text == null) {
    final sent = await _adbShell(device, [
      'am',
      'start',
      '-a',
      'android.intent.action.SEND',
      '-t',
      type,
      '-d',
      uris.single,
      '--eu',
      'android.intent.extra.STREAM',
      uris.single,
      '--grant-read-uri-permission',
      '-n',
      '$_app/.ShareActivity',
    ]);
    return sent.exitCode == 0 && !'${sent.stderr}'.contains('Error')
        ? null
        : 'am start SEND: ${sent.stderr}'.trim();
  }
  for (final uri in uris) {
    final handed = await _adbShell(device, [
      'am',
      'start',
      '-W',
      '-n',
      '$_app/.ShareTestSender',
      '-d',
      uri,
      '--grant-read-uri-permission',
    ]);
    if (handed.exitCode != 0) return 'ShareTestSender: ${handed.stderr}'.trim();
  }
  final sent = await _adbShell(device, [
    'am',
    'start',
    '-n',
    '$_app/.ShareTestSender',
    '--ez',
    'send',
    'true',
    '--es',
    'type',
    '"$type"',
    if (text != null) ...[
      '--es',
      'text',
      _quoted(text.text),
      if (text.subject case final subject?) ...[
        '--es',
        'subject',
        _quoted(subject),
      ],
    ],
  ]);
  return sent.exitCode == 0 ? null : 'ShareTestSender: ${sent.stderr}'.trim();
}

/// Null when Android's input method says its keyboard is on [device]'s
/// screen, else what it says instead.
Future<String?> _keyboardShown(String device) async {
  final state = await _adbShell(device, ['dumpsys', 'input_method']);
  final shown = RegExp(
    r'mInputShown=(true|false)',
  ).firstMatch('${state.stdout}')?.group(1);
  return shown == 'true' ? null : 'the input method says mInputShown=$shown';
}

/// Presses Wait on Android's own "isn't responding" dialog when one of another
/// app's, such as System UI's, holds the focus on [device], with a warning in
/// the run's log. By key, since a press waits for the app that isn't
/// responding. Wait is the lowest button and the down arrow stops there; Tab
/// goes round to Close app, which would end that app and restart Kapy Notes'
/// page. Kapy Notes' own dialog is left alone. Null once no such dialog holds
/// the focus.
Future<String?> _putAwaySystemDialog(String device) async {
  final dialog = RegExp(
    r'mCurrentFocus=.*Application Not Responding: ([\w.:]+)',
  );
  String? app;
  for (var attempt = 0; attempt < 3; attempt++) {
    final windows = await _adbShell(device, ['dumpsys', 'window']);
    app = dialog.firstMatch('${windows.stdout}')?.group(1);
    if (app == null || app.startsWith(_app)) return null;
    stdout.writeln(
      "::warning::Android's \"$app isn't responding\" dialog held the focus; "
      'pressing Wait',
    );
    await _adbShell(device, [
      'input',
      'keyevent',
      'KEYCODE_DPAD_DOWN',
      'KEYCODE_DPAD_DOWN',
      'KEYCODE_DPAD_DOWN',
      'KEYCODE_ENTER',
    ]);
    await Future<void>.delayed(const Duration(seconds: 1));
  }
  return 'the dialog for $app stayed up';
}

/// Runs `adb shell` on [device], and returns its output and how it ended.
Future<ProcessResult> _adbShell(String device, List<String> arguments) =>
    Process.run('adb', ['-s', device, 'shell', ...arguments]);

/// Whether the emulator's lock screen was switched off before a test's
/// `lock` switched it on, as `locksettings get-disabled` said, for `unlock`
/// to put back.
String? _lockScreenWasDisabled;

/// Locks [device]. An emulator starts with its lock screen switched off, so
/// waking it would show the app again and nothing of what a locked phone
/// shows. Its swipe lock screen goes on first.
Future<String?> _lock(String device) async {
  final was = await _adbShell(device, ['locksettings', 'get-disabled']);
  _lockScreenWasDisabled ??= '${was.stdout}'.trim();
  for (final step in [
    ['locksettings', 'set-disabled', 'false'],
    ['input', 'keyevent', 'KEYCODE_SLEEP'],
  ]) {
    final result = await _adbShell(device, step);
    if (result.exitCode != 0) return '${step.join(' ')}: ${result.stderr}';
  }
  return null;
}

/// Wakes [device], swipes its lock screen away, and switches the lock screen
/// back off if `lock` found it off, for the tests that run after.
Future<String?> _unlock(String device) async {
  for (final step in [
    ['input', 'keyevent', 'KEYCODE_WAKEUP'],
    ['wm', 'dismiss-keyguard'],
    if (_lockScreenWasDisabled case 'true' || 'false')
      ['locksettings', 'set-disabled', _lockScreenWasDisabled!],
  ]) {
    final result = await _adbShell(device, step);
    if (result.exitCode != 0) return '${step.join(' ')}: ${result.stderr}';
  }
  _lockScreenWasDisabled = null;
  return null;
}

/// The emulator filming its own screen, from a test's `film` to its `cut`.
Future<int>? _filming;

/// Films the next 90 seconds of [device]'s screen, for the Play Console's
/// foreground-service declaration, which asks for a video of what the
/// service is for.
Future<String?> _film(String device) async {
  final film = await Process.start('adb', [
    '-s',
    device,
    'shell',
    'screenrecord',
    '--time-limit',
    '90',
    '/sdcard/recording-away.mp4',
  ]);
  unawaited(film.stdout.drain<void>());
  unawaited(film.stderr.drain<void>());
  _filming = film.exitCode;
  return null;
}

/// Saves the film as `build/screenshots/recording-away.mp4` once it ends.
Future<String?> _cut(String device) async {
  final filming = _filming;
  if (filming == null) return 'nothing was filmed';
  _filming = null;
  await filming;
  final pull = await Process.run('adb', [
    '-s',
    device,
    'pull',
    '/sdcard/recording-away.mp4',
    'build/screenshots/recording-away.mp4',
  ]);
  return pull.exitCode == 0 ? null : '${pull.stderr}'.trim();
}

/// Presses whatever on [device]'s screen is labelled [label], as found in
/// the screen's accessibility tree, or with [expand], the arrow on the same
/// line as it, which unfolds a folded notification as a person does.
///
/// The tree goes to a file on the device and is read back from there: with
/// no terminal behind `adb exec-out`, a dump to /dev/tty comes back empty.
/// A screen that is still moving cannot be dumped, so it is tried again, and
/// one that has gone dark is lit first, as a lock screen does after seconds.
Future<String?> _tapLabel(
  String device,
  String label, {
  bool expand = false,
}) async {
  const window = '/sdcard/kapynotes-window.xml';
  final bounds = RegExp(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"');
  List<List<int>> boxes(String tree, String attribute) => [
    for (final node in RegExp('<node [^>]*>').allMatches(tree))
      if (node[0]!.toLowerCase().contains(attribute.toLowerCase()))
        if (bounds.firstMatch(node[0]!) case final box?)
          [for (var i = 1; i <= 4; i++) int.parse(box[i]!)],
  ];
  int middle(List<int> box) => (box[1] + box[3]) ~/ 2;
  String seen(String tree, String attribute) => {
    for (final value in RegExp(' $attribute="([^"]+)"').allMatches(tree))
      value[1],
  }.join(', ');
  var why = '';
  for (var attempt = 0; attempt < 3; attempt++) {
    if (attempt > 0) await Future<void>.delayed(const Duration(seconds: 1));
    await _adbShell(device, ['input', 'keyevent', 'KEYCODE_WAKEUP']);
    await _adbShell(device, ['rm', '-f', window]);
    final dump = await _adbShell(device, ['uiautomator', 'dump', window]);
    final tree = '${(await _adbShell(device, ['cat', window])).stdout}';
    final labelled = boxes(tree, 'text="$label"');
    if (labelled.isEmpty) {
      why =
          'nothing on screen says $label, only ${seen(tree, 'text')}: '
          '${dump.stdout}${dump.stderr}';
      continue;
    }
    final title = labelled.first;
    final arrows = boxes(tree, 'resource-id="android:id/expand_button"');
    if (expand && arrows.isEmpty) {
      why = 'no arrow beside $label, among ${seen(tree, 'resource-id')}';
      continue;
    }
    int away(List<int> box) => (middle(box) - middle(title)).abs();
    final target = expand
        ? arrows.reduce((a, b) => away(a) <= away(b) ? a : b)
        : title;
    _lastTap = ['${(target[0] + target[2]) ~/ 2}', '${middle(target)}'];
    return _tapAgain(device);
  }
  return why.trim();
}

/// Prints the last of what [device], a simulator, logged in the past few
/// minutes about the recording's Live Activity and about Remove noise's time
/// out of sight, to read in a run's log: whether ActivityKit started the
/// activity, whether the widget extension drew it, and whether iOS took
/// noise removal's continued processing task.
/// Leaves [names] from integration_test/share_fixtures in the App Group's
/// share inbox on simulator [device], as the Share extension leaves a share
/// (ios/ShareExtension/ShareViewController.swift): copied into
/// `.tmp-<id>`, with its share.json, renamed to `<id>`, and then word of it
/// posted for a running Kapy Notes.
///
/// With [text], its words and title go in the share.json too, as the Share
/// extension writes what it reads of shared text.
Future<String?> _shareInGroup(
  String device,
  List<String> names, {
  ({String text, String? subject})? text,
}) async {
  const types = {'jpg': 'image/jpeg', 'mp4': 'video/mp4', 'm4a': 'audio/mp4'};
  final group = await Process.run('xcrun', [
    'simctl',
    'get_app_container',
    device,
    _app,
    'group.com.kapybara.kapynotes',
  ]);
  if (group.exitCode != 0) {
    return 'no App Group container: ${group.stderr}'.trim();
  }
  final inbox = Directory('${'${group.stdout}'.trim()}/share_inbox');
  final random = Random.secure();
  final id = [
    for (var i = 0; i < 32; i++) random.nextInt(16).toRadixString(16),
  ].join();
  final uuid =
      '${id.substring(0, 8)}-${id.substring(8, 12)}-${id.substring(12, 16)}-'
      '${id.substring(16, 20)}-${id.substring(20)}';
  final tmp = Directory('${inbox.path}/.tmp-$uuid')
    ..createSync(recursive: true);
  final files = <Map<String, Object>>[];
  for (final name in names) {
    final copy = File(
      'integration_test/share_fixtures/$name',
    ).copySync('${tmp.path}/$name');
    files.add({
      'file': name,
      'mime': types[name.split('.').last] ?? 'application/octet-stream',
      'bytes': copy.lengthSync(),
    });
  }
  File('${tmp.path}/share.json').writeAsStringSync(
    jsonEncode({
      'version': 1,
      'files': files,
      'over': 0,
      'unread': 0,
      'tooBig': <String>[],
      if (text != null) ...{'text': text.text, 'subject': ?text.subject},
    }),
  );
  tmp.renameSync('${inbox.path}/$uuid');
  final told = await Process.run('xcrun', [
    'simctl',
    'spawn',
    device,
    'notifyutil',
    '-p',
    'com.kapybara.kapynotes.shared',
  ]);
  return told.exitCode == 0 ? null : 'notifyutil: ${told.stderr}'.trim();
}

/// Shares a photo with Kapy Notes as a person does on simulator [device],
/// in one go, since Kapy Notes and the test in it are put away meanwhile:
/// `share-sheet:FILE|BUTTON` puts integration_test/share_fixtures/FILE in
/// Photos, opens it there, presses Share and Kapy Notes in the share sheet,
/// saves the screen as share-sheet-iphone, and presses BUTTON in Kapy Notes'
/// own sheet, `ask` for Ask Kapy or `note` for Add to Notes, which opens
/// Kapy Notes. Where Kapy Notes doesn't come to the front by itself, that is
/// the error, and it is opened again for the test in it to hear. `look`
/// only looks at the sheet, closes Photos under it, and opens Kapy Notes
/// again itself. FILE,FILE selects the newest photos in Photos and shares
/// them together.
///
/// `|off` after BUTTON is for Kapy AI switched off, whose sheet has only
/// Add to Notes, saved as share-sheet-kapy-ai-off-iphone; `|dark` names
/// the screenshot share-sheet-dark-iphone, for a test that went dark first;
/// `|largest` shows the sheet at the largest text size, as
/// share-sheet-largest-iphone, and puts the size back.
/// Each press in Photos is by its label, through AXe's [answer]; where one
/// isn't on the screen the run's log gets what the screen holds. In Kapy
/// Notes' sheet, which AXe can't see into, each is by place.
Future<String?> _shareFromPhotos(
  String device,
  String request,
  Future<String?> Function(String label) answer,
  Future<String?> Function(int x, int y) touch,
) async {
  final parts = [...request.split('|'), '', ''];
  final [files, button, mode, ...] = parts;
  final names = files.split(',');
  final largest = mode == 'largest';
  // The buttons sit at the bottom edge, Add to Notes last, whatever height
  // the sheet is given: each is pressed where it is with the home
  // indicator's 34 points below the sheet's content or with none.
  final ({String what, int x, int y})? press = switch (button) {
    'ask' => (what: 'pressing Ask Kapy', x: 201, y: 754),
    'note' => (what: 'pressing Add to Notes', x: 201, y: 816),
    _ => null,
  };
  if (press == null && button != 'look') return 'no button "$button"';
  final shot = switch (mode) {
    'off' => 'share-sheet-kapy-ai-off-iphone',
    'dark' => 'share-sheet-dark-iphone',
    'largest' => 'share-sheet-largest-iphone',
    _ => 'share-sheet-iphone',
  };
  Future<String?> xcrun(List<String> arguments) async {
    final result = await Process.run('xcrun', arguments);
    return result.exitCode == 0
        ? null
        : 'xcrun ${arguments.join(' ')}: ${result.stderr}'.trim();
  }

  Future<String?> textSize(String size) =>
      xcrun(['simctl', 'ui', device, 'content_size', size]);
  if (largest) {
    final sized = await textSize('accessibility-extra-extra-extra-large');
    if (sized != null) return sized;
  }

  for (final name in names) {
    final added = await xcrun([
      'simctl',
      'addmedia',
      device,
      'integration_test/share_fixtures/$name',
    ]);
    if (added != null) return added;
  }
  final opened = await xcrun([
    'simctl',
    'launch',
    '--terminate-running-process',
    device,
    'com.apple.mobileslideshow',
  ]);
  if (opened != null) return opened;
  // Photos' first launch says what's new over the library, until Continue,
  // and asks to send notifications.
  for (var attempt = 0; attempt < 12; attempt++) {
    await Future<void>.delayed(const Duration(seconds: 2));
    final screen =
        '${(await Process.run('axe', ['describe-ui', '--udid', device])).stdout}';
    if (screen.contains('Would Like to Send You Notifications')) {
      await answer('Don’t Allow');
    } else if (screen.contains('What’s New')) {
      await answer('Continue');
    } else if (screen.contains('"Photo, ')) {
      break;
    }
  }

  Future<String?> step(String what, Future<String?> Function() press) async {
    for (var attempt = 0; attempt < 5; attempt++) {
      await _refusePhotosNotifications(device);
      final error = await press();
      if (error == null) {
        await Future<void>.delayed(const Duration(seconds: 2));
        return null;
      }
      // A system question, or Photos' What's New, that came up late is
      // answered, as a person would.
      final late =
          '${(await Process.run('axe', ['describe-ui', '--udid', device])).stdout}';
      await answer(late.contains('What’s New') ? 'Continue' : 'Don’t Allow');
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    final screen = await Process.run('axe', ['describe-ui', '--udid', device]);
    final labels = RegExp(
      r'"AXLabel" : "([^"]*)"',
    ).allMatches('${screen.stdout}').map((label) => label[1]).toSet();
    stderr.writeln('The screen when $what failed: ${labels.join(' | ')}');
    return 'could not $what';
  }

  final sent = await _sendFromPhotos(
    device,
    answer,
    touch,
    step,
    shot: shot,
    press: press,
    photos: names.length,
  );
  if (press == null) {
    // Photos going takes its share sheet, and Kapy Notes' in it, along.
    await xcrun(['simctl', 'terminate', device, 'com.apple.mobileslideshow']);
    await Future<void>.delayed(const Duration(seconds: 2));
  }
  if (largest) await textSize('large');
  if (press == null) {
    return await xcrun(['simctl', 'launch', device, _app]) ?? sent;
  }
  final error = sent ?? await _waitForKapyNotes(device);
  if (error == null) return null;
  await _shareExtensionLog(device);
  // Kapy Notes is opened again, for the test in it to hear what went wrong.
  return await xcrun(['simctl', 'launch', device, _app]) ?? error;
}

/// Shares a web page with Kapy Notes as a person does on simulator
/// [device]: `share-sheet-safari:BUTTON|MODE` opens https://example.com in
/// Safari, presses Share and Kapy Notes in the share sheet, saves the screen
/// as share-sheet-link-iphone (share-sheet-link-dark-iphone with `|dark`),
/// and presses BUTTON in Kapy Notes' own sheet, `ask` or `note`, as
/// `share-sheet:` does for a photo, then waits for Kapy Notes to open.
Future<String?> _shareFromSafari(
  String device,
  String request,
  Future<String?> Function(String label) answer,
) async {
  final [button, mode, ...] = [...request.split('|'), '', ''];
  final label = switch (button) {
    'ask' => 'Ask Kapy',
    'note' => 'Add to Notes',
    _ => null,
  };
  if (label == null) return 'no button "$button"';
  final shot = mode == 'dark'
      ? 'share-sheet-link-dark-iphone'
      : 'share-sheet-link-iphone';
  Future<String?> xcrun(List<String> arguments) async {
    final result = await Process.run('xcrun', arguments);
    return result.exitCode == 0
        ? null
        : 'xcrun ${arguments.join(' ')}: ${result.stderr}'.trim();
  }

  Future<String> screen() async =>
      '${(await Process.run('axe', ['describe-ui', '--udid', device])).stdout}';

  Future<String?> step(
    String what,
    Future<String?> Function() act, {
    int attempts = 5,
  }) async {
    String? error;
    for (var attempt = 0; attempt < attempts; attempt++) {
      await _refusePhotosNotifications(device);
      error = await act();
      await Future<void>.delayed(const Duration(seconds: 2));
      if (error == null) return null;
    }
    final labels = RegExp(
      r'"AXLabel" : "([^"]*)"',
    ).allMatches(await screen()).map((label) => label[1]).toSet();
    stderr.writeln(
      'The screen when $what failed ($error): ${labels.join(' | ')}',
    );
    await _readScreen(device, 'share-sheet-safari-failed');
    return 'could not $what';
  }

  final opened = await xcrun([
    'simctl',
    'openurl',
    device,
    'https://example.com',
  ]);
  if (opened != null) return opened;
  await Future<void>.delayed(const Duration(seconds: 8));
  final sent =
      await step('press Share in Safari', () async {
        if (await answer('Share') == null) return null;
        // Safari's compact bar keeps Share in its Page Menu (under More
        // before iOS 26).
        if (await answer('Page Menu') != null && await answer('More') != null) {
          return 'no Page Menu';
        }
        await Future<void>.delayed(const Duration(seconds: 1));
        return answer('Share');
      }) ??
      await step('choose Kapy Notes', () async {
        final named = await answer('Kapy Notes');
        if (named == null) return null;
        final felt = await _tapByFeel(device, 'Kapy Notes');
        return felt == null ? null : '$named; $felt';
      }, attempts: 1) ??
      await Future<void>.delayed(
        const Duration(seconds: 4),
      ).then((_) => _readScreen(device, shot)) ??
      // A link's sheet keeps its buttons under its tile, wherever that
      // ends, so they are found by their names.
      await step('press $label', () async {
        final named = await answer(label);
        if (named == null) return null;
        final felt = await _tapByFeel(
          device,
          label,
          rows: [for (var y = 100; y <= 850; y += 30) y],
        );
        return felt == null ? null : '$named; $felt';
      }, attempts: 1);
  final error = sent ?? await _waitForKapyNotes(device);
  if (error == null) return null;
  await _shareExtensionLog(device);
  return await xcrun(['simctl', 'launch', device, _app]) ?? error;
}

/// Taps what is labelled [label] on simulator [device], found by asking AXe
/// what is at one point after another down the lower half of the screen.
/// AXe's read of Safari's tree has left Safari's share sheet out while it was
/// up, so a label tap could not find anything on it. What AXe gives for a
/// point is the element there with everything inside it, so [label] inside it
/// is tapped at the middle of its own frame, once a look there finds it.
Future<String?> _tapByFeel(
  String device,
  String label, {
  List<int>? rows,
}) async {
  bool named(Map<String, dynamic>? node) => node?['AXLabel'] == label;
  Rectangle<num>? frameOf(Map<String, dynamic>? node) =>
      switch (node?['frame']) {
        {
          'x': final num x,
          'y': final num y,
          'width': final num w,
          'height': final num h,
        } =>
          Rectangle(x, y, w, h),
        _ => null,
      };
  Point<num> middle(Rectangle<num> frame) =>
      Point(frame.left + frame.width / 2, frame.top + frame.height / 2);

  // A look after the tap only goes in the log: what came up over Safari
  // can be missing from AXe's read, as Safari's sheet was, so a tap that
  // worked could still read as [label].
  Future<String?> tapAt(Point<num> point) async {
    final where = '${point.x.round()},${point.y.round()}';
    stderr.writeln('Tapping $label at $where');
    final tapped = await Process.run('axe', [
      'tap',
      '-x',
      '${point.x.round()}',
      '-y',
      '${point.y.round()}',
      '--udid',
      device,
    ]);
    if (tapped.exitCode != 0) return 'axe tap: ${tapped.stderr}'.trim();
    await Future<void>.delayed(const Duration(seconds: 3));
    final after = await _elementsAt(device, point);
    if (named(after?.firstOrNull)) {
      stderr.writeln('$label still reads at $where 3 s after the tap');
    }
    return null;
  }

  var seen = '';
  final until = DateTime.now().add(const Duration(seconds: 90));
  // An iPhone's share sheet has its row of apps about two thirds down,
  // under what is shared, so the rows from there down are read first. A
  // cell there is 82 points wide, so a look every 80 across finds each.
  for (final y
      in rows ??
          [
            for (var y = 610; y <= 850; y += 30) y,
            for (var y = 580; y >= 400; y -= 30) y,
          ]) {
    for (var x = 20; x <= 380; x += 80) {
      if (DateTime.now().isAfter(until)) {
        return 'no $label by feel in 90 s, up to $x,$y$seen';
      }
      final there = await _elementsAt(device, Point(x, y));
      if (there == null || there.isEmpty) continue;
      if (named(there.first)) {
        final frame = frameOf(there.first);
        return tapAt(
          frame != null && frame.containsPoint(Point(x, y))
              ? middle(frame)
              : Point(x, y),
        );
      }
      for (final node in there.skip(1).where(named)) {
        final frame = frameOf(node);
        if (frame == null) continue;
        final at = await _elementsAt(device, middle(frame));
        final found = at?.firstOrNull;
        final inside = frameOf(found);
        if (named(found) ||
            (inside != null && frame.containsRectangle(inside))) {
          return tapAt(middle(frame));
        }
        seen =
            '; $label is inside what is at $x,$y, framed $frame, but at its '
            'middle is ${found?['AXLabel'] ?? found?['type']} framed $inside';
        stderr.writeln(seen.substring(2));
      }
    }
  }
  return 'no $label by feel$seen';
}

/// Every element AXe finds at [point] of simulator [device]: the one there
/// first, then what is inside it. Null if AXe gave nothing in 15 s.
Future<List<Map<String, dynamic>>?> _elementsAt(
  String device,
  Point<num> point,
) async {
  final there = await _axeWithin([
    'describe-ui',
    '--point',
    '${point.x.round()},${point.y.round()}',
    '--udid',
    device,
  ]);
  if (there == null) return null;
  final Object? read;
  try {
    read = jsonDecode(there);
  } on FormatException {
    return null;
  }
  final all = <Map<String, dynamic>>[];
  void visit(Object? node) {
    if (node is List) {
      node.forEach(visit);
    } else if (node is Map<String, dynamic>) {
      all.add(node);
      visit(node['children']);
    }
  }

  visit(read);
  return all;
}

/// Answers Photos' question about sending notifications on simulator
/// [device] with Don’t Allow, while it is up. It can come up late, over
/// Photos or over the app Photos handed a share to, and every press and
/// wait after it would land on it instead.
Future<void> _refusePhotosNotifications(String device) async {
  for (var attempt = 0; attempt < 3; attempt++) {
    final screen = await _axeWithin(['describe-ui', '--udid', device]);
    if (screen == null ||
        !screen.contains('Would Like to Send You Notifications')) {
      return;
    }
    stderr.writeln('Photos asked to send notifications: Don’t Allow');
    await _axeWithin(['tap', '--label', 'Don’t Allow', '--udid', device]);
    await Future<void>.delayed(const Duration(seconds: 1));
  }
}

/// What AXe says to [arguments], or null if it isn't there or takes more
/// than 15 s: a look that only might find something never holds a test up.
Future<String?> _axeWithin(List<String> arguments) async {
  final Process process;
  try {
    process = await Process.start('axe', arguments);
  } on ProcessException {
    return null;
  }
  final out = process.stdout.transform(systemEncoding.decoder).join();
  unawaited(process.stderr.drain<void>());
  try {
    await process.exitCode.timeout(const Duration(seconds: 15));
  } on TimeoutException {
    process.kill();
    stderr.writeln('axe ${arguments.first} took over 15 s; going on');
    return null;
  }
  return out;
}

/// Waits up to 15 s for Kapy Notes to be the app in front on simulator
/// [device], as AXe sees it, saying in the log what is in front meanwhile.
Future<String?> _waitForKapyNotes(String device) async {
  var front = '';
  for (var attempt = 0; attempt < 15; attempt++) {
    await Future<void>.delayed(const Duration(seconds: 1));
    await _refusePhotosNotifications(device);
    final screen = await Process.run('axe', ['describe-ui', '--udid', device]);
    final Object? tree;
    try {
      tree = jsonDecode('${screen.stdout}');
    } on FormatException {
      continue;
    }
    final apps = [
      for (final node in tree is List ? tree : [tree])
        if (node is Map && node['type'] == 'Application') '${node['AXLabel']}',
    ];
    front = apps.join(', ');
    stderr.writeln('In front: $front');
    if (apps.contains('Kapy Notes')) return null;
  }
  return 'Kapy Notes did not open from its sheet (in front: $front)';
}

/// What the Share extension logged on simulator [device], and any crash of
/// it the host's diagnostic reports hold, for the run's log.
Future<void> _shareExtensionLog(String device) async {
  final log = await Process.run('xcrun', [
    'simctl',
    'spawn',
    device,
    'log',
    'show',
    '--last',
    '5m',
    '--style',
    'compact',
    '--predicate',
    'process == "ShareExtension" OR eventMessage CONTAINS "ShareExtension"',
  ]);
  final lines = '${log.stdout}'.trim().split('\n');
  stderr.writeln(
    'The Share extension\'s log:\n'
    '${lines.skip(lines.length > 80 ? lines.length - 80 : 0).join('\n')}',
  );
  final reports = Directory(
    '${Platform.environment['HOME']}/Library/Logs/DiagnosticReports',
  );
  if (!reports.existsSync()) return;
  for (final report in reports.listSync()) {
    final name = report.uri.pathSegments.last;
    if (!name.startsWith('ShareExtension') || report is! File) continue;
    final text = report.readAsStringSync();
    stderr.writeln(
      'Crash report $name:\n'
      '${text.substring(0, text.length < 6000 ? text.length : 6000)}',
    );
  }
}

Future<String?> _sendFromPhotos(
  String device,
  Future<String?> Function(String label) answer,
  Future<String?> Function(int x, int y) touch,
  Future<String?> Function(String what, Future<String?> Function() press)
  step, {
  required String shot,
  required ({String what, int x, int y})? press,
  int photos = 1,
}) async {
  // AXe never sees into the extension, so its sheet is given a moment to
  // come up, and from there everything is pressed by place on CI's
  // iPhone 17, each step said in the log.
  Future<String?> byPlace(String what, Future<String?> Function() press) async {
    stderr.writeln('Kapy Notes\' sheet: $what');
    await _refusePhotosNotifications(device);
    final error = await press();
    await Future<void>.delayed(const Duration(milliseconds: 800));
    return error == null ? null : 'could not $what: $error';
  }

  // Photos comes back on the photo shared last, if there was one: back to
  // the library first, where the newest photo is.
  if (await answer('Back') == null) {
    await Future<void>.delayed(const Duration(seconds: 2));
  }
  final chosen = photos == 1
      ? await step('open the photo', () => _tapNewestPhoto(device)) ??
            // Photos can let the first tap on the photo go while its grid
            // settles, so a photo that didn't open is tapped again.
            await step('press Share', () async {
              if (await answer('Share') == null) return null;
              await _tapNewestPhoto(device);
              await Future<void>.delayed(const Duration(seconds: 2));
              return answer('Share');
            })
      : await step('press Select', () => answer('Select')) ??
            await step(
              'select the newest $photos photos',
              () => _tapNewestPhoto(device, count: photos),
            ) ??
            await step('press Share', () => answer('Share'));
  return chosen ??
      await step('choose Kapy Notes', () => answer('Kapy Notes')) ??
      await byPlace('waiting for it to come up', () async {
        await Future<void>.delayed(const Duration(seconds: 4));
        return null;
      }) ??
      await _readScreen(device, shot) ??
      (press == null
          // Only looked at: once more, later, for a sheet slow to draw.
          ? await byPlace('looking again', () async {
                  await Future<void>.delayed(const Duration(seconds: 8));
                  return null;
                }) ??
                await _readScreen(device, '$shot-later')
          : await byPlace(press.what, () => touch(press.x, press.y)));
}

/// Taps the newest photo AXe finds in Photos' library grid on simulator
/// [device]: one from this year, whose label names no year, or else the last
/// one listed.
Future<String?> _tapNewestPhoto(String device, {int count = 1}) async {
  final screen = await Process.run('axe', ['describe-ui', '--udid', device]);
  if (screen.exitCode != 0) return 'axe describe-ui: ${screen.stderr}'.trim();
  final all = <Map<String, dynamic>>[];
  final thisYear = <Map<String, dynamic>>[];
  void visit(Object? node) {
    if (node is List) {
      node.forEach(visit);
    } else if (node is Map<String, dynamic>) {
      final label = '${node['AXLabel'] ?? ''}';
      final one =
          label.startsWith('Photo, ') &&
          'Photo, '.allMatches(label).length == 1 &&
          node['frame'] is Map;
      if (one) {
        all.add(node);
        if (!RegExp(r', \d{4},').hasMatch(label)) thisYear.add(node);
      }
      visit(node['children']);
    }
  }

  try {
    visit(jsonDecode('${screen.stdout}'));
  } on FormatException {
    return 'axe describe-ui said no JSON';
  }
  final pool = thisYear.length >= count ? thisYear : all;
  if (pool.length < count) return 'not $count photos on the screen';
  for (final photo in pool.sublist(pool.length - count)) {
    final frame = photo['frame'] as Map<String, dynamic>;
    final x = (frame['x'] as num) + (frame['width'] as num) / 2;
    final y = (frame['y'] as num) + (frame['height'] as num) / 2;
    final tapped = await Process.run('axe', [
      'tap',
      '-x',
      '${x.round()}',
      '-y',
      '${y.round()}',
      '--udid',
      device,
    ]);
    if (tapped.exitCode != 0) return 'axe tap: ${tapped.stderr}'.trim();
    if (count > 1) await Future<void>.delayed(const Duration(seconds: 1));
  }
  return null;
}

Future<String?> _systemLog(String device) async {
  final log = await Process.run('xcrun', [
    'simctl',
    'spawn',
    device,
    'log',
    'show',
    '--last',
    '4m',
    '--style',
    'compact',
    '--predicate',
    'eventMessage CONTAINS[c] "RecordingAttributes" OR '
        'process == "WriteNoteWidgetExtension" OR '
        'eventMessage CONTAINS[c] "noise removal" OR '
        'eventMessage CONTAINS[c] ".noise."',
  ]);
  final lines = '${log.stdout}'.trim().split('\n');
  stderr.writeln(
    lines.sublist(lines.length > 80 ? lines.length - 80 : 0).join('\n'),
  );
  return log.exitCode == 0 ? null : '${log.stderr}'.trim();
}

/// Where `_tapLabel` last pressed, as `input tap` takes it.
List<String>? _lastTap;

/// Presses where [device] was last pressed: the same button, or whatever
/// has taken its place since, with the screen lit first.
Future<String?> _tapAgain(String device) async {
  final at = _lastTap;
  if (at == null) return 'nothing has been pressed yet';
  await _adbShell(device, ['input', 'keyevent', 'KEYCODE_WAKEUP']);
  final tap = await _adbShell(device, ['input', 'tap', ...at]);
  return tap.exitCode == 0 ? null : '${tap.stderr}'.trim();
}

/// The recording of the device's screen under way, from `record:<name>`
/// until `record-stop`, and the name it is saved under, as
/// `build/screenshots/<name>.mp4`.
({Process process, String name})? _recording;

Future<String?> _record(String device, String name) async {
  if (!_name.hasMatch(name)) return 'not a recording name: $name';
  if (_recording case final going?) return 'already recording ${going.name}';
  await Directory('build/screenshots').create(recursive: true);
  if (_isSimulator(device)) {
    await _endLeftoverRecorder(device);
    // A film's status bar says the same on every take: 9:41, full bars and
    // a full battery.
    await Process.run('xcrun', [
      'simctl',
      'status_bar',
      device,
      'override',
      '--time',
      '9:41',
      '--dataNetwork',
      'wifi',
      '--wifiMode',
      'active',
      '--wifiBars',
      '3',
      '--cellularMode',
      'active',
      '--cellularBars',
      '4',
      '--batteryState',
      'charged',
      '--batteryLevel',
      '100',
    ]);
  }
  final process = _isSimulator(device)
      ? await Process.start('xcrun', [
          'simctl',
          'io',
          device,
          'recordVideo',
          '--codec=h264',
          '--force',
          'build/screenshots/$name.mp4',
        ])
      : await Process.start('adb', [
          '-s',
          device,
          'shell',
          'screenrecord',
          '--bit-rate',
          '8000000',
          '/sdcard/kapynotes-$name.mp4',
        ]);
  _recording = (process: process, name: name);
  // Both recorders take a moment to begin.
  await Future<void>.delayed(const Duration(seconds: 2));
  return null;
}

/// Ends a recorder a run stopped part way left going on simulator [device]:
/// the next one on the same screen would otherwise fail as it ends.
Future<void> _endLeftoverRecorder(String device) async {
  final pattern = 'simctl io $device recordVideo';
  final found = await Process.run('pgrep', ['-f', pattern]);
  if (found.exitCode != 0) return;
  stderr.writeln('Ending a recorder an earlier run left going');
  await Process.run('pkill', ['-INT', '-f', pattern]);
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if ((await Process.run('pgrep', ['-f', pattern])).exitCode != 0) return;
  }
  await Process.run('pkill', ['-KILL', '-f', pattern]);
}

Future<String?> _stopRecording(String device) async {
  final recording = _recording;
  if (recording == null) return 'nothing is recording';
  _recording = null;
  final (:process, :name) = recording;
  if (_isSimulator(device)) {
    process.kill(ProcessSignal.sigint);
    final code = await process.exitCode.timeout(const Duration(seconds: 30));
    await Process.run('xcrun', ['simctl', 'status_bar', device, 'clear']);
    return code == 0 ? null : 'recordVideo ended with $code';
  }
  final stop = await Process.run('adb', [
    '-s',
    device,
    'shell',
    'pkill',
    '-INT',
    'screenrecord',
  ]);
  if (stop.exitCode != 0) return 'screenrecord: ${stop.stderr}'.trim();
  await process.exitCode.timeout(const Duration(seconds: 30));
  // The file is whole only once screenrecord has written its index.
  await Future<void>.delayed(const Duration(seconds: 1));
  final file = '/sdcard/kapynotes-$name.mp4';
  final pull = await Process.run('adb', [
    '-s',
    device,
    'pull',
    file,
    'build/screenshots/$name.mp4',
  ]);
  await Process.run('adb', ['-s', device, 'shell', 'rm', file]);
  return pull.exitCode == 0 ? null : '${pull.stderr}'.trim();
}

/// Saves what [device]'s screen shows as
/// `build/screenshots/<name>-device.png`, or says why it could not.
///
/// simctl's screenshot of a simulator leaves out the Dynamic Island, so an
/// [island] shot is read with AXe when it is on the PATH, as on CI. AXe takes
/// the screen's sRGB for Display P3, which oversaturates it (#CF7A57 comes
/// out #DD754E), so it reads no other shot.
Future<String?> _readScreen(
  String device,
  String name, {
  bool island = false,
}) async {
  final file = File('build/screenshots/$name-device.png');
  await file.parent.create(recursive: true);
  if (device == 'macos') return _readMacWindow(file);
  if (device == 'windows') return _readWindowsWindow(file);
  if (_isSimulator(device)) {
    final simctl = ['simctl', 'io', device, 'screenshot', file.path];
    ProcessResult read;
    try {
      read = island
          ? await Process.run('axe', [
              'screenshot',
              '--udid',
              device,
              '--output',
              file.path,
            ])
          : await Process.run('xcrun', simctl);
    } on ProcessException {
      read = await Process.run('xcrun', simctl);
    }
    return read.exitCode == 0 ? null : '${read.stderr}'.trim();
  }
  final read = await Process.run('adb', [
    '-s',
    device,
    'exec-out',
    'screencap',
    '-p',
  ], stdoutEncoding: null);
  if (read.exitCode != 0) return '${read.stderr}'.trim();
  await file.writeAsBytes(read.stdout as List<int>);
  return null;
}

/// The app's own window on a Mac, as the screen shows it, title bar and
/// all, without its shadow: what `screencapture -l` reads, given the window's
/// number, which only CoreGraphics knows.
Future<String?> _readMacWindow(File file) async {
  final script = File('${Directory.systemTemp.path}/kapynotes_window.swift');
  await script.writeAsString(r'''
import CoreGraphics
let windows = CGWindowListCopyWindowInfo(
  [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
for window in windows where (window[kCGWindowLayer as String] as? Int) == 0
  && (window[kCGWindowOwnerName as String] as? String) == "Kapy Notes" {
  print(window[kCGWindowNumber as String]!)
  break
}
''');
  final found = await Process.run('xcrun', ['swift', script.path]);
  final number = '${found.stdout}'.trim();
  if (found.exitCode != 0 || number.isEmpty) {
    return 'no Kapy Notes window on screen: ${found.stderr}'.trim();
  }
  final read = await Process.run('screencapture', [
    '-x',
    '-o',
    '-l$number',
    file.path,
  ]);
  return read.exitCode == 0 ? null : '${read.stderr}'.trim();
}

/// The app's own window on Windows, as the screen shows it, title bar and
/// all: the window's frame as Windows draws it (DWM's bounds, without the
/// invisible resize border), copied off the screen at its own pixels.
Future<String?> _readWindowsWindow(File file) async {
  final script = File('${Directory.systemTemp.path}\\kapynotes_window.ps1');
  await script.writeAsString(r'''
param([string] $Out)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class KapyWindow {
  [DllImport("user32.dll")] public static extern bool SetProcessDpiAwarenessContext(IntPtr value);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr FindWindow(string cls, string title);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
  [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr window, int what, out Rect rect, int size);
  [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
}
"@
[KapyWindow]::SetProcessDpiAwarenessContext([IntPtr](-4)) | Out-Null
$window = [KapyWindow]::FindWindow($null, 'Kapy Notes')
if ($window -eq [IntPtr]::Zero) {
  $app = Get-Process -Name kapy_notes -ErrorAction SilentlyContinue |
    Where-Object { $_.MainWindowHandle -ne [IntPtr]::Zero } | Select-Object -First 1
  if ($app) { $window = $app.MainWindowHandle }
}
if ($window -eq [IntPtr]::Zero) {
  $names = Get-Process | Where-Object { $_.MainWindowTitle } | ForEach-Object { "$($_.ProcessName): $($_.MainWindowTitle)" }
  throw "no Kapy Notes window among: $($names -join '; ')"
}
[KapyWindow]::SetForegroundWindow($window) | Out-Null
Start-Sleep -Milliseconds 500
$rect = New-Object KapyWindow+Rect
if ([KapyWindow]::DwmGetWindowAttribute($window, 9, [ref] $rect, 16) -ne 0) { throw 'no frame bounds' }
$width = $rect.Right - $rect.Left
$height = $rect.Bottom - $rect.Top
$image = New-Object System.Drawing.Bitmap $width, $height
$graphics = [System.Drawing.Graphics]::FromImage($image)
$graphics.CopyFromScreen($rect.Left, $rect.Top, 0, 0, $image.Size)
$image.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
''');
  final read = await Process.run('powershell', [
    '-NoProfile',
    '-ExecutionPolicy',
    'Bypass',
    '-File',
    script.path,
    file.absolute.path,
  ]);
  return read.exitCode == 0 ? null : '${read.stdout}${read.stderr}'.trim();
}
