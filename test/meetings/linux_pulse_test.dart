import 'dart:async';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/meetings/linux_pulse.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';

import 'fake_linux_sound.dart';

/// What `pactl list sources` printed on PipeWire 1.4.2, cut to what is read.
const _sources = '''
Source #58
	State: RUNNING
	Name: mic
	Description: Mic
	Monitor of Sink: n/a

Source #61
	State: RUNNING
	Name: speakers.monitor
	Description: Monitor of Speakers
	Monitor of Sink: speakers
''';

String _output(
  int index, {
  int source = 58,
  String? pid,
  String binary = 'zoom',
  String name = 'ZOOM VoiceEngine',
  bool corked = false,
  Map<String, String> more = const {},
}) {
  final props = {
    'media.name': name,
    'application.name': name,
    'application.process.id': ?pid,
    'application.process.binary': binary,
    ...more,
  };
  return [
    'Source Output #$index',
    '\tDriver: PipeWire',
    '\tClient: 77',
    '\tSource: $source',
    '\tSample Specification: s16le 1ch 16000Hz',
    '\tCorked: ${corked ? 'yes' : 'no'}',
    '\tMute: no',
    '\tProperties:',
    for (final MapEntry(:key, :value) in props.entries) '\t\t$key = "$value"',
    '',
  ].join('\n');
}

String _input(
  int index, {
  String? pid,
  String binary = 'zoom',
  String name = 'ZOOM VoiceEngine',
  bool corked = false,
  Map<String, String> more = const {},
}) {
  final props = {
    'media.name': name,
    'application.name': name,
    'application.process.id': ?pid,
    'application.process.binary': binary,
    ...more,
  };
  return [
    'Sink Input #$index',
    '\tDriver: PipeWire',
    '\tClient: 77',
    '\tSink: 57',
    '\tSample Specification: s16le 2ch 48000Hz',
    '\tCorked: ${corked ? 'yes' : 'no'}',
    '\tMute: no',
    '\tProperties:',
    for (final MapEntry(:key, :value) in props.entries) '\t\t$key = "$value"',
    '',
  ].join('\n');
}

