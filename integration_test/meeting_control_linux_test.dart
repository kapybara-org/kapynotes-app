// The live meeting control on Linux on a real engine: a second Flutter view
// in a window of the runner's own (linux/runner/meeting_control_panel.cc),
// which flutter test cannot host. On X11, under xvfb:
//
//   CXXFLAGS=-Wno-error=deprecated-declarations \
//   CFLAGS=-Wno-error=deprecated-declarations \
//   xvfb-run -a -s '-screen 0 1440x900x24' \
//     flutter test integration_test/meeting_control_linux_test.dart -d linux
//
// A stand-in call is asked about, recorded, taken off the record and
// stopped, while xwininfo says where the control's window is. With
// MEETING_SHOTS set to a folder, the screen is saved there at each step.
//
// On a Wayland desktop with layer shell (Sway, KDE) the same flow runs, from
// a bundle built with `flutter build linux -t` this file and started under
// the compositor, saving the screen with grim; there is no xwininfo to ask
// where the window went, so the shots say.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/meeting_control_panel.dart';
import 'package:kapy_notes/meetings/call_sense.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_control.dart';
import 'package:kapy_notes/meetings/meeting_prefs.dart';
import 'package:kapy_notes/meetings/meeting_recorder.dart';
import 'package:kapy_notes/ui/meeting_control.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../test/calendar/calendar_fakes.dart';
import '../test/meetings/fake_meeting_audio.dart';
import 'offline_binding.dart';

const _call = CallApp(pid: 4242, bundleId: 'zoom', name: 'Zoom');

/// Where X11 has the control's window: the one mapped popup the size of
/// the control, or null.
Future<Rect?> _controlWindow(Size size) async {
  final tree = await Process.run('xwininfo', ['-root', '-children']);
  final lines = '${tree.stdout}'.split('\n');
  for (final line in lines) {
    final match = RegExp(
      r'^\s+(0x[0-9a-f]+) .*: \(.*\)\s+(\d+)x(\d+)\+(-?\d+)\+(-?\d+)',
    ).firstMatch(line);
    if (match == null) continue;
    final info = await Process.run('xwininfo', ['-id', match.group(1)!]);
    if (!'${info.stdout}'.contains('Map State: IsViewable')) continue;
    final width = double.parse(match.group(2)!);
    final height = double.parse(match.group(3)!);
    if ((width - size.width).abs() > 2 || (height - size.height).abs() > 2) {
      continue;
    }
    return Rect.fromLTWH(
      double.parse(match.group(4)!),
      double.parse(match.group(5)!),
      width,
      height,
    );
  }
  return null;
}

final _wayland =
    Platform.environment['WAYLAND_DISPLAY'] != null &&
    Platform.environment['GDK_BACKEND'] != 'x11';

Future<void> _shot(String name) async {
  final folder = Platform.environment['MEETING_SHOTS'];
  if (folder == null) return;
  if (_wayland) {
    await Process.run('grim', ['$folder/$name.png']);
  } else {
    await Process.run('import', ['-window', 'root', '$folder/$name.png']);
  }
}

