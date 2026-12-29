// One copy of Kapy Notes at a time (lib/core/one_copy.dart and
// macos/Runner/OneCopy.swift), on a real Mac, sandboxed as the app ships:
//
// - the lock: another process is refused it while the app holds it, and gets
//   it once the app lets go, and the app is refused it while another process
//   holds it but gets it the moment that process is killed;
// - the update race: a copy that is still quitting is waited for;
// - bringing the other copy forward: with this copy's window closed and
//   Finder in front, a second copy of the app, opened with `open -n`, finds
//   the lock taken and brings this one to the front, window and all, before
//   it quits. It quits the moment showOther says yes, as lib/core/
//   copy_guard.dart does, so a request still on its way dies with it as it
//   would in the app; and Finder in front means the system handing the front
//   back as the second copy quits never brings this copy's window back.
//
// The other process is perl, which takes the same fcntl lock the Dart VM
// does. The second copy is this same test build: it knows it is the second
// by the request this one leaves and the lock it finds taken, says so in a
// file, asks for this copy and quits, writing a second file only when
// showOther says no. Every step prints an ONECOPY line for the run's log.
//
// tool/ci/mac_tests.sh runs it last in the Mac's default run, so the second
// copy it opens, which quits by itself, meets no other file's app.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/one_copy.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

import 'offline_binding.dart';

void _log(String line) => stdout.writeln(
  'ONECOPY $line at=${DateTime.now().millisecondsSinceEpoch} pid=$pid',
);

/// Takes the lock on [file] in another process, perl, with fcntl as the
/// Dart VM does: prints HELD and keeps it [seconds], or prints BUSY and the
/// system's words and quits.
const _perl = r'''
use Fcntl;
$| = 1;
open(my $f, '>>', $ARGV[0]) or die "open: $!";
my $lock = pack('qqlss', 0, 0, 0, F_WRLCK, SEEK_SET);
if (!fcntl($f, F_SETLK, $lock)) { print "BUSY $!\n"; exit 3; }
print "HELD\n";
sleep($ARGV[1]);
''';

class _Holder {
  _Holder._(this.process, this.first);

  final Process process;
  final String first;

  static Future<_Holder> start(Directory directory, int seconds) async {
    final process = await Process.start('/usr/bin/perl', [
      '-e',
      _perl,
      '${directory.path}/${OneCopy.fileName}',
      '$seconds',
    ]);
    unawaited(
      process.stderr
          .transform(utf8.decoder)
          .forEach((text) => _log('perl stderr: ${text.trim()}')),
    );
    final first = await process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .first
        .timeout(const Duration(seconds: 20), onTimeout: () => 'NO ANSWER');
    _log('perl ${process.pid} says "$first"');
    return _Holder._(process, first);
  }
}

Future<Directory> _dir(String name) async {
  final support = await getApplicationSupportDirectory();
  final directory = Directory('${support.path}/one-copy-mac-test/$name');
  if (directory.existsSync()) directory.deleteSync(recursive: true);
  directory.createSync(recursive: true);
  return directory;
}

/// Where the first copy asks for a second, and the second answers.
Future<Directory> _meeting() async {
  final support = await getApplicationSupportDirectory();
  return Directory('${support.path}/one-copy-mac-test/forward');
}

/// True in the copy that `open -n` started, which never returns: it says
/// what it found, brings the first forward and quits as CopyGuard does.
Future<bool> _actAsSecondCopy() async {
  final meeting = await _meeting();
  final request = File('${meeting.path}/request.json');
  if (!request.existsSync()) return false;
  final asked = jsonDecode(request.readAsStringSync()) as Map;
  final age = DateTime.now().millisecondsSinceEpoch - (asked['at'] as int);
  if (asked['from'] == pid || age > 120000) {
    request.deleteSync();
    return false;
  }
  final race = asked['case'] == 'race';
  File('${meeting.path}/started.json').writeAsStringSync('{"pid": $pid}');
  // The app's own wait, asking the first copy whether it is staying.
  final waited = Stopwatch()..start();
  final lock = await OneCopy.take(meeting);
  final ms = waited.elapsedMilliseconds;
  if (lock == OneCopyLock.ours && !race) {
    await OneCopy.release();
    request.deleteSync();
    return false;
  }
  File('${meeting.path}/answer.json').writeAsStringSync(
    jsonEncode({
      'pid': pid,
      'lock': lock.name,
      'ms': ms,
      'at': DateTime.now().millisecondsSinceEpoch,
    }),
  );
  // Holding the lock, the app would open its own window from here.
  if (race) exit(0);
  if (await OneCopy.showOther()) exit(0);
  File('${meeting.path}/refused.json').writeAsStringSync(
    jsonEncode({'at': DateTime.now().millisecondsSinceEpoch}),
  );
  exit(0);
}

