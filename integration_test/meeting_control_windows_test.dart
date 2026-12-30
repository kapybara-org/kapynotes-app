// The Recording bar on Windows, on a real engine: a second Flutter view in a
// window of the runner's own (windows/runner/meeting_control_panel.cpp),
// which stays away from a recording under way while Kapy Notes is in front
// and is there once another app is. Windows says which one is in front
// through the app's lifecycle, which only a real window gets.
//
//   flutter test integration_test/meeting_control_windows_test.dart -d windows
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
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
const _otherTitle = 'Another app in front';

/// The few calls that say what Windows itself has on screen.
class _Windows {
  _Windows() : _user32 = DynamicLibrary.open('user32.dll');

  final DynamicLibrary _user32;

  late final _find = _user32
      .lookupFunction<
        IntPtr Function(Pointer<Utf16>, Pointer<Utf16>),
        int Function(Pointer<Utf16>, Pointer<Utf16>)
      >('FindWindowW');
  late final _isVisible = _user32
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
        'IsWindowVisible',
      );
  late final _toFront = _user32
      .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
        'SetForegroundWindow',
      );
  late final int Function() front = _user32
      .lookupFunction<IntPtr Function(), int Function()>('GetForegroundWindow');

  int named(String title) =>
      using((arena) => _find(nullptr, title.toNativeUtf16(allocator: arena)));

  /// Whether the Recording bar's window is on screen.
  bool get barVisible {
    final bar = using(
      (arena) => _find(
        'KapyNotesMeetingControl'.toNativeUtf16(allocator: arena),
        nullptr,
      ),
    );
    return bar != 0 && _isVisible(bar) != 0;
  }

  late final _mouse = _user32
      .lookupFunction<
        Void Function(Uint32, Uint32, Uint32, Uint32, UintPtr),
        void Function(int, int, int, int, int)
      >('mouse_event');

  void toFront(int window) => _toFront(window);

  /// Soon after any input, Windows lets a background app come to the front
  /// only if that input was its own. An event that moves and presses nothing
  /// counts as one.
  void allowToFront() => _mouse(0, 0, 0, 0, 0);
}

void main() {
  offlineBinding();

  testWidgets('the Recording bar steps aside while Kapy Notes is in front, '
      'and is back once another app is', (tester) async {
    final windows = _Windows();
    final audio = FakeMeetingAudio();
    final folders = Directory.systemTemp.createTempSync('windows-control');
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
    addTearDown(() {
      panel.dispose();
      control.dispose();
      recorder.dispose();
    });

    /// Pumps until [done], for at most 15 seconds.
    Future<void> until(bool Function() done, String what) async {
      for (var i = 0; i < 150 && !done(); i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      // ignore: avoid_print
      print(
        'MEETING_CONTROL $what: shown ${panel.isShown}, '
        'window visible ${windows.barVisible}, '
        'app ${tester.binding.lifecycleState}',
      );
      expect(done(), isTrue, reason: what);
    }

    /// Asks for the front the way the app does, as a person's click would.
    Future<void> kapyToFront() async {
      windows.allowToFront();
      await windowManager.focus();
    }

    /// What was reached still holds two seconds later.
    Future<void> stays(bool shown) async {
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(panel.isShown, shown);
      expect(windows.barVisible, shown);
    }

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
          onOpenNote: (_) {},
          onShareNote: (_) {},
          onMicrophoneSettings: () {},
        ),
        child: const MaterialApp(home: SizedBox.expand()),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    await windowManager.ensureInitialized();

    // The test binding forgets the app's lifecycle as a test starts, and
    // Windows tells it again only when it changes: another app comes first.
    final other = await Process.start('powershell', [
      '-NoProfile',
      '-Command',
      'Add-Type -AssemblyName System.Windows.Forms; '
          r'$form = New-Object System.Windows.Forms.Form; '
          "\$form.Text = '$_otherTitle'; "
          r'[System.Windows.Forms.Application]::Run($form)',
    ]);
    addTearDown(other.kill);
    await until(() => windows.named(_otherTitle) != 0, 'another app');
    final otherWindow = windows.named(_otherTitle);
    windows.toFront(otherWindow);
    await until(() => windows.front() == otherWindow, 'the other app first');
    await kapyToFront();
    await until(() {
      final front = windows.front();
      return front != 0 && front != otherWindow;
    }, 'Kapy Notes first');
    await until(
      () => tester.binding.lifecycleState == AppLifecycleState.resumed,
      'Kapy Notes in front',
    );
    final kapy = windows.front();

    // The question is the bar's alone, so it shows over Kapy Notes too.
    audio.startCall(_call);
    await until(() => panel.isShown && windows.barVisible, 'the question');
    expect(control.face, isA<ControlAsking>());

    // The bar is on screen before Windows has told it its measured size.
    final record = find.byKey(const ValueKey('meeting-record'));
    await until(
      () => record.hitTestable().evaluate().isNotEmpty,
      'the question at its size',
    );
    await tester.tap(record);
    await until(() => recorder.value is Recording, 'recording');
    await until(
      () => !panel.isShown && !windows.barVisible,
      'the bar stepped aside',
    );
    await stays(false);

    windows.toFront(otherWindow);
    await until(() => windows.front() == otherWindow, 'the other app in front');
    await until(
      () => panel.isShown && windows.barVisible,
      'the bar back over the other app',
    );
    await stays(true);
    expect(windows.front(), otherWindow, reason: 'the bar takes no focus');

    other.kill();
    await other.exitCode;
    await kapyToFront();
    await until(() => windows.front() == kapy, 'Kapy Notes in front again');
    await until(
      () => !panel.isShown && !windows.barVisible,
      'the bar stepped aside again',
    );
    await stays(false);
    expect(recorder.value, isA<Recording>());

    await control.stop();
    await until(() => recorder.value is! Recording, 'stopped');
    // ignore: avoid_print
    print('MEETING_CONTROL done');
  });
}
