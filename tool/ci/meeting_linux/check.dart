// The Linux meeting recorder's check (KAP-1009), run by run.sh inside a
// container with PipeWire, never by the test suite: it records real sound.
//
//   check <mode> <folder>
//
// Modes:
//   call     a stand-in call app holds the microphone; recording starts when
//            it is noticed, goes off the record and back, and stops when the
//            call ends.
//   long     two minutes on the record, for drift and what it costs.
//   devices  the default output and microphone change mid-recording.
//   sleep    a stand-in logind on the system bus sends the computer to
//            sleep and wakes it.
//   disk     the disk fills up mid-recording.
//   kill     records until run.sh kills this process outright.
//   recover  finishes what kill left.
//
// Each prints its events with the time since the recording started and
// writes summary.json beside the pieces.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:kapy_notes/meetings/linux_meeting_audio.dart';
import 'package:kapy_notes/meetings/linux_sleep.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_folder.dart';

final _clock = Stopwatch()..start();
Duration _t0 = Duration.zero;
final _log = <String>[];

void say(String line) {
  final ms = (_clock.elapsed - _t0).inMilliseconds;
  final text = '${(ms / 1000).toStringAsFixed(3).padLeft(8)}  $line';
  _log.add(text);
  stdout.writeln(text);
}

Future<void> at(double seconds) async {
  final wait =
      Duration(microseconds: (seconds * 1e6).round()) - (_clock.elapsed - _t0);
  if (wait > Duration.zero) await Future<void>.delayed(wait);
}

Future<Process> play(String file, String device) => Process.start('paplay', [
  '--raw',
  '--rate=16000',
  '--channels=1',
  '--format=s16le',
  '--client-name=tone',
  '--device=$device',
  file,
]);

/// CPU seconds and resident memory of this process and its children.
({double cpu, int rssKb}) usage() {
  var ticks = 0;
  var rss = 0;
  final ids = <int>{pid};
  for (final entry in Directory('/proc').listSync()) {
    final id = int.tryParse(entry.path.split('/').last);
    if (id == null) continue;
    try {
      final stat = File('/proc/$id/stat').readAsStringSync();
      final rest = stat.substring(stat.lastIndexOf(')') + 2).split(' ');
      final parent = int.parse(rest[1]);
      if (id != pid && parent != pid) continue;
      ids.add(id);
      ticks += int.parse(rest[11]) + int.parse(rest[12]);
      final status = File('/proc/$id/status').readAsStringSync();
      final match = RegExp(r'VmRSS:\s+(\d+)').firstMatch(status);
      rss += int.parse(match?.group(1) ?? '0');
    } catch (_) {}
  }
  return (cpu: ticks / 100, rssKb: rss);
}

/// The stand-in logind: Inhibit hands back a descriptor, and [sleep] sends
/// PrepareForSleep.
class FakeLogind extends DBusObject {
  FakeLogind() : super(DBusObjectPath('/org/freedesktop/login1'));
  int inhibits = 0;

  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async {
    if (call.name == 'Inhibit') {
      inhibits++;
      say('logind: Inhibit ${call.values.map((v) => v.toNative()).join(', ')}');
      final file = File('/dev/null').openSync();
      return DBusMethodSuccessResponse([
        DBusUnixFd(ResourceHandle.fromFile(file)),
      ]);
    }
    return DBusMethodErrorResponse.unknownMethod();
  }

  Future<void> sleep(bool going) => emitSignal(
    'org.freedesktop.login1.Manager',
    'PrepareForSleep',
    [DBusBoolean(going)],
  );
}