void main() {
  final binding = offlineBinding();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  setUpAll(() async {
    if (await _actAsSecondCopy()) exit(0);
  });

  tearDown(OneCopy.release);

  testWidgets('the lock: refused to another process while held, and never '
      'kept by one that was killed', (tester) async {
    final directory = await _dir('lock');

    final mine = await OneCopy.take(directory, wait: Duration.zero);
    _log('case=lock app take -> ${mine.name}');
    expect(mine, OneCopyLock.ours);
    final refused = await _Holder.start(directory, 0);
    await refused.process.exitCode;
    _log('case=lock other process while the app holds -> ${refused.first}');
    expect(refused.first, startsWith('BUSY'));

    await OneCopy.release();
    final let = await _Holder.start(directory, 0);
    await let.process.exitCode;
    _log('case=lock other process after the app let go -> ${let.first}');
    expect(let.first, 'HELD');

    final holder = await _Holder.start(directory, 120);
    expect(holder.first, 'HELD');
    final waited = Stopwatch()..start();
    final elsewhere = await OneCopy.take(
      directory,
      wait: const Duration(seconds: 1),
    );
    _log(
      'case=lock app take while perl ${holder.process.pid} holds -> '
      '${elsewhere.name} after ${waited.elapsedMilliseconds} ms',
    );
    expect(elsewhere, OneCopyLock.elsewhere);

    holder.process.kill(ProcessSignal.sigkill);
    _log(
      'case=lock perl killed with SIGKILL -> ${await holder.process.exitCode}',
    );
    final after = await OneCopy.take(
      directory,
      wait: const Duration(seconds: 3),
    );
    _log('case=lock app take after the kill -> ${after.name}');
    expect(after, OneCopyLock.ours);
  });

  testWidgets('the update race: a copy still quitting is waited for', (
    tester,
  ) async {
    final directory = await _dir('race');
    final quitting = await _Holder.start(directory, 3);
    expect(quitting.first, 'HELD');
    final waited = Stopwatch()..start();
    final lock = await OneCopy.take(directory);
    final ms = waited.elapsedMilliseconds;
    _log(
      'case=race app take while perl ${quitting.process.pid} quits in 3 s '
      '-> ${lock.name} after $ms ms (waits up to ${OneCopy.wait.inSeconds} s)',
    );
    expect(lock, OneCopyLock.ours);
    expect(ms, greaterThan(1500));
    expect(ms, lessThan(OneCopy.wait.inMilliseconds));
  });

  for (final pinned in [false, true]) {
    testWidgets('bringing the other copy forward, its window closed and '
        'Finder in front${pinned ? ', with Keep on top' : ''}', (tester) async {
      await _forward(tester, pinned: pinned);
    });
  }

  testWidgets('a copy that is quitting says nothing when asked, and the '
      'second copy waits for it and opens its own window', (tester) async {
    Future<void> pause(int ms) =>
        tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
    final meeting = await _meeting();
    if (meeting.existsSync()) meeting.deleteSync(recursive: true);
    meeting.createSync(recursive: true);
    expect(await OneCopy.take(meeting, wait: Duration.zero), OneCopyLock.ours);
    await OneCopy.quitting();
    addTearDown(() => OneCopy.quitting(false));
    final request = File('${meeting.path}/request.json');
    request.writeAsStringSync(
      jsonEncode({
        'from': pid,
        'case': 'race',
        'at': DateTime.now().millisecondsSinceEpoch,
      }),
    );
    addTearDown(() {
      if (request.existsSync()) request.deleteSync();
    });

    final bundle = File(Platform.resolvedExecutable).parent.parent.parent.path;
    final opened = await Process.run('/usr/bin/open', ['-n', bundle]);
    expect(opened.exitCode, 0);
    final started = File('${meeting.path}/started.json');
    for (var i = 0; i < 240 && !started.existsSync(); i++) {
      await pause(250);
    }
    expect(started.existsSync(), isTrue, reason: 'the second copy started');
    await pause(3000);
    await OneCopy.release();
    _log('case=quitting first copy let go 3 s after the second started');

    final answer = File('${meeting.path}/answer.json');
    for (var i = 0; i < 80 && !answer.existsSync(); i++) {
      await pause(250);
    }
    expect(answer.existsSync(), isTrue, reason: 'the second copy answered');
    final said = jsonDecode(answer.readAsStringSync()) as Map;
    _log('case=quitting second copy found $said');
    expect(said['lock'], OneCopyLock.ours.name);
    expect(said['ms'] as int, greaterThan(2500));
    expect(said['ms'] as int, lessThan(OneCopy.wait.inMilliseconds));
  });
}

