import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_prefs.dart';
import 'package:kapy_notes/calendar/next_meetings.dart';
import 'package:kapy_notes/core/desktop_integration.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/system_shutdown.dart';
import 'package:kapy_notes/core/window_chrome.dart';
import 'package:kapy_notes/core/window_pin.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/meetings/meeting_audio.dart';
import 'package:kapy_notes/meetings/meeting_recorder.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';

/// Records what the runners were asked to do, and answers for them.
///
/// The behaviour worth pinning down here is a sequence of native calls —
/// prevent the close, put up the tray, hide rather than quit — and none of it
/// can be seen from the widget tree. The channels are the seam.
class _NativeRecorder {
  _NativeRecorder(this.channel, {required this.sequence});

  final String channel;
  final List<String> calls = [];
  final List<MethodCall> log = [];
  final Map<String, Object?> answers = {};

  /// The arguments of the most recent call to each method. Keyed rather than
  /// listed so it stays readable across the tests that clear [calls] partway
  /// through.
  final Map<String, Object?> lastArguments = {};

  /// Methods the host refuses, for the paths that have to survive a runner
  /// saying no.
  final Set<String> refuses = {};

  /// Single calls the host refuses, such as one chord among several.
  final List<bool Function(MethodCall call)> refusesCalls = [];

  /// Shared across the recorders, for the assertions that are about the order
  /// two different runners were spoken to in.
  final List<String> sequence;

