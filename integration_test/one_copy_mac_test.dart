// One copy of Kapy Notes at a time (lib/core/one_copy.dart and
// macos/Runner/OneCopy.swift), on a real Mac, sandboxed as the app ships:
//
// - the lock: another process is refused it while the app holds it, and gets
//   it once the app lets go, and the app is refused it while another process
//   holds it but gets it the moment that process is killed;
// - the update race: a copy that is still quitting is waited for;
// - bringing the other copy forward: a second copy of the app, opened with
//   `open -n`, finds the lock taken and brings this one to the front.
//
// The other process is perl, which takes the same fcntl lock the Dart VM
// does. The second copy is this same test build: it knows it is the second
// by the request this one leaves and the lock it finds taken, answers in a
// file and quits. Every step prints an ONECOPY line for the run's log.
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

/// True in the copy that `open -n` started: it brings the first forward,
/// answers, and quits.
Future<bool> _actAsSecondCopy() async {
  final meeting = await _meeting();
  final request = File('${meeting.path}/request.json');
  if (!request.existsSync()) return false;
  final lock = await OneCopy.take(meeting, wait: Duration.zero);
  if (lock == OneCopyLock.ours) {
    await OneCopy.release();
    request.deleteSync();
    return false;
  }
  final shown = await OneCopy.showOther();
  File('${meeting.path}/answer.json').writeAsStringSync(
    jsonEncode({
      'pid': pid,
      'lock': lock.name,
      'showOther': shown,
      'at': DateTime.now().millisecondsSinceEpoch,
    }),
  );
  return true;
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

  testWidgets('bringing the other copy forward', (tester) async {
    final states = <(AppLifecycleState, int)>[];
    final listener = AppLifecycleListener(
      onStateChange: (state) {
        states.add((state, DateTime.now().millisecondsSinceEpoch));
        _log('case=forward first copy is ${state.name}');
      },
    );
    addTearDown(listener.dispose);

    final meeting = await _meeting();
    if (meeting.existsSync()) meeting.deleteSync(recursive: true);
    meeting.createSync(recursive: true);
    final mine = await OneCopy.take(meeting, wait: Duration.zero);
    expect(mine, OneCopyLock.ours);
    File('${meeting.path}/request.json').writeAsStringSync('{"from": $pid}');

    final nobody = await OneCopy.showOther();
    _log('case=forward showOther with no other copy -> $nobody');
    expect(nobody, isFalse);

    final bundle = File(Platform.resolvedExecutable).parent.parent.parent.path;
    final opened = await Process.run('/usr/bin/open', ['-n', bundle]);
    _log(
      'case=forward open -n $bundle -> exit ${opened.exitCode} '
      '${'${opened.stderr}'.trim()}',
    );
    expect(opened.exitCode, 0);
    final launched = DateTime.now().millisecondsSinceEpoch;

    final answer = File('${meeting.path}/answer.json');
    for (var i = 0; i < 240 && !answer.existsSync(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 500)),
      );
    }
    expect(answer.existsSync(), isTrue, reason: 'the second copy answered');
    final said = jsonDecode(answer.readAsStringSync()) as Map;
    _log('case=forward second copy answered $said');
    expect(said['lock'], OneCopyLock.elsewhere.name);
    expect(said['showOther'], isTrue);

    for (var i = 0; i < 20; i++) {
      if (states.any(
        (s) =>
            s.$1 == AppLifecycleState.resumed &&
            s.$2 >= (said['at'] as int) - 100,
      )) {
        break;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 500)),
      );
    }
    final away = states.any(
      (s) => s.$1 != AppLifecycleState.resumed && s.$2 >= launched - 100,
    );
    final back = states.any(
      (s) =>
          s.$1 == AppLifecycleState.resumed &&
          s.$2 >= (said['at'] as int) - 100,
    );
    _log(
      'case=forward first copy left the front: $away; back in front after '
      'showOther: $back; now ${WidgetsBinding.instance.lifecycleState?.name}',
    );
    expect(away, isTrue, reason: 'the second copy came to the front first');
    expect(back, isTrue, reason: 'showOther brought this copy back');
  });
}
