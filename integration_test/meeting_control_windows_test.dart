// The Recording bar on Windows, on a real engine: a second Flutter view in a
// window of the runner's own (windows/runner/meeting_control_panel.cpp),
// which stays away from a recording under way while Kapy Notes is in front
// and is there once another app is. Windows says which one is in front
// through the app's lifecycle, which only a real window gets.
//
//   flutter test integration_test/meeting_control_windows_test.dart -d windows
import 'dart:async';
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

  late final _key = _user32
      .lookupFunction<
        Void Function(Uint8, Uint8, Uint32, UintPtr),
        void Function(int, int, int, int)
      >('keybd_event');

  var _alt = false;

  /// Windows lets a background app come forward only if the last input was
  /// its own. Holding Alt is that input. An event that moves and presses
  /// nothing is not, so the front never moves and the check reads whatever
  /// window is left as Kapy Notes.
  void holdAlt() {
    if (_alt) return;
    _key(0x12, 0x38, 0, 0);
    _alt = true;
  }

  void releaseAlt() {
    if (!_alt) return;
    _key(0x12, 0x38, 2, 0);
    _alt = false;
  }

  void toFront(int window) {
    holdAlt();
    _toFront(window);
    releaseAlt();
  }
}

void main() {
  offlineBinding();

  testWidgets('the Recording bar steps aside while Kapy Notes is in front, '
      'and is back once another app is', (tester) async {
    final windows = _Windows();
    addTearDown(windows.releaseAlt);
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

    /// Pumps until [done], for at most 15 seconds. The last result is what
    /// counts: calling [done] again in the assertion would move the front a
    /// second time and fail a pass it had just seen.
    Future<void> until(FutureOr<bool> Function() done, String what) async {
      var ok = await done();
      for (var i = 0; i < 150 && !ok; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        ok = await done();
      }
      // ignore: avoid_print
      print(
        'MEETING_CONTROL $what: shown ${panel.isShown}, '
        'window visible ${windows.barVisible}, '
        'app ${tester.binding.lifecycleState}, '
        'front ${windows.front()}',
      );
      expect(ok, isTrue, reason: what);
    }

    /// Asks for the front the way the app does, as a person's click would.
    Future<void> kapyToFront() async {
      windows.holdAlt();
      try {
        await windowManager.focus();
      } finally {
        windows.releaseAlt();
      }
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
    // Windows tells it again only when the front changes. Coming back before
    // that loss is told leaves the binding empty, and no later wait hears a
    // resumed that was never sent. A window that is merely not the other app
    // is not Kapy Notes.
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
    await until(() async {
      if (!await windowManager.isFocused()) await kapyToFront();
      return await windowManager.isFocused();
    }, 'Kapy Notes can come forward');
    await until(() {
      if (windows.front() != otherWindow) windows.toFront(otherWindow);
      return windows.front() == otherWindow &&
          tester.binding.lifecycleState == AppLifecycleState.inactive;
    }, 'the other app is in front, and said');
    await until(() async {
      if (!await windowManager.isFocused()) await kapyToFront();
      return await windowManager.isFocused() &&
          tester.binding.lifecycleState == AppLifecycleState.resumed;
    }, 'Kapy Notes in front');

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

    await until(() {
      if (windows.front() != otherWindow) windows.toFront(otherWindow);
      return windows.front() == otherWindow;
    }, 'the other app in front');
    await until(
      () => panel.isShown && windows.barVisible,
      'the bar back over the other app',
    );
    await stays(true);
    expect(windows.front(), otherWindow, reason: 'the bar takes no focus');

    other.kill();
    await other.exitCode;
    await until(() async {
      if (!await windowManager.isFocused()) await kapyToFront();
      return await windowManager.isFocused();
    }, 'Kapy Notes in front again');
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
