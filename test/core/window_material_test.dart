import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/window_material.dart';
import 'package:material_ui/material_ui.dart';

const _channel = MethodChannel('kapynotes/window_material');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> calls;
  Object? Function(MethodCall call) answer = (_) => null;

  setUp(() {
    calls = [];
    answer = (_) => null;
    WindowMaterial.debugReset();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          calls.add(call);
          return answer(call);
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
    debugDefaultTargetPlatformOverride = null;
    AppPlatform.debugTargetPlatformOverride = null;
  });

  void on(TargetPlatform platform) {
    debugDefaultTargetPlatformOverride = platform;
    AppPlatform.debugTargetPlatformOverride = platform;
  }

  test(
    'Light and Dark are the theme whatever the system, Auto is the system',
    () {
      for (final platform in Brightness.values) {
        expect(titleBarBrightness(ThemeMode.light, platform), Brightness.light);
        expect(titleBarBrightness(ThemeMode.dark, platform), Brightness.dark);
        expect(titleBarBrightness(ThemeMode.system, platform), platform);
      }
    },
  );

  for (final platform in [TargetPlatform.windows, TargetPlatform.linux]) {
    test('on ${platform.name}, each change is sent once', () async {
      on(platform);
      await WindowMaterial.setTitleBar(Brightness.dark);
      await WindowMaterial.setTitleBar(Brightness.dark);
      await WindowMaterial.setTitleBar(Brightness.light);
      expect(calls.map((c) => c.method), ['setTitleBar', 'setTitleBar']);
      expect(calls.map((c) => (c.arguments as Map)['dark']), [true, false]);
    });
  }

  test('elsewhere the title bar is left alone', () async {
    for (final platform in [
      TargetPlatform.macOS,
      TargetPlatform.iOS,
      TargetPlatform.android,
    ]) {
      on(platform);
      await WindowMaterial.setTitleBar(Brightness.dark);
    }
    expect(calls, isEmpty);
  });

  test(
    'a runner that refuses or lacks the call is asked again next time',
    () async {
      on(TargetPlatform.windows);
      answer = (_) => throw PlatformException(code: 'bad-arguments');
      await WindowMaterial.setTitleBar(Brightness.dark);
      answer = (_) => null;
      await WindowMaterial.setTitleBar(Brightness.dark);
      expect(calls, hasLength(2));

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, null);
      WindowMaterial.debugReset();
      await WindowMaterial.setTitleBar(Brightness.light);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_channel, (call) async {
            calls.add(call);
            return null;
          });
      await WindowMaterial.setTitleBar(Brightness.light);
      expect(calls, hasLength(3), reason: 'an older runner never said yes');
    },
  );

  testWidgets('TitleBarBrightness follows the theme it sits under', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

    Widget app(ThemeMode mode) => MaterialApp(
      theme: ThemeData(brightness: Brightness.light),
      darkTheme: ThemeData(brightness: Brightness.dark),
      themeMode: mode,
      builder: (context, child) =>
          TitleBarBrightness(child: child ?? const SizedBox()),
      home: const SizedBox(),
    );

    await tester.pumpWidget(app(ThemeMode.dark));
    await tester.pumpAndSettle();
    await tester.pumpWidget(app(ThemeMode.light));
    await tester.pumpAndSettle();
    await tester.pumpWidget(app(ThemeMode.system));
    await tester.pumpAndSettle();
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    await tester.pumpAndSettle();

    expect(calls.map((c) => (c.arguments as Map)['dark']), [true, false, true]);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