void main() {
  group('pactl', () {
    test('installed: false only where there is no pactl to run, not when '
        'it has no server to ask', () async {
      Future<ProcessResult> missing(String _, List<String> _) async =>
          throw const ProcessException('pactl', ['--version']);
      Future<ProcessResult> noServer(String _, List<String> arguments) async =>
          ProcessResult(1, arguments.first == '--version' ? 0 : 1, '', '');
      expect(await Pulse(run: missing).installed(), isFalse);
      expect(await Pulse(run: missing).defaults(), isNull);
      expect(await Pulse(run: noServer).installed(), isTrue);
      expect(await Pulse(run: noServer).defaults(), isNull);
    });

    test('the defaults, and whether the input is a microphone', () {
      final defaults = PulseDefaults.parse(
        'Server String: /run/user/1000/pulse/native\n'
        'Server Name: PulseAudio (on PipeWire 1.4.2)\n'
        'Default Sink: alsa_output.pci.analog-stereo\n'
        'Default Source: alsa_input.pci.analog-stereo\n',
      );
      expect(defaults.sink, 'alsa_output.pci.analog-stereo');
      expect(defaults.monitor, 'alsa_output.pci.analog-stereo.monitor');
      expect(defaults.hasMicrophone, isTrue);
      final none = PulseDefaults.parse(
        'Default Sink: auto_null\nDefault Source: auto_null.monitor\n',
      );
      expect(none.hasMicrophone, isFalse);
      expect(PulseDefaults.parse('Server Name: x\n').sink, isNull);
    });

    test('who holds a microphone: an app with a stream on one, by its '
        'program, name and process', () {
      final holders = parseMicHolders(
        _output(82, pid: '3424'),
        _sources,
        own: (_) => false,
      );
      expect(holders, hasLength(1));
      expect(holders.single.pid, 3424);
      expect(holders.single.bundleId, 'zoom');
      expect(holders.single.name, 'Zoom');
    });

    test('never Kapy Notes or its children, never a monitor, a corked '
        'stream, a stream no process opened, or a level meter', () {
      final listing = [
        _output(80, pid: '100', binary: 'kapynotes', name: 'Kapy Notes'),
        _output(81, pid: '101', binary: 'ffmpeg', name: 'Kapy Notes'),
        _output(82, pid: '200', source: 61, binary: 'obs'),
        _output(83, pid: '300', corked: true, binary: 'discord'),
        // A remapped source's own loopback.
        _output(84, name: 'Mic input', binary: ''),
        _output(
          85,
          pid: '400',
          binary: 'pavucontrol',
          name: 'Peak detect',
          more: {'application.id': 'org.PulseAudio.pavucontrol'},
        ),
        _output(86, pid: '500', binary: 'chrome', name: 'Google Chrome'),
        _output(87, pid: '500', binary: 'chrome', name: 'Google Chrome'),
      ].join('\n');
      final holders = parseMicHolders(
        listing,
        _sources,
        own: {100, 101}.contains,
      );
      expect(holders.map((h) => (h.pid, h.bundleId)), [(500, 'chrome')]);
    });

    test('who plays sound: an app with a running stream, named as the '
        'microphone’s holders are; never Kapy Notes, a corked stream, a '
        'stream no process opened, or an event sound', () {
      final listing = [
        _input(70, pid: '3424'),
        _input(71, pid: '3424'),
        _input(72, pid: '100', binary: 'kapynotes', name: 'Kapy Notes'),
        _input(73, pid: '600', binary: 'spotify', corked: true),
        _input(74, binary: 'pipewire'),
        _input(
          75,
          pid: '700',
          binary: 'gnome-shell',
          more: {'media.role': 'event'},
        ),
      ].join('\n');
      final players = parsePlayers(listing, own: {100}.contains);
      expect(players.map((p) => (p.pid, p.bundleId, p.name)), [
        (3424, 'zoom', 'Zoom'),
      ]);
    });

    test('an app is named as a person knows it, not as its stream is: Zoom '
        'by its program, a Chromium-based browser without " input"', () {
      final listing = [
        _output(80, pid: '100'),
        _output(81, pid: '200', binary: 'chrome', name: 'Google Chrome input'),
        _output(82, pid: '300', binary: 'chrome', name: 'Chromium input'),
        _output(83, pid: '400', binary: 'Discord', name: 'Chromium input'),
        _output(84, pid: '500', binary: 'firefox', name: 'Firefox'),
        _output(85, pid: '600', binary: 'obs', name: 'OBS'),
        _output(86, pid: '700', binary: 'CiscoCollabHost', name: 'webex'),
        _output(87, pid: '800', binary: 'mixxx', name: 'Mixxx input deck'),
      ].join('\n');
      final holders = parseMicHolders(listing, _sources, own: (_) => false);
      expect(holders.map((h) => (h.bundleId, h.name)), [
        ('zoom', 'Zoom'),
        ('chrome', 'Google Chrome'),
        ('chrome', 'Chromium'),
        ('Discord', 'Discord'),
        ('firefox', 'Firefox'),
        ('obs', 'OBS'),
        ('CiscoCollabHost', 'Webex'),
        ('mixxx', 'Mixxx input deck'),
      ]);

      final players = parsePlayers(
        _input(70, pid: '200', binary: 'chrome', name: 'Google Chrome'),
        own: (_) => false,
      );
      expect(players.single.name, 'Google Chrome');
    });

    test('a process is Kapy Notes’ own when it is this one or its child', () {
      expect(ownProcess(0), isFalse);
      expect(ownProcess(1), isFalse);
      expect(ownProcess(999999999), isFalse);
    });
  });

  group('noticing calls', () {
    test('an app taking the microphone and letting it go, after pactl '
        'subscribe says something changed', () {
      fakeAsync((time) {
        final sound = FakeLinuxSound();
        final changes = <CallChange>[];
        final sub = sound.pulse().calls().listen(changes.add);
        time.elapse(const Duration(seconds: 1));
        expect(changes, isEmpty);
        expect(sound.subscribers, hasLength(1));

        sound
          ..sources = _sources
          ..sourceOutputs = _output(82, pid: '3424');
        sound.serverEvent("Event 'new' on source-output #82");
        time.elapse(const Duration(milliseconds: 200));
        expect(changes.single, isA<CallStarted>());
        expect(changes.single.app.bundleId, 'zoom');

        sound.sourceOutputs = '';
        sound.serverEvent("Event 'remove' on source-output #82");
        time.elapse(const Duration(milliseconds: 200));
        expect(changes.last, isA<CallEnded>());
        expect(changes.last.app.pid, 3424);

        unawaited(sub.cancel());
        time.flushMicrotasks();
        expect(sound.subscribers, isEmpty);
      });
    });

    test('a call already on when watching begins is noticed', () {
      fakeAsync((time) {
        final sound = FakeLinuxSound()
          ..sources = _sources
          ..sourceOutputs = _output(82, pid: '3424');
        final changes = <CallChange>[];
        sound.pulse().calls().listen(changes.add);
        time.elapse(const Duration(seconds: 1));
        expect(changes.single, isA<CallStarted>());
      });
    });

    test('Kapy Notes’ own recording is never a call', () {
      fakeAsync((time) {
        final sound = FakeLinuxSound()..sources = _sources;
        final changes = <CallChange>[];
        sound.pulse().calls().listen(changes.add);
        time.elapse(const Duration(seconds: 1));
        sound.own.add(5000);
        sound.sourceOutputs = _output(
          90,
          pid: '5000',
          binary: 'ffmpeg',
          name: 'Kapy Notes',
        );
        sound.serverEvent("Event 'new' on source-output #90");
        time.elapse(const Duration(seconds: 1));
        expect(changes, isEmpty);
      });
    });

    test('without pactl, no calls and no error', () {
      fakeAsync((time) {
        final sound = FakeLinuxSound()..pactlMissing = true;
        final changes = <CallChange>[];
        Object? error;
        sound.pulse().calls().listen(
          changes.add,
          onError: (Object e) => error = e,
        );
        time.elapse(const Duration(seconds: 12));
        expect(changes, isEmpty);
        expect(error, isNull);
      });
    });

    test('an app starting and stopping playing sound, after pactl subscribe '
        'says a sink input changed', () {
      fakeAsync((time) {
        final sound = FakeLinuxSound()..sources = _sources;
        final changes = <CallChange>[];
        sound.pulse().calls().listen(changes.add);
        time.elapse(const Duration(seconds: 1));
        sound.sinkInputs = _input(70, pid: '3424');
        sound.serverEvent("Event 'new' on sink-input #70");
        time.elapse(const Duration(milliseconds: 200));
        final started = changes.single as CallPlaying;
        expect(
          (started.app.pid, started.app.bundleId, started.playing),
          (3424, 'zoom', true),
        );
        sound.sinkInputs = _input(70, pid: '3424', corked: true);
        sound.serverEvent("Event 'change' on sink-input #70");
        time.elapse(const Duration(milliseconds: 200));
        final stopped = changes.last as CallPlaying;
        expect((stopped.app.pid, stopped.playing), (3424, false));
        expect(changes, hasLength(2));
      });
    });

    test('where who plays can’t be read, a browser on the microphone counts '
        'as playing, and no other app does', () {
      fakeAsync((time) {
        final sound = FakeLinuxSound()
          ..sources = _sources
          ..sinkInputsFail = true
          ..sourceOutputs = [
            _output(82, pid: '500', binary: 'chrome', name: 'Google Chrome'),
            _output(83, pid: '600', binary: 'obs', name: 'OBS'),
          ].join('\n');
        final changes = <CallChange>[];
        sound.pulse().calls().listen(changes.add);
        time.elapse(const Duration(seconds: 1));
        expect(changes.whereType<CallStarted>().map((c) => c.app.pid).toSet(), {
          500,
          600,
        });
        expect(
          changes.whereType<CallPlaying>().map((c) => (c.app.pid, c.playing)),
          [(500, true)],
        );
        sound.sourceOutputs = _output(83, pid: '600', binary: 'obs');
        sound.serverEvent("Event 'remove' on source-output #82");
        time.elapse(const Duration(milliseconds: 200));
        expect(
          changes.whereType<CallPlaying>().map((c) => (c.app.pid, c.playing)),
          [(500, true), (500, false)],
        );
      });
    });

    test('a sound server that restarts is watched again', () {
      fakeAsync((time) {
        final sound = FakeLinuxSound()..sources = _sources;
        final changes = <CallChange>[];
        sound.pulse().calls().listen(changes.add);
        time.elapse(const Duration(seconds: 1));
        sound.subscribers.single.end(1);
        time.elapse(const Duration(seconds: 6));
        expect(sound.subscribers, hasLength(1));
        sound.sourceOutputs = _output(82, pid: '3424');
        sound.serverEvent("Event 'new' on source-output #82");
        time.elapse(const Duration(milliseconds: 200));
        expect(changes.single, isA<CallStarted>());
      });
    });
  });
}
