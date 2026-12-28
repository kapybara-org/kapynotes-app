import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/ui/phone_upright.dart';

/// Phones stay upright when they are turned, but for a full-screen photo or
/// video; tablets and opened foldables still turn (KAP-1049, item 6).
void main() {
  test('the decision is by the display\'s smallest side', () {
    // Phones, held either way up, and a foldable's outer display.
    expect(uprightDisplay(const Size(360, 800)), isTrue);
    expect(uprightDisplay(const Size(915, 412)), isTrue);
    expect(uprightDisplay(const Size(411, 797)), isTrue);
    expect(uprightDisplay(const Size(599, 960)), isTrue);
    // A foldable opened, either way up, and tablets.
    expect(uprightDisplay(const Size(600, 960)), isFalse);
    expect(uprightDisplay(const Size(841, 701)), isFalse);
    expect(uprightDisplay(const Size(701, 841)), isFalse);
    expect(uprightDisplay(const Size(1280, 800)), isFalse);
    expect(uprightDisplay(const Size(744, 1133)), isFalse);
  });

  test('an iPhone is upright and an iPad turns, in Info.plist', () {
    final plist = File('ios/Runner/Info.plist').readAsStringSync();
    List<String> orientations(String key) {
      final start = plist.indexOf('<key>$key</key>');
      expect(start, isNot(-1), reason: key);
      final array = plist.substring(start, plist.indexOf('</array>', start));
      return RegExp(
        r'<string>(\w+)</string>',
      ).allMatches(array).map((match) => match[1]!).toList();
    }

    expect(orientations('UISupportedInterfaceOrientations'), [
      'UIInterfaceOrientationPortrait',
    ]);
    expect(orientations('UISupportedInterfaceOrientations~ipad'), [
      'UIInterfaceOrientationPortrait',
      'UIInterfaceOrientationPortraitUpsideDown',
      'UIInterfaceOrientationLandscapeLeft',
      'UIInterfaceOrientationLandscapeRight',
    ]);
  });

  group('on Android', () {
    late List<Object?> asked;
    late PhoneUpright upright;

    setUp(() {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      asked = [];
      upright = PhoneUpright();
    });

    tearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
    });

    void listen(WidgetTester tester) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'SystemChrome.setPreferredOrientations') {
            asked.add(call.arguments);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      addTearDown(() => tester.binding.removeObserver(upright));
      addTearDown(tester.view.reset);
      addTearDown(tester.view.display.reset);
    }

    void show(WidgetTester tester, {required Size display, Size? view}) {
      tester.view.display.devicePixelRatio = 2.625;
      tester.view.devicePixelRatio = 2.625;
      tester.view.display.size = display;
      tester.view.physicalSize = view ?? display;
    }

    const upOnly = ['DeviceOrientation.portraitUp'];

    testWidgets('a foldable is upright closed and turns opened, following '
        'each at once', (tester) async {
      listen(tester);
      show(tester, display: const Size(1080, 2092));
      await upright.start();
      expect(asked, [upOnly]);

      show(tester, display: const Size(2208, 1840));
      await tester.pump();
      expect(asked, [upOnly, <String>[]]);

      show(tester, display: const Size(1840, 2208));
      await tester.pump();
      expect(asked, hasLength(2), reason: 'opened either way up, it turns');

      show(tester, display: const Size(1080, 2092));
      await tester.pump();
      expect(asked, [upOnly, <String>[], upOnly]);
    });

    testWidgets('a full-screen photo or video lets the phone turn until '
        'the last one open has closed', (tester) async {
      listen(tester);
      show(tester, display: const Size(1080, 2400));
      await upright.start();
      expect(asked, [upOnly]);

      final photo = upright.letTurn();
      await tester.pump();
      expect(asked, [upOnly, <String>[]]);
      final video = upright.letTurn();
      await tester.pump();
      expect(asked, hasLength(2));

      photo();
      photo();
      await tester.pump();
      expect(asked, hasLength(2), reason: 'the video is still open');
      show(tester, display: const Size(2400, 1080));
      await tester.pump();
      expect(asked, hasLength(2), reason: 'turned with the video open');

      video();
      await tester.pump();
      expect(asked, [upOnly, <String>[], upOnly]);
    });

    testWidgets('a tablet turns', (tester) async {
      listen(tester);
      show(tester, display: const Size(2560, 1600));
      await upright.start();
      expect(asked, [<String>[]]);
    });

    testWidgets('a phone opened on its side waits to draw until it has '
        'turned', (tester) async {
      listen(tester);
      show(
        tester,
        display: const Size(2400, 1080),
        view: const Size(2400, 1080),
      );
      var ready = false;
      final started = upright.start().then((_) => ready = true);
      await tester.pump(const Duration(milliseconds: 300));
      expect(asked, [upOnly]);
      expect(ready, isFalse);

      show(tester, display: const Size(1080, 2400));
      await tester.pump();
      await started;
      expect(ready, isTrue);
    });

    testWidgets('a phone that never turns draws after a second', (
      tester,
    ) async {
      listen(tester);
      show(tester, display: const Size(2400, 1080));
      var ready = false;
      upright.start().then((_) => ready = true);
      await tester.pump(const Duration(milliseconds: 900));
      expect(ready, isFalse);
      await tester.pump(const Duration(milliseconds: 100));
      expect(ready, isTrue);
    });

    testWidgets('a wide, low window in split screen or floating draws at '
        'once', (tester) async {
      listen(tester);
      for (final pane in const [Size(1080, 1150), Size(1600, 900)]) {
        show(tester, display: const Size(1080, 2400), view: pane);
        var ready = false;
        upright.start().then((_) => ready = true);
        await tester.pump();
        expect(ready, isTrue, reason: '$pane');
        tester.binding.removeObserver(upright);
      }
      expect(asked, [upOnly]);
    });
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.linux]) {
    testWidgets('on ${platform.name} the app asks nothing', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final asked = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          asked.add(call);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await PhoneUpright().start();
      expect(asked, isEmpty);
    });
  }

  testWidgets('on an iPhone a full-screen photo or video asks the app to let '
      'it turn, until the last one open has closed', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final asked = <Object?>[];
    const channel = MethodChannel('kapynotes/upright');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      asked.add('${call.method} ${call.arguments}');
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    final upright = PhoneUpright();
    final photo = upright.letTurn();
    final video = upright.letTurn();
    photo();
    await tester.pump();
    expect(asked, ['letTurn true']);
    video();
    await tester.pump();
    expect(asked, ['letTurn true', 'letTurn false']);
  });
}