  void install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(MethodChannel(channel), (call) async {
          calls.add(call.method);
          log.add(call);
          lastArguments[call.method] = call.arguments;
          sequence.add('$channel.${call.method}');
          if (refuses.contains(call.method) ||
              refusesCalls.any((refused) => refused(call))) {
            throw PlatformException(code: 'refused', message: call.method);
          }
          return answers[call.method];
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(channel), null),
    );
  }
}

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'test.json');

  @override
  Future<void> load() async {}

  @override
  void put(String key, Object? value) => data[key] = value;

  @override
  Future<void> flush() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<String> sequence;
  late _NativeRecorder window;
  late _NativeRecorder tray;
  late _NativeRecorder loginItem;
  late LayoutPrefs prefs;
  late DesktopIntegration integration;

  setUp(() {
    // The tray, close button and login item here are the macOS and Windows
    // ones. Linux offers the tray only where a tray host answers, and keeps
    // its login item in XDG autostart.
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    sequence = [];
    window = _NativeRecorder('window_manager', sequence: sequence)
      ..answers['isVisible'] = true
      // show() asks before it restores.
      ..answers['isMinimized'] = false
      ..answers['isMaximized'] = false
      ..answers['isFullScreen'] = false
      ..answers['getBounds'] = {
        'x': 100.0,
        'y': 80.0,
        'width': 600.0,
        'height': 720.0,
      }
      ..install();
    tray = _NativeRecorder('tray_manager', sequence: sequence)..install();
    loginItem = _NativeRecorder('kapynotes/login_item', sequence: sequence)
      ..answers['isSupported'] = true
      ..answers['isEnabled'] = false
      ..install();

    prefs = LayoutPrefs(_MemoryStore())..load();
    integration = DesktopIntegration(layoutPrefs: prefs);
    addTearDown(integration.dispose);
  });

  /// The preference is applied off a listener, so the work lands a microtask
  /// or two after the assignment.
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  /// A 1440 by 900 display with the menu bar across its top.
  _NativeRecorder installDisplay() =>
      _NativeRecorder(
          'dev.leanflutter.plugins/screen_retriever',
          sequence: sequence,
        )
        ..answers['getAllDisplays'] = {
          'displays': [
            {
              'id': 'primary',
              'name': 'Primary',
              'size': {'width': 1440.0, 'height': 900.0},
              'visiblePosition': {'dx': 0.0, 'dy': 24.0},
              'visibleSize': {'width': 1440.0, 'height': 876.0},
              'scaleFactor': 2.0,
            },
          ],
        }
        ..install();

  /// Desktop now starts with the tray on, so anything testing the way there
  /// has to ask for the other end rather than inherit it from the default.
  Future<void> startWithoutTray() async {
    prefs.keepRunningInBackground = false;
    await settle();
    window.calls.clear();
    tray.calls.clear();
  }

  test(
    'the smallest window grows with the zoom, up to what the display '
    'holds, and a window too small for it grows to it on its display',
    () async {
      final screen = installDisplay();
      window.answers['getBounds'] = {
        'x': 900.0,
        'y': 80.0,
        'width': 500.0,
        'height': 720.0,
      };
      Matcher size(double width, double height) =>
          allOf(containsPair('width', width), containsPair('height', height));

      prefs.zoom = 1.5;
      await settle();
      await settle();
      expect(window.lastArguments['setMinimumSize'], size(600, 780));
      expect(
        window.lastArguments['setBounds'],
        allOf(
          containsPair('x', 840.0),
          containsPair('y', 80.0),
          size(600, 780),
        ),
        reason: 'it grows, and moves left rather than off the display',
      );
      expect(screen.calls, ['getAllDisplays']);

      prefs.zoom = 2;
      await settle();
      await settle();
      expect(
        window.lastArguments['setMinimumSize'],
        size(800, 876),
        reason: 'never taller than the display',
      );

      window.calls.clear();
      window.answers['getBounds'] = {
        'x': 400.0,
        'y': 24.0,
        'width': 1040.0,
        'height': 876.0,
      };
      prefs.resetZoom();
      await settle();
      await settle();
      expect(
        window.lastArguments['setMinimumSize'],
        size(
          LayoutPrefs.minimumWindowSize.width,
          LayoutPrefs.minimumWindowSize.height,
        ),
      );
      expect(window.calls, isNot(contains('setBounds')));
    },
  );

  group('the smallest window at launch', () {
    _NativeRecorder linuxRunner() =>
        _NativeRecorder('kapynotes/linux', sequence: sequence)..install();

    Matcher size(double width, double height) =>
        allOf(containsPair('width', width), containsPair('height', height));

    final smallest = LayoutPrefs.minimumWindowSize;

    test('Linux sets it once the window shows, at 100% with no zoom or '
        'Settings to ask for it', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
      installDisplay();
      final runner = linuxRunner();

      await integration.initialize(ShortcutPrefs(_MemoryStore())..load());
      await settle();

      expect(
        runner.lastArguments['setMinimumSize'],
        size(smallest.width, smallest.height),
      );
      expect(
        window.calls,
        isNot(contains('setMinimumSize')),
        reason:
            'the plugin sets it on the GdkWindow, where a header bar '
            'takes its shadow out of it',
      );
      expect(window.calls, isNot(contains('setBounds')));
    });

    test(
      'Linux grows a window saved smaller than it, on its display',
      () async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
        installDisplay();
        final runner = linuxRunner();
        window.answers['getBounds'] = {
          'x': 100.0,
          'y': 80.0,
          'width': smallest.width - 100,
          'height': smallest.height - 100,
        };

        await integration.initialize(ShortcutPrefs(_MemoryStore())..load());
        await settle();

        expect(
          runner.lastArguments['setMinimumSize'],
          size(smallest.width, smallest.height),
        );
        expect(
          window.lastArguments['setBounds'],
          size(smallest.width, smallest.height),
        );
      },
    );

    test('Linux keeps the zoom a saved window had', () async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
      installDisplay();
      final runner = linuxRunner();
      prefs.zoom = 1.5;

      await integration.initialize(ShortcutPrefs(_MemoryStore())..load());
      await settle();

      expect(
        runner.lastArguments['setMinimumSize'],
        size(smallest.width * 1.5, smallest.height * 1.5),
      );
    });

    test('macOS and Windows already have it from the window options, so '
        'launch does not ask again at 100%', () async {
      for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
        AppPlatform.debugTargetPlatformOverride = platform;
        window.calls.clear();
        final subject = DesktopIntegration(layoutPrefs: prefs);
        addTearDown(subject.dispose);

        await subject.initialize(ShortcutPrefs(_MemoryStore())..load());
        await settle();

        expect(
          window.calls,
          isNot(contains('setMinimumSize')),
          reason: '$platform',
        );
      }
    });
  });

  test('a modal borrows its width at the zoom', () async {
    installDisplay();
    prefs.zoom = 1.5;
    await settle();
    await settle();
    window.answers['getBounds'] = {
      'x': 200.0,
      'y': 80.0,
      'width': 600.0,
      'height': 780.0,
    };

    await integration.withMinimumWindowWidth(680, () async {
      expect(window.lastArguments['setBounds'], containsPair('width', 1020.0));
      expect(
        window.lastArguments['setMinimumSize'],
        containsPair('width', 1020.0),
      );
    });

    expect(
      window.lastArguments['setMinimumSize'],
      allOf(containsPair('width', 600.0), containsPair('height', 780.0)),
      reason: 'the zoomed smallest window, not the one at 100%',
    );
  });

  test('a modal borrows width and gives the squeezed window back', () async {
    window.answers['getBounds'] = {
      'x': 200.0,
      'y': 80.0,
      'width': 520.0,
      'height': 720.0,
    };

    late final Map<Object?, Object?> expandedBounds;
    late final Map<Object?, Object?> expandedMinimum;
    final rememberedSize = prefs.windowSize;
    final result = await integration.withMinimumWindowWidth(680, () async {
      sequence.add('modal');
      expandedBounds = Map<Object?, Object?>.from(
        window.lastArguments['setBounds']! as Map,
      );
      expandedMinimum = Map<Object?, Object?>.from(
        window.lastArguments['setMinimumSize']! as Map,
      );
      integration.onWindowResized();
      await settle();
      expect(
        prefs.windowSize,
        rememberedSize,
        reason: 'the borrowed width is not the user\'s saved window size',
      );
      return 'closed';
    });

    expect(result, 'closed');
    expect(expandedBounds, containsPair('x', 120.0));
    expect(expandedBounds, containsPair('width', 680.0));
    expect(expandedBounds, containsPair('height', 720.0));
    expect(expandedMinimum, containsPair('width', 680.0));
    expect(
      sequence,
      containsAllInOrder([
        'window_manager.getBounds',
        'window_manager.setMinimumSize',
        'window_manager.setBounds',
        'modal',
        'window_manager.setMinimumSize',
        'window_manager.setBounds',
      ]),
    );
    expect(
      window.lastArguments['setMinimumSize'],
      containsPair('width', LayoutPrefs.minimumWindowSize.width),
    );
    expect(window.lastArguments['setBounds'], containsPair('x', 200.0));
    expect(window.lastArguments['setBounds'], containsPair('width', 520.0));
    expect(prefs.windowSize, const Size(520, 720));
    expect(prefs.windowPosition, const Offset(200, 80));
  });

  test('a completed move remembers the full normal window bounds', () async {
    window.answers['getBounds'] = {
      'x': 914.0,
      'y': 62.0,
      'width': 600.0,
      'height': 720.0,
    };

    integration.onWindowMoved();
    await settle();

    expect(prefs.windowPosition, const Offset(914, 62));
    expect(prefs.windowSize, const Size(600, 720));
    expect(prefs.windowBounds, const Rect.fromLTWH(914, 62, 600, 720));
    expect(
      window.calls,
      containsAllInOrder(['isMaximized', 'isFullScreen', 'getBounds']),
    );
  });

  test('a minimised window, parked off screen, is not remembered', () async {
    prefs.rememberWindowBounds(const Rect.fromLTWH(914, 62, 600, 720));
    window.answers['isMinimized'] = true;
    window.answers['getBounds'] = {
      'x': -32000.0,
      'y': -32000.0,
      'width': 160.0,
      'height': 28.0,
    };

    integration.onWindowMoved();
    await integration.save();

    expect(prefs.windowBounds, const Rect.fromLTWH(914, 62, 600, 720));
    expect(window.calls, isNot(contains('getBounds')));
  });

  test('maximized bounds do not replace the last normal placement', () async {
    prefs.rememberWindowBounds(const Rect.fromLTWH(914, 62, 600, 720));
    window.answers['isMaximized'] = true;
    window.answers['getBounds'] = {
      'x': 0.0,
      'y': 0.0,
      'width': 1440.0,
      'height': 900.0,
    };

    integration.onWindowResized();
    await settle();

    expect(prefs.windowBounds, const Rect.fromLTWH(914, 62, 600, 720));
    expect(window.calls, isNot(contains('getBounds')));
  });

  test('the tray and the close button follow the preference', () async {
    await startWithoutTray();

    prefs.keepRunningInBackground = true;
    await settle();

    expect(window.calls, contains('setPreventClose'));
    expect(tray.calls, containsAll(['setIcon', 'setContextMenu']));

    prefs.keepRunningInBackground = false;
    await settle();

    expect(tray.calls, contains('destroy'));
  });

  test('the tray menu offers the meeting recording as it stands: Record '
      'Meeting, then Off the Record and Stop Recording (KAP-1092)', () async {
    await startWithoutTray();
    prefs.keepRunningInBackground = true;
    await settle();
    List<Object?> labels() => [
      for (final item
          in ((tray.lastArguments['setContextMenu'] as Map)['menu']
                  as Map)['items']
              as List)
        (item as Map)['label'],
    ];
    expect(labels(), isNot(contains('Record Meeting')));

    final recorder = ValueNotifier<MeetingRecorderState>(const NotRecording());
    addTearDown(recorder.dispose);
    integration.showRecording(
      recorder,
      record: () {},
      offTheRecord: () {},
      stop: () {},
    );
    await settle();
    expect(labels(), contains('Record Meeting'));

    final recording = Recording(
      call: null,
      startedAt: DateTime(2026, 12, 30, 10),
      hearing: MeetingHearing.roomOnly,
    );
    recorder.value = recording;
    await settle();
    expect(labels(), containsAll(['Off the Record', 'Stop Recording']));
    expect(labels(), isNot(contains('Record Meeting')));

    recorder.value = recording.offTheRecord;
    await settle();
    expect(labels(), contains('Resume Recording'));

    recorder.value = const Ended(EndReason.stopped, null);
    await settle();
    expect(labels(), contains('Record Meeting'));
    expect(labels(), isNot(contains('Stop Recording')));
  });

  test('a close is a hide only while the app is set to stay', () async {
    await startWithoutTray();

    // Both platforms report the close whether or not it was prevented, so
    // doing nothing has to be the answer when it was not.
    integration.onWindowClose();
    await settle();
    expect(window.calls, isNot(contains('hide')));

    prefs.keepRunningInBackground = true;
    await settle();
    integration.onWindowClose();
    await settle();
    expect(window.calls, contains('hide'));
  });

  test('the first close to the tray on a first-run device sends one note, '
      'never again; a device from before it sends none (KAP-1049)', () async {
    await startWithoutTray();
    var notes = 0;
    integration.onFirstClosedToTray = () async => notes++;
    prefs.keepRunningInBackground = true;
    await settle();

    integration.onWindowClose();
    await settle();
    await settle();
    expect(window.calls, contains('hide'));
    expect(notes, 0, reason: 'this device used the app before the note');

    prefs.expectClosedToTray();
    for (var i = 0; i < 2; i++) {
      integration.onWindowClose();
      await settle();
      await settle();
    }
    expect(notes, 1);
    expect(prefs.closedToTray, isTrue);
  });

  test(
    'turning it off with the window hidden brings the window back',
    () async {
      prefs.keepRunningInBackground = true;
      await settle();

      // What the tray was hiding it behind.
      window.answers['isVisible'] = false;
      window.calls.clear();

      prefs.keepRunningInBackground = false;
      await settle();

      // Otherwise there is no window on screen and no tray icon left to click.
      expect(window.calls, containsAll(['show', 'focus']));
    },
  );

  test('summoning the window reports that it is ready for writing', () async {
    window.answers['isFocused'] = false;
    var opened = 0;
    integration.onOpenRequested = () => opened++;

    await integration.toggleWindow();

    expect(
      window.calls,
      containsAllInOrder(['isVisible', 'isFocused', 'show', 'focus']),
    );
    expect(opened, 1);

    // The focus that follows the summon is the same coming back, not another.
    integration.onWindowFocus();
    expect(opened, 1);
  });

  test('a window that only gets the focus back from another app reports '
      'nothing; one coming back from minimised or put away does', () async {
    var opened = 0;
    integration.onOpenRequested = () => opened++;

    integration.onWindowFocus();
    expect(opened, 0);

    integration.onWindowMinimize();
    integration.onWindowFocus();
    expect(opened, 1);
    integration.onWindowFocus();
    expect(opened, 1);

    window.answers['isVisible'] = true;
    window.answers['isFocused'] = true;
    await integration.toggleWindow();
    expect(window.calls, contains('hide'));
    integration.onWindowFocus();
    expect(opened, 2);
  });

  test('the window coming forward after a close put it away to the tray is '
      'coming back', () async {
    await startWithoutTray();
    prefs.keepRunningInBackground = true;
    await settle();
    var opened = 0;
    integration.onOpenRequested = () => opened++;

    integration.onWindowClose();
    await settle();
    expect(window.calls, contains('hide'));
    integration.onWindowFocus();
    expect(opened, 1);
    integration.onWindowFocus();
    expect(opened, 1, reason: 'a later plain focus is not');
  });

  test('summoning a minimised window is one coming back: the focus that '
      'follows it reports nothing more', () async {
    window.answers['isFocused'] = false;
    var opened = 0;
    integration.onOpenRequested = () => opened++;

    integration.onWindowMinimize();
    await integration.toggleWindow();
    expect(opened, 1);
    integration.onWindowFocus();
    expect(opened, 1);
  });

  test('on a Mac, the window coming forward after the person hid the app '
      'is coming back', () async {
    await integration.initialize(ShortcutPrefs(_MemoryStore())..load());
    var opened = 0;
    integration.onOpenRequested = () => opened++;

    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          DesktopIntegration.appHidden.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('hidden'),
          ),
          (_) {},
        );
    integration.onWindowFocus();
    expect(opened, 1);
    integration.onWindowFocus();
    expect(opened, 1, reason: 'a later plain focus is not');
  });

  test('follows the window into full screen and out, for the bar that steps '
      "past a Mac's window buttons only outside it", () {
    addTearDown(() => WindowChrome.fullScreen.value = false);
    integration.onWindowEnterFullScreen();
    expect(WindowChrome.fullScreen.value, isTrue);
    integration.onWindowLeaveFullScreen();
    expect(WindowChrome.fullScreen.value, isFalse);
  });

  test('a tray that will not appear leaves the close button alone', () async {
    // Reported, not thrown: a tray is a convenience and must not take the app
    // down with it. The report would otherwise fail this test.
    final onError = FlutterError.onError;
    FlutterError.onError = (_) {};
    addTearDown(() => FlutterError.onError = onError);

    tray.refuses.add('setIcon');
    prefs.keepRunningInBackground = true;
    await settle();

    // Hiding the window with nothing in the tray would strand it, so the
    // close button keeps meaning what it always did.
    integration.onWindowClose();
    await settle();
    expect(window.calls, isNot(contains('hide')));
  });

  test('quitting saves first, and takes the tray icon with it', () async {
    prefs.keepRunningInBackground = true;
    await settle();
    sequence.clear();

    var flushed = false;
    integration.onBeforeQuit = () async => flushed = true;
    await integration.quit();

    expect(flushed, isTrue, reason: 'notes must reach disk before the exit');
    // An icon that outlives the app it belongs to is one the user goes on
    // clicking at, so it has to go first.
    expect(
      sequence.indexOf('tray_manager.destroy'),
      lessThan(sequence.indexOf('window_manager.destroy')),
    );
  });

  /// What the Windows runner sends when Restart Manager — the installer —
  /// or a logoff asks this process to end.
  Future<void> sendShutdown() {
    return TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          SystemShutdown.channel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('shutdown'),
          ),
          (_) {},
        );
  }

  test(
    'an installer asking the app to end is not answered with a hide',
    () async {
      // The configuration this went wrong in, which is also the default one:
      // the close button hides to the tray, so the WM_CLOSE Restart Manager
      // falls back to was swallowed and the process lived on holding the very
      // files the installer had come to replace.
      await integration.initialize(ShortcutPrefs(_MemoryStore())..load());
      prefs.keepRunningInBackground = true;
      await settle();
      window.calls.clear();
      tray.calls.clear();

      var flushed = false;
      integration.onBeforeQuit = () async => flushed = true;

      await sendShutdown();

      expect(flushed, isTrue, reason: 'notes must reach disk before the exit');
      expect(window.calls, contains('destroy'));
      expect(window.calls, isNot(contains('hide')));
      expect(tray.calls, contains('destroy'));
    },
  );

  test('being asked to leave twice still only leaves once', () async {
    // An update arrives here from both ends at once: the updater quits the
    // app at the same moment the installer it has just launched asks Windows
    // to make it. Destroying the window twice is a crash.
    await integration.initialize(ShortcutPrefs(_MemoryStore())..load());
    await settle();
    window.calls.clear();

    var saves = 0;
    integration.onBeforeQuit = () async => saves++;

    await Future.wait([sendShutdown(), integration.quit()]);
    await integration.quit();

    expect(saves, 1);
    expect(window.calls.where((call) => call == 'destroy'), hasLength(1));
  });

  test('quitting still closes the window when the final save fails', () async {
    integration.onBeforeQuit = () async => throw StateError('disk failed');

    await integration.quit();

    expect(window.calls, contains('setPreventClose'));
    expect(window.calls, contains('destroy'));
  });

  test('Linux quits through the runner and leaves the window up', () async {
    // GTK destroying the window under a running isolate crashes the process
    // on its way out: the window calls already queued still run, and there is
    // no window left for them.
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    final runner = _NativeRecorder(
      'kapynotes/system_shutdown',
      sequence: sequence,
    )..install();

    var flushed = false;
    integration.onBeforeQuit = () async => flushed = true;
    await integration.quit();

    expect(flushed, isTrue, reason: 'notes must reach disk before the exit');
    expect(runner.calls, ['quit']);
    expect(window.calls, isNot(contains('destroy')));
  });

  /// What the Linux runner sends when a logout asks whether it may.
  Future<void> sendSave() {
    return TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          SystemShutdown.channel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('save'),
          ),
          (_) {},
        );
  }

  test('a Linux logout that only asks gets the save, not the quit', () async {
    // The dialog that follows can still call the logout off, and an app that
    // had quit would be gone from a session that carries on, its tray icon
    // and shortcuts with it. GTK ends the process if the logout goes ahead.
    await integration.initialize(ShortcutPrefs(_MemoryStore())..load());
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    final runner = _NativeRecorder(
      'kapynotes/system_shutdown',
      sequence: sequence,
    )..install();
    await settle();
    window.calls.clear();
    tray.calls.clear();

    var saves = 0;
    integration.onBeforeQuit = () async => saves++;

    await sendSave();

    expect(saves, 1, reason: 'the logout waits for this save');
    expect(runner.calls, isEmpty);
    expect(tray.calls, isNot(contains('destroy')));
    expect(window.calls, isNot(contains('setPreventClose')));

    // Being asked to end, after a logout that was called off, still quits.
    await sendShutdown();

    expect(saves, 2);
    expect(runner.calls, ['quit']);
  });

  test('Linux names the desktop when another client holds a chord', () async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
    final hotKeys = _NativeRecorder(
      'dev.leanflutter.plugins/hotkey_manager',
      sequence: sequence,
    )..refuses.add('register');
    hotKeys.install();

    final error = await integration.trySystemShortcut(
      ShortcutAction.openApp,
      ShortcutPrefs.defaultFor(ShortcutAction.openApp)!,
    );

    expect(hotKeys.calls, ['register']);
    expect(
      error,
      'That shortcut is already used by your desktop or another app.',
    );
    expect(integration.isTaken(ShortcutAction.openApp), isTrue);
  });

  test(
    'a first launch opens at login, and later ones leave it alone',
    () async {
      final store = _MemoryStore();
      final shortcuts = ShortcutPrefs(_MemoryStore())..load();

      final first = DesktopIntegration(layoutPrefs: LayoutPrefs(store)..load());
      addTearDown(first.dispose);
      await first.initialize(shortcuts);

      expect(loginItem.calls, contains('setEnabled'));
      expect((LayoutPrefs(store)..load()).loginItemDefaultApplied, isTrue);

      // Whatever the user did with it afterwards is the last word. A default
      // that reasserted itself every launch would not be a default.
      loginItem.calls.clear();
      final second = DesktopIntegration(
        layoutPrefs: LayoutPrefs(store)..load(),
      );
      addTearDown(second.dispose);
      await second.initialize(shortcuts);

      expect(loginItem.calls, isNot(contains('setEnabled')));
    },
  );

  test('a host with no mechanism keeps its one chance for later', () async {
    // macOS 12 has no login-item API this sandbox may use. Spending the
    // default against it would mean an upgrade to 13 never got one.
    loginItem.answers['isSupported'] = false;
    final store = _MemoryStore();

    final integration = DesktopIntegration(
      layoutPrefs: LayoutPrefs(store)..load(),
    );
    addTearDown(integration.dispose);
    await integration.initialize(ShortcutPrefs(_MemoryStore())..load());

    expect(loginItem.calls, isNot(contains('setEnabled')));
    expect((LayoutPrefs(store)..load()).loginItemDefaultApplied, isFalse);
  });

  test('the login item is read back from the OS, not assumed', () async {
    await integration.refreshLoginItem();
    expect(integration.loginItemSupported, isTrue);
    expect(integration.loginItemEnabled, isFalse);

    // A registration the OS accepts.
    loginItem.answers['isEnabled'] = true;
    expect(await integration.setLoginItemEnabled(true), isNull);
    expect(integration.loginItemEnabled, isTrue);
  });

  test('a refused login item reports why and stays off', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('kapynotes/login_item'), (
          call,
        ) async {
          if (call.method == 'isSupported') return true;
          if (call.method == 'isEnabled') return false;
          throw PlatformException(
            code: 'requires-approval',
            message: 'Allow Kapy Notes in System Settings.',
          );
        });

    expect(
      await integration.setLoginItemEnabled(true),
      'Allow Kapy Notes in System Settings.',
    );
    expect(integration.loginItemEnabled, isFalse);
  });

  test(
    'a host with no login items at all is reported as unsupported',
    () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('kapynotes/login_item'),
            null,
          );

      await integration.refreshLoginItem();
      expect(integration.loginItemSupported, isFalse);
      expect(integration.loginItemEnabled, isFalse);
    },
  );

  test(
    'the pin reaches the window manager, and only when it changes',
    () async {
      expect(window.calls, isNot(contains('setAlwaysOnTop')));

      prefs.alwaysOnTop = true;
      await settle();
      expect(window.calls, contains('setAlwaysOnTop'));

      // LayoutPrefs notifies for every dragged pixel of the sidebar, so an
      // unguarded listener would cross the channel on each one.
      window.calls.clear();
      prefs.sidebarWidth = LayoutPrefs.defaultSidebarWidth + 40;
      prefs.sidebarWidth = LayoutPrefs.defaultSidebarWidth + 80;
      await settle();
      expect(window.calls, isNot(contains('setAlwaysOnTop')));

      prefs.alwaysOnTop = false;
      await settle();
      expect(window.calls, contains('setAlwaysOnTop'));
    },
  );

  test('the pin is given up before a window we do not own goes up', () async {
    prefs.alwaysOnTop = true;
    await settle();
    window.calls.clear();

    expect(await integration.releaseAlwaysOnTop(), isTrue);

    // Awaited, and before the preference is touched: the caller is about to
    // put Sparkle's panel on screen and cannot wait for a listener to catch
    // up. A panel opened over a window still at floating level is the bug.
    expect(window.calls, ['setAlwaysOnTop']);
    expect(window.lastArguments['setAlwaysOnTop'], {'isAlwaysOnTop': false});
    // Given up rather than borrowed, so the toolbar button goes out with it
    // and one press puts it back. Nothing says when Sparkle's panel closes.
    expect(prefs.alwaysOnTop, isFalse);

    // And the preference change that follows must not cross the channel a
    // second time to say what has already been said.
    await settle();
    expect(window.calls, ['setAlwaysOnTop']);
  });

  test('a window that was never on top has nothing to give up', () async {
    await settle();
    window.calls.clear();

    expect(await integration.releaseAlwaysOnTop(), isFalse);
    expect(window.calls, isEmpty);
  });

  test('the runner can ask for the pin before it opens a panel', () async {
    // The About panel is the caller: AppKit opens it at the ordinary window
    // level, underneath a window kept on top, and choosing About looks like
    // it did nothing.
    await integration.initialize(ShortcutPrefs(_MemoryStore())..load());
    prefs.alwaysOnTop = true;
    await settle();
    window.calls.clear();

    // The runner puts its panel up when this reply arrives, so awaiting the
    // ask is also the assertion that the reply comes after the window has
    // been lowered rather than before it.
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          WindowPin.channel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('release'),
          ),
          (_) {},
        );

    expect(window.lastArguments['setAlwaysOnTop'], {'isAlwaysOnTop': false});
    expect(prefs.alwaysOnTop, isFalse);
  });

  test('a pin saved last time is re-asserted on the new window', () async {
    // A fresh window starts unpinned however the preference was left, so
    // startup has to say so rather than wait for a change that never comes.
    final restored = LayoutPrefs(_MemoryStore()..data['alwaysOnTop.v1'] = true)
      ..load();
    final second = DesktopIntegration(layoutPrefs: restored);
    addTearDown(second.dispose);
    window.calls.clear();

    await second.initialize(ShortcutPrefs(_MemoryStore())..load());

    expect(window.calls, contains('setAlwaysOnTop'));
  });

  group('the menu bar panel', () {
    late _NativeRecorder hotKeys;
    late _NativeRecorder panel;
    late DesktopIntegration subject;

    setUp(() {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      hotKeys = _NativeRecorder(
        'dev.leanflutter.plugins/hotkey_manager',
        sequence: sequence,
      )..install();
      panel = _NativeRecorder('kapynotes/menubar_panel', sequence: sequence)
        ..answers['isSupported'] = true
        ..answers['isControlPressed'] = false
        ..install();
      // After the recorders, so that it is disposed while they still answer.
      subject = DesktopIntegration(layoutPrefs: prefs);
      addTearDown(subject.dispose);
    });

    List<String> held(String method) => [
      for (final call in hotKeys.log)
        if (call.method == method)
          (call.arguments as Map)['identifier']! as String,
    ];

    test(
      'its shortcut is registered only while the menu bar icon is',
      () async {
        await subject.initialize(ShortcutPrefs(_MemoryStore())..load());
        expect(held('register'), contains('kapynotes.openMenuBarPanel'));
        expect(subject.isTaken(ShortcutAction.openMenuBarPanel), isFalse);

        prefs.keepRunningInBackground = false;
        await settle();
        await settle();
        expect(held('unregister'), contains('kapynotes.openMenuBarPanel'));

        hotKeys.log.clear();
        await subject.trySystemShortcut(
          ShortcutAction.openMenuBarPanel,
          ShortcutPrefs.defaultFor(ShortcutAction.openMenuBarPanel)!,
        );
        expect(
          held('register'),
          isEmpty,
          reason: 'changed in Settings while the icon is off, it waits for it',
        );
      },
    );

    test('the chord saved for Open Kapy Notes is the one registered, which '
        "the panel's footer names", () async {
      final shortcuts = ShortcutPrefs(_MemoryStore())..load();
      shortcuts.update(
        ShortcutAction.openApp,
        const ShortcutBinding(
          logicalKey: LogicalKeyboardKey.keyJ,
          physicalKey: PhysicalKeyboardKey.keyJ,
          meta: true,
          control: true,
        ),
      );
      await subject.initialize(shortcuts);

      final registered = [
        for (final call in hotKeys.log)
          if (call.method == 'register' &&
              (call.arguments as Map)['identifier'] == 'kapynotes.openApp')
            call.arguments as Map,
      ];
      expect(registered, hasLength(1));
      expect(registered.single['key'], {
        'usageCode': PhysicalKeyboardKey.keyJ.usbHidUsage,
      });
      expect(registered.single['modifiers'], ['control', 'meta']);
    });

    test('the summon shortcut opens what is on screen instead, when there '
        'is something, and otherwise shows the window', () async {
      _NativeRecorder(
        'dev.leanflutter.plugins/hotkey_manager_event',
        sequence: sequence,
      ).install();
      await subject.initialize(ShortcutPrefs(_MemoryStore())..load());
      Future<void> press() async {
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              'dev.leanflutter.plugins/hotkey_manager_event',
              const StandardMethodCodec().encodeSuccessEnvelope({
                'type': 'onKeyDown',
                'data': {'identifier': 'kapynotes.openApp'},
              }),
              (_) {},
            );
        await settle();
        await settle();
      }

      window.answers['isFocused'] = false;
      var asked = 0;
      var there = true;
      subject.summonInstead = () {
        asked++;
        return there;
      };
      window.calls.clear();
      await press();
      expect(asked, 1);
      expect(window.calls, isEmpty);

      there = false;
      await press();
      expect(asked, 2);
      expect(window.calls, contains('isVisible'));
    });

    test('a chord another app holds is reported, and the icon still opens '
        'the panel', () async {
      hotKeys.refuses.add('register');
      await subject.initialize(ShortcutPrefs(_MemoryStore())..load());

      expect(subject.isTaken(ShortcutAction.openMenuBarPanel), isTrue);
      await subject.panel.click();
      expect(panel.calls, contains('show'));
    });

    test('a chord taken at launch leaves the tooltip without one', () async {
      hotKeys.refuses.add('register');
      await subject.initialize(ShortcutPrefs(_MemoryStore())..load());

      expect(subject.isTaken(ShortcutAction.openMenuBarPanel), isTrue);
      expect(tray.lastArguments['setToolTip'], {'toolTip': 'Kapy Notes'});
    });

    test('a refused change leaves the tooltip on the chord still held, and '
        'an accepted one moves it', () async {
      await subject.initialize(ShortcutPrefs(_MemoryStore())..load());
      expect(tray.lastArguments['setToolTip'], {
        'toolTip': 'Kapy Notes  ⌥⇧⌘Space',
      });

      const refused = ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyJ,
        physicalKey: PhysicalKeyboardKey.keyJ,
        meta: true,
        control: true,
      );
      hotKeys.refusesCalls.add(
        (call) =>
            call.method == 'register' &&
            ((call.arguments as Map)['key'] as Map)['usageCode'] ==
                refused.physicalKey.usbHidUsage,
      );
      expect(
        await subject.trySystemShortcut(
          ShortcutAction.openMenuBarPanel,
          refused,
        ),
        isNotNull,
      );
      expect(subject.isTaken(ShortcutAction.openMenuBarPanel), isFalse);
      expect(tray.lastArguments['setToolTip'], {
        'toolTip': 'Kapy Notes  ⌥⇧⌘Space',
      });

      expect(
        await subject.trySystemShortcut(
          ShortcutAction.openMenuBarPanel,
          const ShortcutBinding(
            logicalKey: LogicalKeyboardKey.keyK,
            physicalKey: PhysicalKeyboardKey.keyK,
            meta: true,
            control: true,
          ),
        ),
        isNull,
      );
      expect(tray.lastArguments['setToolTip'], {'toolTip': 'Kapy Notes  ⌃⌘K'});
    });

    test('with no multi-view switch in the engine there is no panel, and a '
        'click on the icon opens the menu', () async {
      panel.answers['isSupported'] = false;
      await subject.initialize(ShortcutPrefs(_MemoryStore())..load());

      expect(await subject.panel.click(), isFalse);
      await subject.panel.open();
      expect(panel.calls, isNot(contains('show')));
    });

    test('a ⌃-click opens the menu rather than the panel', () async {
      panel.answers['isControlPressed'] = true;
      expect(await subject.panel.click(), isFalse);
      expect(panel.calls, isNot(contains('show')));
    });
  });

  group('the meetings on the icon', () {
    final now = DateTime(2027, 1, 8, 10, 18);
    late CalendarPrefs calendarPrefs;
    late List<CalendarEvent> calendar;
    late List<String> asked;
    late List<Uri> opened;

    CalendarEvent meeting(
      String title,
      DateTime start, {
      Uri? link,
      Duration length = const Duration(minutes: 30),
    }) => CalendarEvent(
      kind: CalendarKind.google,
      accountId: 'a',
      calendarId: 'c',
      eventId: title,
      title: title,
      start: start.toUtc(),
      end: start.add(length).toUtc(),
      videoLink: link,
    );

    final standup = meeting(
      'Standup',
      DateTime(2027, 1, 8, 10, 30),
      link: Uri.parse('https://example.com/standup'),
    );
    final pricing = meeting(
      'Pricing review with Arjun',
      DateTime(2027, 1, 8, 14),
      link: Uri.parse('https://example.com/pricing'),
    );
    final review = meeting('Design review', DateTime(2027, 1, 8, 16, 30));
    final dinner = meeting('Dinner with Priya', DateTime(2027, 1, 8, 19, 30));

    Future<(DesktopIntegration, NextMeetings)> start() async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      calendarPrefs = CalendarPrefs(_MemoryStore());
      asked = [];
      opened = [];
      final subject = DesktopIntegration(
        layoutPrefs: prefs,
        openLink: (link) async {
          opened.add(link);
          return true;
        },
      );
      addTearDown(subject.dispose);
      subject.window = (
        openNote: (_) {},
        openNewNote: (_) {},
        openTasks: () {},
        openTask: (_) {},
        openMeeting: (_) {},
        openDayEntry: (_) {},
        showMeeting: (event) => asked.add(event.title),
        find: () {},
        newTask: () {},
        openSettings: () {},
        openKeepRunning: () {},
        openMenuBarSettings: () => asked.add('menu bar settings'),
        openSpeechLanguage: () => asked.add('speech language'),
        explainNoteLimit: () {},
      );
      prefs.keepRunningInBackground = false;
      await settle();
      prefs.keepRunningInBackground = true;
      await settle();
      final meetings = NextMeetings(
        read: (from, to) async => calendar,
        isOn: () =>
            subject.showsTrayIcon &&
            calendarPrefs.menuBarMeetings != MenuBarMeetings.off,
        switchChanges: Listenable.merge([calendarPrefs, subject]),
        now: () => now,
      );
      addTearDown(meetings.dispose);
      subject.showMeetings(meetings, calendarPrefs);
      tray.calls.clear();
      await meetings.start();
      await settle();
      return (subject, meetings);
    }

    /// A click on the menu's item [key], as the tray's runner reports it.
    Future<void> click(String key) async {
      final items =
          ((tray.lastArguments['setContextMenu'] as Map)['menu']
                  as Map)['items']
              as List;
      final id =
          (items.firstWhere((item) => (item as Map)['key'] == key)
              as Map)['id'];
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            'tray_manager',
            const StandardMethodCodec().encodeMethodCall(
              MethodCall('onTrayMenuItemClick', {'id': id}),
            ),
            (_) {},
          );
    }

    List<Object?> menuLabels() => [
      for (final item
          in ((tray.lastArguments['setContextMenu'] as Map)['menu']
                  as Map)['items']
              as List)
        (item as Map)['type'] == 'separator' ? '—' : item['label'],
    ];

    test('Windows: the next three head the menu, with Join for the one about '
        'to start, and the countdown is in the tooltip', () async {
      calendar = [standup, pricing, review, dinner];
      await start();

      expect(menuLabels(), [
        'Standup · in 12 min',
        'Pricing review with Arjun · 14:00',
        'Design review · 16:30',
        '—',
        'Join Standup',
        '—',
        'Choose what shows here…',
        '—',
        'Open Kapy Notes',
        'New note',
        '—',
        'Quit Kapy Notes',
      ]);
      expect(tray.lastArguments['setToolTip'], {
        'toolTip': 'Kapy Notes · Standup in 12 min',
      });
    });

    test(
      'Join waits until a meeting with a call is less than an hour away',
      () async {
        calendar = [review, pricing];
        await start();
        expect(menuLabels().take(3), [
          'Pricing review with Arjun · 14:00',
          'Design review · 16:30',
          '—',
        ]);
      },
    );

    test('no Join for a call more than an hour away', () async {
      calendar = [pricing, review];
      await start();
      expect(
        menuLabels().where((label) => '$label'.startsWith('Join')),
        isEmpty,
      );
    });

    test(
      'Only the time keeps the name out of the tooltip, not the menu',
      () async {
        calendar = [standup];
        await start();
        calendarPrefs.menuBarMeetings = MenuBarMeetings.timeOnly;
        await settle();
        expect(tray.lastArguments['setToolTip'], {
          'toolTip': 'Kapy Notes · Event in 12 min',
        });
        expect(menuLabels().first, 'Standup · in 12 min');
      },
    );

    test('Off takes everything away and stops reading', () async {
      calendar = [standup];
      final (_, meetings) = await start();
      calendarPrefs.menuBarMeetings = MenuBarMeetings.off;
      await settle();
      expect(meetings.isOn, isFalse);
      expect(tray.lastArguments['setToolTip'], {'toolTip': 'Kapy Notes'});
      expect(menuLabels().first, 'Open Kapy Notes');
    });

    test('with no calendar, or nothing in the next 24 hours, the menu is as '
        'it was', () async {
      calendar = [];
      await start();
      expect(tray.calls, isNot(contains('setContextMenu')));
      expect(tray.calls, isNot(contains('setToolTip')));
    });

    test('a row opens its meeting in the window, and Join its call', () async {
      calendar = [standup, pricing];
      final (subject, _) = await start();
      expect(subject.showsTrayIcon, isTrue);
      await click('meeting-1');
      await settle();
      await settle();
      expect(asked, ['Pricing review with Arjun']);
      await click('join');
      expect(opened, [standup.videoLink]);
    });

    test("the menu's Choose what shows here opens Settings at the icon's "
        'group', () async {
      calendar = [standup];
      await start();
      await click('choose-meetings');
      await settle();
      await settle();
      expect(asked, ['menu bar settings']);
    });

    test('a row says the time left of a meeting that is on, unless that is '
        'turned off', () async {
      calendar = [
        meeting(
          'Bengaluru sync',
          now.subtract(const Duration(minutes: 37)),
          length: const Duration(minutes: 90),
        ),
      ];
      await start();
      expect(menuLabels().first, 'Bengaluru sync · 53 min left');
      calendarPrefs.menuBarTimeLeft = false;
      await settle();
      await settle();
      expect(menuLabels().first, 'Bengaluru sync · now');
    });

    test('the icon leaving takes the reading with it', () async {
      calendar = [standup];
      final (_, meetings) = await start();
      expect(meetings.isOn, isTrue);
      prefs.keepRunningInBackground = false;
      await settle();
      expect(meetings.isOn, isFalse);
      expect(meetings.meetings, isEmpty);
    });
  });
}
