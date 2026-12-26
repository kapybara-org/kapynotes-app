import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/sync/device_name.dart';

void main() {
  test('a Linux computer is named by its host name, without a domain', () {
    expect(linuxDeviceName('sam-thinkpad'), 'sam-thinkpad');
    expect(linuxDeviceName(' sam-thinkpad.lan\n'), 'sam-thinkpad');
    expect(linuxDeviceName('capy-dock.example.com'), 'capy-dock');
  });

  test('placeholders name nothing', () {
    for (final name in [
      '',
      '  ',
      'localhost',
      'localhost.localdomain',
      '(none)',
    ]) {
      expect(linuxDeviceName(name), isNull, reason: name);
    }
  });

  group('what this device is called (KAP-981)', () {
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    /// Runs on [platform] with a screen of [screen] pixels at [ratio], in a
    /// window of [window] points, or the whole screen without one.
    void on(
      WidgetTester tester,
      TargetPlatform platform,
      Size screen,
      double ratio, {
      Size? window,
    }) {
      AppPlatform.debugTargetPlatformOverride = platform;
      tester.view.display.size = screen;
      tester.view.display.devicePixelRatio = ratio;
      tester.view.physicalSize = (window ?? screen / ratio) * ratio;
      addTearDown(tester.view.reset);
      addTearDown(tester.view.display.reset);
    }

    for (final (name, platform, screen, ratio, word, phoneWord) in [
      (
        'an iPhone',
        TargetPlatform.iOS,
        const Size(1179, 2556),
        3.0,
        'iPhone',
        'phone',
      ),
      (
        'an iPad mini',
        TargetPlatform.iOS,
        const Size(1488, 2266),
        2.0,
        'iPad',
        'iPad',
      ),
      (
        'an iPad on its side',
        TargetPlatform.iOS,
        const Size(2732, 2048),
        2.0,
        'iPad',
        'iPad',
      ),
      (
        'an Android phone',
        TargetPlatform.android,
        const Size(1080, 2400),
        2.625,
        'phone',
        'phone',
      ),
      (
        'an Android tablet',
        TargetPlatform.android,
        const Size(2560, 1600),
        2.0,
        'tablet',
        'tablet',
      ),
      (
        'a 600 dp wide Android tablet',
        TargetPlatform.android,
        const Size(1200, 1920),
        2.0,
        'tablet',
        'tablet',
      ),
      (
        'a 599 dp wide Android phone',
        TargetPlatform.android,
        const Size(1198, 2400),
        2.0,
        'phone',
        'phone',
      ),
      (
        'a foldable, closed, on its outer screen',
        TargetPlatform.android,
        const Size(1080, 2316),
        2.625,
        'phone',
        'phone',
      ),
      (
        'a foldable, open',
        TargetPlatform.android,
        const Size(2208, 1840),
        2.625,
        'tablet',
        'tablet',
      ),
    ]) {
      testWidgets('$name is called "$word"', (tester) async {
        on(tester, platform, screen, ratio);
        expect(thisDeviceWord, word);
        expect(thisPhoneWord, phoneWord);
        expect(onThisDevice, 'On this $word');
        expect(hasTabletScreen, word != 'iPhone' && word != 'phone');
      });
    }

    testWidgets('a tablet in split screen, its window a phone\'s width, is '
        'still a tablet', (tester) async {
      on(
        tester,
        TargetPlatform.android,
        const Size(2560, 1600),
        2.0,
        window: const Size(400, 800),
      );
      expect(thisDeviceWord, 'tablet');
      on(
        tester,
        TargetPlatform.iOS,
        const Size(2048, 2732),
        2.0,
        window: const Size(320, 1366),
      );
      expect(thisDeviceWord, 'iPad');
    });

    testWidgets('a phone in a window a tablet\'s size is still a phone', (
      tester,
    ) async {
      on(
        tester,
        TargetPlatform.android,
        const Size(1080, 2400),
        2.625,
        window: const Size(1280, 800),
      );
      expect(thisDeviceWord, 'phone');
    });

    for (final (platform, word) in [
      (TargetPlatform.macOS, 'Mac'),
      (TargetPlatform.windows, 'computer'),
      (TargetPlatform.linux, 'computer'),
    ]) {
      testWidgets('a computer on ${platform.name} is "$word" whatever its '
          'screen', (tester) async {
        on(tester, platform, const Size(2560, 1600), 2.0);
        expect(thisDeviceWord, word);
        expect(hasTabletScreen, isFalse);
      });
    }

    testWidgets('a link still names an iPad "iPhone" and a tablet "phone" '
        'when it has no name of its own, as the server has always been '
        'sent', (tester) async {
      on(tester, TargetPlatform.iOS, const Size(2048, 2732), 2.0);
      expect(thisDeviceKind, 'iPhone');
      on(tester, TargetPlatform.android, const Size(2560, 1600), 2.0);
      expect(thisDeviceKind, 'phone');
    });
  });
}
