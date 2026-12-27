import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/window_placement.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:screen_retriever/screen_retriever.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'window-placement-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const windowChannel = MethodChannel('window_manager');
  const screenChannel = MethodChannel(
    'dev.leanflutter.plugins/screen_retriever',
  );
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late Rect nativeBounds;
  late List<MethodCall> windowCalls;
  late Map<String, Object?> display;

  setUp(() {
    nativeBounds = const Rect.fromLTWH(100, 100, 600, 720);
    windowCalls = [];
    display = {
      'id': 'primary',
      'name': 'Primary',
      'size': {'width': 1440.0, 'height': 900.0},
      'visiblePosition': {'dx': 0.0, 'dy': 24.0},
      'visibleSize': {'width': 1440.0, 'height': 876.0},
      'scaleFactor': 1.0,
    };

    messenger.setMockMethodCallHandler(windowChannel, (call) async {
      windowCalls.add(call);
      if (call.method == 'getBounds') {
        return {
          'x': nativeBounds.left,
          'y': nativeBounds.top,
          'width': nativeBounds.width,
          'height': nativeBounds.height,
        };
      }
      if (call.method == 'setBounds') {
        final args = (call.arguments as Map).cast<String, Object?>();
        nativeBounds = Rect.fromLTWH(
          (args['x'] as num?)?.toDouble() ?? nativeBounds.left,
          (args['y'] as num?)?.toDouble() ?? nativeBounds.top,
          (args['width'] as num?)?.toDouble() ?? nativeBounds.width,
          (args['height'] as num?)?.toDouble() ?? nativeBounds.height,
        );
      }
      return true;
    });
    messenger.setMockMethodCallHandler(screenChannel, (call) async {
      return switch (call.method) {
        'getPrimaryDisplay' => display,
        'getAllDisplays' => {
          'displays': [display],
        },
        'getCursorScreenPoint' => {'dx': 720.0, 'dy': 450.0},
        _ => null,
      };
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(windowChannel, null);
    messenger.setMockMethodCallHandler(screenChannel, null);
  });

  test('a first launch opens tall and centered on the right edge', () async {
    final prefs = LayoutPrefs(_MemoryStore())..load();

    await placeInitialDesktopWindow(prefs);

    expect(nativeBounds, const Rect.fromLTWH(840, 102, 600, 720));
    expect(prefs.windowBounds, nativeBounds);
    expect(
      windowCalls.where((call) => call.method == 'setBounds').single.arguments,
      allOf(containsPair('x', 840.0), containsPair('y', 102.0)),
    );
  });

  test('a reachable saved position is restored exactly', () async {
    final prefs = LayoutPrefs(_MemoryStore())..load();
    prefs.rememberWindowBounds(const Rect.fromLTWH(118, 76, 600, 720));
    nativeBounds = const Rect.fromLTWH(400, 200, 600, 720);

    await placeInitialDesktopWindow(prefs);

    expect(nativeBounds, const Rect.fromLTWH(118, 76, 600, 720));
    expect(prefs.windowBounds, nativeBounds);
  });

  test('a position on a disconnected display returns to the right', () async {
    final prefs = LayoutPrefs(_MemoryStore())..load();
    prefs.rememberWindowBounds(const Rect.fromLTWH(2600, 80, 600, 720));

    await placeInitialDesktopWindow(prefs);

    expect(nativeBounds, const Rect.fromLTWH(840, 102, 600, 720));
    expect(prefs.windowBounds, nativeBounds);
  });

  group('on Windows', () {
    late List<MethodCall> placeCalls;
    late Object? Function(MethodCall call) placeAnswer;

    setUp(() {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      placeCalls = [];
      placeAnswer = (_) => {
        'x': 1280.0,
        'y': 180.0,
        'width': 600.0,
        'height': 720.0,
      };
      messenger.setMockMethodCallHandler(windowsPlacementChannel, (call) async {
        placeCalls.add(call);
        final answer = placeAnswer(call);
        if (answer is Exception) throw answer;
        return answer;
      });
    });

    tearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(windowsPlacementChannel, null);
    });

    test('the runner places a saved window and its answer is kept', () async {
      final prefs = LayoutPrefs(_MemoryStore())..load();
      // Saved on a 100% monitor to the right of a 150% laptop screen.
      prefs.rememberWindowBounds(const Rect.fromLTWH(3000, 180, 600, 720));

      await placeInitialDesktopWindow(prefs);

      expect(placeCalls.single.method, 'place');
      expect(placeCalls.single.arguments, {
        'x': 3000.0,
        'y': 180.0,
        'width': 600.0,
        'height': 720.0,
      });
      expect(prefs.windowBounds, const Rect.fromLTWH(1280, 180, 600, 720));
      expect(
        windowCalls.map((call) => call.method),
        isNot(contains('setBounds')),
      );
    });

    test('a first launch sends only the size', () async {
      final prefs = LayoutPrefs(_MemoryStore())..load();

      await placeInitialDesktopWindow(prefs);

      expect(placeCalls.single.arguments, {
        'width': LayoutPrefs.defaultWindowSize.width,
        'height': LayoutPrefs.defaultWindowSize.height,
      });
      expect(prefs.windowBounds, const Rect.fromLTWH(1280, 180, 600, 720));
    });

    test('a runner that cannot place falls back to the plugin', () async {
      placeAnswer = (_) => PlatformException(code: 'unavailable');
      final prefs = LayoutPrefs(_MemoryStore())..load();

      await placeInitialDesktopWindow(prefs);

      expect(nativeBounds, const Rect.fromLTWH(840, 102, 600, 720));
      expect(prefs.windowBounds, nativeBounds);
    });
  });

  group('the displays, asked for the main window', () {
    late List<MethodCall> screenCalls;

    setUp(() {
      screenCalls = [];
      MainWindowScreens.install();
      messenger.setMockMethodCallHandler(screenChannel, (call) async {
        screenCalls.add(call);
        return switch (call.method) {
          'getPrimaryDisplay' => display,
          'getAllDisplays' => {
            'displays': [display],
          },
          'getCursorScreenPoint' => {'dx': 720.0, 'dy': 450.0},
          _ => null,
        };
      });
    });

    tearDown(() {
      ScreenRetrieverPlatform.instance = MethodChannelScreenRetriever();
    });

    testWidgets('with its pixel ratio, read from the main window alone', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);

      expect(
        await workAreaHolding(const Rect.fromLTWH(100, 100, 600, 720)),
        const Rect.fromLTWH(0, 24, 1440, 876),
      );
      expect((await screenRetriever.getPrimaryDisplay()).id, 'primary');
      expect(
        await screenRetriever.getCursorScreenPoint(),
        const Offset(720, 450),
      );
      expect(screenCalls.map((call) => call.method), [
        'getAllDisplays',
        'getPrimaryDisplay',
        'getCursorScreenPoint',
      ]);
      for (final call in screenCalls) {
        expect(call.arguments, {'devicePixelRatio': 2.0});
      }
    });

    test(
      'no displays is a failure, which leaves the work area unknown',
      () async {
        messenger.setMockMethodCallHandler(screenChannel, (call) async {
          return {'displays': []};
        });

        await expectLater(screenRetriever.getAllDisplays(), throwsException);
        expect(await workAreaHolding(Rect.zero), isNull);
      },
    );
  });

  test('a partly clipped window stays exact while its top is reachable', () {
    const workArea = Rect.fromLTWH(0, 24, 1440, 876);

    expect(
      isWindowPlacementReachable(
        const Rect.fromLTWH(1360, 10, 600, 720),
        const [workArea],
      ),
      isTrue,
    );
    expect(
      isWindowPlacementReachable(
        const Rect.fromLTWH(1500, 10, 600, 720),
        const [workArea],
      ),
      isFalse,
    );
  });
}