/// Another app's window in front of Kapy Notes', as a person switching to
/// their call would have: a clock, given the keyboard's focus.
Future<Process> _otherAppInFront() async {
  final clock = await Process.start('xclock', const []);
  final found = await Process.run('xdotool', [
    'search',
    '--sync',
    '--pid',
    '${clock.pid}',
  ]);
  final window = '${found.stdout}'.trim().split('\n').last;
  await Process.run('xdotool', ['windowfocus', '--sync', window]);
  return clock;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Whether X11 shows something drawn in [window]: an undrawn window is one
/// flat colour, or nothing at all under a compositor.
Future<bool> _drawnOnScreen(Rect window) async {
  final shot = await Process.run('import', [
    '-window',
    'root',
    '-crop',
    '${window.width.round()}x${window.height.round()}'
        '+${window.left.round()}+${window.top.round()}',
    '-format',
    '%[fx:standard_deviation]',
    'info:',
  ]);
  return (double.tryParse('${shot.stdout}'.trim()) ?? 0) > 0.02;
}

/// Real time, for while the app's window is hidden and nothing pumps frames.
Future<void> _until(bool Function() done, String what) async {
  final end = DateTime.now().add(const Duration(seconds: 15));
  while (!done()) {
    if (DateTime.now().isAfter(end)) fail('no $what within 15 s');
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

void main() {
  offlineBinding();

  testWidgets('with the window closed to the tray, the control is drawn '
      'and works: asks, records, stops, then Writing and Open', (tester) async {
    if (_wayland) return;
    // Frames as the app has them, drawn whenever Flutter asks for one: while
    // the window is hidden nothing pumps them.
    final binding = tester.binding as LiveTestWidgetsFlutterBinding;
    final policy = binding.framePolicy;
    binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
    addTearDown(() => binding.framePolicy = policy);
    final audio = FakeMeetingAudio();
    final folders = Directory.systemTemp.createTempSync('linux-control-tray');
    addTearDown(() => folders.deleteSync(recursive: true));
    final prefs = MeetingPrefs(MemoryLocalStore());
    final recorder = MeetingRecorder(
      audio: audio,
      folders: () async => folders,
      sense: CallSense(hold: Duration.zero),
    );
    await recorder.init();
    final control = MeetingControl(
      recorder: recorder,
      prefs: prefs,
      copy: (text) => Clipboard.setData(ClipboardData(text: text)),
    );
    final panel = MeetingControlPanel(control: control, prefs: prefs);
    final opened = <String>[];
    addTearDown(() {
      panel.dispose();
      control.dispose();
      recorder.dispose();
    });
    await tester.pumpWidget(
      ViewAnchor(
        view: MeetingControlView(
          panel: panel,
          control: control,
          level: recorder.level,
          increaseContrast: () => false,
          contrastChanges: ChangeNotifier(),
          onEditLine: () {},
          onOpenNotes: (_) {},
          onOpenNote: opened.add,
          onShareNote: (_) {},
          onMicrophoneSettings: () {},
        ),
        child: const MaterialApp(home: SizedBox.expand()),
      ),
    );
    // The runner shows its window on Flutter's first frame, so that has to
    // have come before the window is closed, as it has in any real run.
    await _settle(tester);
    await Future<void>.delayed(const Duration(seconds: 1));
    await windowManager.ensureInitialized();
    await windowManager.hide();
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(await windowManager.isVisible(), isFalse);

    Future<void> drawn(String face) async {
      await _until(() => panel.isShown, '$face on screen');
      await _settle(tester);
      final size = panel.view!.physicalSize / panel.view!.devicePixelRatio;
      final window = await _controlWindow(size);
      // ignore: avoid_print
      print('MEETING_CONTROL closed to the tray, $face at $window');
      expect(window, isNotNull, reason: '$face is on screen');
      expect(
        await _drawnOnScreen(window!),
        isTrue,
        reason: '$face is drawn, not a blank window',
      );
    }

    // The first time the control is made in this run.
    audio.startCall(_call);
    await drawn('the question');
    expect(control.face, isA<ControlAsking>());
    await _shot('tray-1-asking');
    await tester.tap(find.byKey(const ValueKey('meeting-record')));
    await _settle(tester);
    expect(recorder.value, isA<Recording>());
    await _shot('tray-2-recording');

    // Hidden again, Flutter is told the app can't be seen and stops drawing,
    // so time passes without frames until the control comes back.
    await control.stop();
    await _until(
      () => control.face is ControlHidden && !panel.isShown,
      'the control gone',
    );
    audio.endCall(_call);
    await Future<void>.delayed(const Duration(milliseconds: 500));

    // Made before: Writing, then Notes are ready, whose Open opens the note.
    control.writing('Weekly design sync', const Duration(minutes: 2));
    await drawn('Writing');
    expect(find.text('Writing'), findsOneWidget);
    control.ready(
      const NotesReady(
        noteId: 'n1',
        title: 'Weekly design sync',
        length: Duration(minutes: 31),
        todos: 2,
        holds: NotesHold.notes,
      ),
    );
    await _settle(tester);
    await drawn('Notes are ready');
    await _shot('tray-3-ready');
    await tester.tap(find.byKey(const ValueKey('meeting-ready-open')));
    await _until(() => opened.isNotEmpty, 'Open');
    expect(opened, ['n1']);
    expect(await windowManager.isVisible(), isFalse);
    await windowManager.show();
    await Future<void>.delayed(const Duration(seconds: 1));
    await _settle(tester);
  });

  testWidgets('the control is placed at the top edge, asks, records and '
      'stops, in a window of its own', (tester) async {
    expect(await MeetingControlPanel.supported(), isTrue);

    final audio = FakeMeetingAudio();
    final folders = Directory.systemTemp.createTempSync('linux-control');
    addTearDown(() => folders.deleteSync(recursive: true));
    final prefs = MeetingPrefs(MemoryLocalStore());
    final recorder = MeetingRecorder(
      audio: audio,
      folders: () async => folders,
      sense: CallSense(hold: Duration.zero),
    );
    await recorder.init();
    final control = MeetingControl(
      recorder: recorder,
      prefs: prefs,
      copy: (text) => Clipboard.setData(ClipboardData(text: text)),
    );
    final panel = MeetingControlPanel(control: control, prefs: prefs);
    final opened = <String>[];
    addTearDown(() {
      panel.dispose();
      control.dispose();
      recorder.dispose();
    });

    await tester.pumpWidget(
      ViewAnchor(
        view: MeetingControlView(
          panel: panel,
          control: control,
          level: recorder.level,
          increaseContrast: () => false,
          contrastChanges: ChangeNotifier(),
          onEditLine: () {},
          onOpenNotes: (_) {},
          onOpenNote: opened.add,
          onShareNote: (_) {},
          onMicrophoneSettings: () {},
        ),
        child: const MaterialApp(home: SizedBox.expand()),
      ),
    );

    audio.startCall(_call);
    await _settle(tester);
    expect(control.face, isA<ControlAsking>());
    expect(panel.isShown, isTrue);
    expect(tester.binding.platformDispatcher.views, hasLength(2));
    final asking = panel.view!.physicalSize / panel.view!.devicePixelRatio;
    var screenWidth = 0.0;
    if (!_wayland) {
      final window = await _controlWindow(asking);
      expect(window, isNotNull, reason: 'the control is on screen');
      // ignore: avoid_print
      print('MEETING_CONTROL asking at $window');
      final screen = await Process.run('xwininfo', ['-root']);
      screenWidth = double.parse(
        RegExp(r'Width: (\d+)').firstMatch('${screen.stdout}')!.group(1)!,
      );
      expect(window!.center.dx, closeTo(screenWidth / 2, 2));
      expect(window.top, closeTo(8, 2));
    }
    // ignore: avoid_print
    print('MEETING_CONTROL asking, $asking');
    await _shot('1-asking');

    await tester.tap(find.byKey(const ValueKey('meeting-record')));
    await _settle(tester);
    expect(recorder.value, isA<Recording>());
    if (!_wayland) {
      // Kapy Notes in front shows the recording on its own page, with Stop:
      // the control steps aside rather than cover the window's title and
      // tabs, and is back once another app is in front.
      expect(panel.isShown, isFalse);
      expect(await _controlWindow(asking), isNull, reason: 'steps aside');
      await _shot('2-recording-kapy-in-front');
      final other = await _otherAppInFront();
      addTearDown(other.kill);
      await _settle(tester);
    }
    expect(panel.isShown, isTrue);
    await _shot('2-recording');

    await control.offTheRecord();
    await _settle(tester);
    expect(recorder.value, isA<OffTheRecord>());
    expect(audio.capturing, isFalse);

    prefs.place = MeetingPlace.corner;
    await _settle(tester);
    final live = panel.view!.physicalSize / panel.view!.devicePixelRatio;
    if (!_wayland) {
      final corner = await _controlWindow(live);
      // ignore: avoid_print
      print('MEETING_CONTROL corner at $corner');
      expect(corner, isNotNull);
      expect(corner!.right, closeTo(screenWidth - 10, 2));
    }
    await _shot('3-corner-off-the-record');

    await control.stop();
    await _settle(tester);
    expect(control.face, isA<ControlHidden>());
    expect(panel.isShown, isFalse);
    if (!_wayland) {
      expect(await _controlWindow(live), isNull, reason: 'hidden once stopped');
    }
    await _shot('4-stopped');

    // After the call: Writing, then Notes are ready, whose Open brings the
    // note forward.
    control.writing('Weekly design sync', const Duration(minutes: 2));
    await _settle(tester);
    expect(control.face, isA<ControlWriting>());
    expect(panel.isShown, isTrue);
    final writing = panel.view!.physicalSize / panel.view!.devicePixelRatio;
    expect(writing.isEmpty, isFalse);
    if (!_wayland) {
      final window = await _controlWindow(writing);
      // ignore: avoid_print
      print('MEETING_CONTROL writing at $window');
      expect(window, isNotNull, reason: 'Writing is on screen');
      expect(window!.right, closeTo(screenWidth - 10, 2));
    }
    expect(find.text('Writing'), findsOneWidget);
    await _shot('5-writing');

    control.ready(
      const NotesReady(
        noteId: 'n1',
        title: 'Weekly design sync',
        length: Duration(minutes: 31),
        todos: 2,
        holds: NotesHold.notes,
      ),
    );
    await _settle(tester);
    expect(control.face, isA<ControlReady>());
    final ready = panel.view!.physicalSize / panel.view!.devicePixelRatio;
    if (!_wayland) {
      final window = await _controlWindow(ready);
      // ignore: avoid_print
      print('MEETING_CONTROL ready at $window');
      expect(window, isNotNull, reason: 'Notes are ready is on screen');
    }
    expect(find.text('Notes are ready'), findsOneWidget);
    await _shot('6-ready');
    await tester.tap(find.byKey(const ValueKey('meeting-ready-open')));
    await _settle(tester);
    expect(opened, ['n1']);
    expect(control.face, isA<ControlHidden>());
    expect(panel.isShown, isFalse);
    if (!_wayland) {
      expect(await _controlWindow(ready), isNull, reason: 'gone with Open');
    }
    // ignore: avoid_print
    print('MEETING_CONTROL done');
  });
}