Future<void> main(List<String> args) async {
  final mode = args[0];
  final root = Directory(args[1])..createSync(recursive: true);
  if (mode == 'recover') return recover(root);

  FakeLogind? logind;
  if (mode == 'sleep') {
    final bus = DBusClient.system();
    await bus.requestName('org.freedesktop.login1');
    logind = FakeLogind();
    await bus.registerObject(logind);
  }
  final audio = LinuxMeetingAudio(sleep: LogindSleep());
  say('hearing: ${(await audio.hearing()).name}');

  final calls = StreamController<CallChange>.broadcast();
  final watching = audio.calls.listen((change) {
    say(
      '${change is CallStarted ? 'call started' : 'call ended'}: '
      'pid ${change.app.pid}, ${change.app.bundleId}, "${change.app.name}"',
    );
    calls.add(change);
  });

  // The call app is run.sh's, not this process's child: Kapy Notes' own
  // children are never a call.
  final zoom = int.tryParse(Platform.environment['ZOOM_PID'] ?? '');
  if (mode == 'call') {
    final started = await calls.stream
        .firstWhere((c) => c is CallStarted && c.app.pid == zoom)
        .timeout(const Duration(seconds: 5));
    say('noticed: ${started.app.bundleId}; recording');
  }

  final folder = await MeetingFolder.create(root, DateTime.now());
  final levels = <double>[];
  final ended = Completer<String>();
  audio.events.listen((event) {
    switch (event) {
      case SegmentStarted(:final index, :final at):
        say('piece $index at ${at.inMilliseconds} ms');
        unawaited(folder.notePiece(index, at));
      case SoundLevel(:final rms):
        levels.add(rms);
      case CallSoundLost():
        say('call sound lost');
      case DiskFull():
        say('disk full');
        if (!ended.isCompleted) ended.complete('diskFull');
      case RecordingFailed(:final code):
        say('failed: $code');
        if (!ended.isCompleted) ended.complete('failed');
      case CallSilence() || VoicesWatched() || VoiceHeard():
        break;
    }
  });
  _t0 = _clock.elapsed;
  await audio.start(folder.path);
  say('recording');
  final players = <Process>[];
  final usageAt = <String, Object>{};

  switch (mode) {
    case 'call':
      players
        ..add(await play('/work/others.raw', 'speakers'))
        ..add(await play('/work/you.raw', 'room'));
      await at(1);
      final before = usage();
      await at(5);
      final after = usage();
      usageAt['cpuPercent'] = (after.cpu - before.cpu) / 4 * 100;
      usageAt['rssKb'] = after.rssKb;
      await at(5.5);
      await audio.pause();
      say('off the record');
      await at(10.5);
      await audio.resume();
      say('back on the record');
      await at(15.6);
      Process.killPid(zoom!, ProcessSignal.sigkill);
      say('the call app closed');
      await calls.stream
          .firstWhere((c) => c is CallEnded && c.app.pid == zoom)
          .timeout(const Duration(seconds: 5));
      await audio.stop();
      say('stopped with the call');
    case 'long':
      players
        ..add(await play('/work/others.raw', 'speakers'))
        ..add(await play('/work/you.raw', 'room'));
      await at(10);
      final before = usage();
      await at(110);
      final after = usage();
      usageAt['cpuPercent'] = (after.cpu - before.cpu) / 100 * 100;
      usageAt['rssKb'] = after.rssKb;
      await at(120);
      await audio.stop();
      say('stopped');
    case 'devices':
      players
        ..add(await play('/work/others.raw', 'speakers'))
        ..add(await play('/work/you.raw', 'room'))
        ..add(await play('/work/others2.raw', 'speakers2'))
        ..add(await play('/work/you2.raw', 'room2'));
      await at(5);
      await Process.run('pactl', ['set-default-sink', 'speakers2']);
      await Process.run('pactl', ['set-default-source', 'mic2']);
      say('default output and microphone changed');
      await at(10);
      await audio.stop();
      say('stopped');
    case 'sleep':
      players
        ..add(await play('/work/others.raw', 'speakers'))
        ..add(await play('/work/you.raw', 'room'));
      await at(5.5);
      say('logind: going to sleep');
      await logind!.sleep(true);
      await at(10.5);
      say('logind: woke');
      await logind.sleep(false);
      await at(15);
      await audio.stop();
      say('stopped; inhibitors taken: ${logind.inhibits}');
    case 'disk':
      players
        ..add(await play('/work/others.raw', 'speakers'))
        ..add(await play('/work/you.raw', 'room'));
      await at(3);
      final free = diskFreeBytes(root.path);
      final fill = free - 195 * 1024 * 1024;
      say(
        'filling the disk: ${free ~/ 1048576} MB free, writing ${fill ~/ 1048576} MB',
      );
      await Process.run('fallocate', ['-l', '$fill', '${root.path}/../filler']);
      say('free now ${diskFreeBytes(root.path) ~/ 1048576} MB');
      say('ended: ${await ended.future.timeout(const Duration(seconds: 5))}');
    case 'kill':
      players
        ..add(await play('/work/others.raw', 'speakers'))
        ..add(await play('/work/you.raw', 'room'));
      await at(5);
      say('ready to be killed');
      File('${root.path}/ready').writeAsStringSync('${folder.path}\n');
      await Future<void>.delayed(const Duration(minutes: 1));
  }
  for (final player in players) {
    player.kill();
  }
  await watching.cancel();
  final tracks = await folder.finish();
  final summary = {
    'mode': mode,
    'call': tracks?.call?.path,
    'room': tracks?.room?.path,
    'callPieces': [
      for (final p in tracks?.callPieces ?? <MeetingPiece>[])
        [p.at.inMilliseconds, p.length.inMicroseconds / 1000],
    ],
    'roomPieces': [
      for (final p in tracks?.roomPieces ?? <MeetingPiece>[])
        [p.at.inMilliseconds, p.length.inMicroseconds / 1000],
    ],
    'levels': levels.length,
    'loudest': levels.fold(0.0, (a, b) => a > b ? a : b),
    ...usageAt,
    'log': _log,
  };
  File(
    '${root.path}/summary.json',
  ).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(summary));
  say('summary written');
  exit(0);
}

Future<void> recover(Directory root) async {
  for (final folder in await MeetingFolder.unfinishedIn(root)) {
    final tracks = await folder.finish();
    final summary = {
      'mode': 'recover',
      'call': tracks?.call?.path,
      'room': tracks?.room?.path,
      'callPieces': [
        for (final p in tracks?.callPieces ?? <MeetingPiece>[])
          [p.at.inMilliseconds, p.length.inMicroseconds / 1000],
      ],
      'roomPieces': [
        for (final p in tracks?.roomPieces ?? <MeetingPiece>[])
          [p.at.inMilliseconds, p.length.inMicroseconds / 1000],
      ],
    };
    File(
      '${root.path}/summary.json',
    ).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(summary));
    stdout.writeln(summary);
  }
}