/// Keep on top puts the notes window at the floating level, which the window
/// list reports as a level of its own.
Future<void> _forward(WidgetTester tester, {required bool pinned}) async {
  await windowManager.ensureInitialized();
  addTearDown(() async {
    await windowManager.setAlwaysOnTop(false);
    await windowManager.show();
    await windowManager.focus();
  });
  await windowManager.setAlwaysOnTop(pinned);
  _log('case=forward keep on top: $pinned');

  final meeting = await _meeting();
  if (meeting.existsSync()) meeting.deleteSync(recursive: true);
  meeting.createSync(recursive: true);
  final mine = await OneCopy.take(meeting, wait: Duration.zero);
  expect(mine, OneCopyLock.ours);
  final request = File('${meeting.path}/request.json');
  request.writeAsStringSync(
    jsonEncode({
      'from': pid,
      'case': 'forward',
      'at': DateTime.now().millisecondsSinceEpoch,
    }),
  );
  addTearDown(() {
    if (request.existsSync()) request.deleteSync();
  });

  final nobody = await OneCopy.showOther();
  _log('case=forward showOther with no other copy -> $nobody');
  expect(nobody, isFalse);

  Future<void> pause(int ms) =>
      tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  Future<String> where() async =>
      'window ${await windowManager.isVisible() ? 'on screen' : 'closed'}, '
      '${await windowManager.isFocused() ? 'in front' : 'not in front'}, '
      '${WidgetsBinding.instance.lifecycleState?.name}';

  await windowManager.hide();
  final finder = await Process.run('/usr/bin/open', ['-b', 'com.apple.finder']);
  for (var i = 0; i < 20 && await windowManager.isVisible(); i++) {
    await pause(250);
  }
  await pause(1500);
  _log(
    'case=forward before: Finder opened (exit ${finder.exitCode}), '
    'first copy ${await where()}',
  );
  expect(await windowManager.isVisible(), isFalse);

  final bundle = File(Platform.resolvedExecutable).parent.parent.parent.path;
  final opened = await Process.run('/usr/bin/open', ['-n', bundle]);
  _log(
    'case=forward open -n $bundle -> exit ${opened.exitCode} '
    '${'${opened.stderr}'.trim()}',
  );
  expect(opened.exitCode, 0);
  final launched = Stopwatch()..start();

  final answer = File('${meeting.path}/answer.json');
  for (var i = 0; i < 240 && !answer.existsSync(); i++) {
    await pause(500);
  }
  expect(answer.existsSync(), isTrue, reason: 'the second copy answered');
  final said = jsonDecode(answer.readAsStringSync()) as Map;
  _log('case=forward second copy found $said');
  expect(said['lock'], OneCopyLock.elsewhere.name);
  expect(
    said['ms'] as int,
    lessThan(1500),
    reason: 'the first copy said it was staying, so no 10 s wait',
  );

  // The second copy says yes only once it has seen this copy in front, and
  // quits on it; give the system a few seconds past its own wait.
  final refused = File('${meeting.path}/refused.json');
  final waited = Stopwatch()..start();
  var front = false;
  while (waited.elapsed < const Duration(seconds: 10) &&
      !refused.existsSync()) {
    front = await windowManager.isVisible() && await windowManager.isFocused();
    if (front) break;
    await pause(250);
  }
  _log(
    'case=forward in front ${launched.elapsedMilliseconds} ms after open -n '
    '(a debug build; the second copy decided in ${said['ms']} ms); '
    'after ${waited.elapsedMilliseconds} ms: first copy '
    '${await where()}; second copy refused: ${refused.existsSync()}',
  );
  expect(refused.existsSync(), isFalse, reason: 'showOther said yes');
  expect(front, isTrue, reason: 'the first copy came forward, window shown');
}
