// Link a device on a real phone, through the real screens with a faked link
// (test/link/fake_link_flows.dart), for a reviewer to look at: a new phone
// signing in with another device, a signed-in phone approving one, and a
// failure. The camera is the device's own where it has none (a simulator, or
// CI's emulator), and a dark field otherwise, so the scanner draws too. The
// device unlock before Link answers as each test says, since a simulator's
// own may never answer; the page is checked to use the system's unlock with
// Link a device's reason, and Face ID and fingerprint are checked on a real
// phone. On Android the code's window is checked for FLAG_SECURE.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/phone_link_test.dart -d <device> \
//     --dart-define=KAPYNOTES_SYNC=false
//
// Open Settings is left alone: it leaves the app.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:kapy_notes/core/screen_capture.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/sync/link_flow.dart';
import 'package:kapy_notes/ui/hidden_notes_gate.dart';
import 'package:kapy_notes/ui/link/link_approve.dart';
import 'package:kapy_notes/ui/link/link_join.dart';
import 'package:kapy_notes/ui/link/link_parts.dart';
import 'package:kapy_notes/ui/link/link_scanner.dart';
import 'package:kapy_notes/ui/onboarding/onboarding_flow.dart';
import 'package:material_ui/material_ui.dart';

import '../test/ai/ai_fakes.dart' show MemoryStore;
import '../test/link/fake_link_flows.dart';
import '../test/support/onboarding_account.dart';
import '../test/sync/encryption_pane_test.dart' show unlocked;
import '../test/sync/fake_server.dart';
import 'offline_binding.dart';
import 'screenshot.dart';

void main() {
  offlineBinding();

  tearDown(() => LinkScanner.debugCamera = null);

  testWidgets(
    'the displayed square reads from a turned, tilted and padded camera frame',
    (tester) async {
      final code = fakeLinkCode();
      final boundary = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Center(
            child: RepaintBoundary(
              key: boundary,
              child: ColoredBox(
                color: Colors.black,
                child: SizedBox.square(
                  dimension: 320,
                  child: Center(
                    child: RotatedBox(
                      quarterTurns: 1,
                      child: Transform(
                        alignment: Alignment.center,
                        transform: Matrix4.identity()
                          ..setEntry(3, 2, 0.001)
                          ..rotateY(0.7),
                        child: LinkCodeTile(code: code, size: 232),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final box =
          boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final image = await box.toImage(pixelRatio: 2);
        final bytes = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        final width = image.width;
        final height = image.height;
        image.dispose();
        final stride = width + 32;
        final luma = Uint8List(stride * height);
        for (var y = 0; y < height; y++) {
          for (var x = 0; x < width; x++) {
            luma[y * stride + x] = bytes.getUint8((y * width + x) * 4);
          }
        }
        final frame = (
          bytes: luma,
          rowBytes: stride,
          width: width,
          height: height,
        );
        expect(await readSquareCode(frame), code.url);
        for (var i = 0; i < luma.length; i++) {
          luma[i] = 255 - luma[i];
        }
        expect(await readSquareCode(frame), code.url);
        luma.fillRange(0, luma.length, 0);
        expect(await readSquareCode(frame), isNull);
      });
    },
  );

  void darkField() =>
      LinkScanner.debugCamera = (_, _) =>
          const ColoredBox(color: Color(0xFF262626));

  Future<void> show(
    WidgetTester tester,
    Widget child,
    Brightness brightness,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: brightness == Brightness.dark
            ? KapyTheme.dark()
            : KapyTheme.light(),
        home: Builder(
          builder: (context) => ColoredBox(
            color: context.palette.sidebarBackground,
            child: child,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  /// Pumps until [found] finds something: the device answers in its own time.
  Future<void> waitFor(WidgetTester tester, Finder found) async {
    for (var i = 0; i < 100 && found.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(found, findsWidgets);
  }

  /// Steps of 450 ms each, and All set after them.
  Future<void> pace(WidgetTester tester, [int times = 12]) async {
    for (var i = 0; i < times; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
  }

  /// Whether the window is FLAG_SECURE now: Android only.
  Future<bool?> secure() => ScreenCapture.channel.invokeMethod<bool>('secure');

  /// A simulator has no camera and CI's emulator none either; a device that
  /// has one would ask for it, so its own camera is left out.
  Future<bool> noCamera(WidgetTester tester) async {
    final none = await tester.runAsync(() async {
      try {
        return (await availableCameras()).isEmpty;
      } on PlatformException {
        // CI's emulator fails to start its camera service, having none.
        return true;
      }
    });
    return none ?? true;
  }

  const steps = [LinkStep.signingIn, LinkStep.unlocking, LinkStep.notes];

  for (final brightness in Brightness.values) {
    final look = brightness.name;

    testWidgets(
      'new phone, $look: the sign-in page, the scanner, a code, the typed '
      'code, waiting, progress and All set',
      (tester) async {
        darkField();
        final store = MemoryStore();
        final account = signedOutAccount(store, NotesStore(store));
        await tester.runAsync(account.restore);
        final flows = FakeLinkFlows();
        account.links = flows;
        await show(
          tester,
          OnboardingFlow(
            prefs: LayoutPrefs(store)..load(),
            account: account,
            onImport: (_) async => false,
            onFinish: () {},
          ),
          brightness,
        );

        await tap(tester, find.byKey(const ValueKey('onboarding-sign-in')));
        expect(find.text('Your notes, everywhere'), findsOneWidget);
        expect(find.byKey(const ValueKey('sign-in-email')), findsOneWidget);
        expect(find.text('Sign in with another device'), findsOneWidget);
        await screenshot('link-sign-in-$look');

        await tap(tester, find.byKey(const ValueKey('sign-in-with-device')));
        expect(find.byKey(const ValueKey('link-show-code')), findsOneWidget);
        await screenshot('link-scanner-$look');

        await tap(tester, find.byKey(const ValueKey('link-show-code')));
        final code = flows.join.value.code!;
        expect(find.text(code.typed), findsOneWidget);
        expect(find.byType(LinkTimePie), findsOneWidget);
        expect(find.byType(LinkCodeTile), findsNothing);
        if (Platform.isAndroid) expect(await secure(), isTrue);
        await screenshot('link-typed-code-$look');
        await tap(tester, find.text('Show the square code'));
        expect(find.byType(LinkCodeTile), findsOneWidget);
        expect(find.byType(LinkTimePie), findsOneWidget);
        if (Platform.isAndroid) expect(await secure(), isTrue);
        await screenshot('link-code-$look');

        flows.join.value = LinkView(
          phase: LinkPhase.claimed,
          peer: samsMac,
          code: code,
        );
        await tester.pumpAndSettle();
        expect(find.text('Waiting for $samsMacShown'), findsOneWidget);
        await screenshot('link-waiting-$look');

        flows.join.value = const LinkView(
          phase: LinkPhase.progressing,
          peer: samsMac,
          steps: steps,
          step: LinkStep.unlocking,
        );
        await pace(tester);
        expect(find.text('Linking to $samsMacShown'), findsOneWidget);
        expect(find.text('Unlocking your notes'), findsOneWidget);
        await screenshot('link-progress-$look');

        flows.join.value = const LinkView(
          phase: LinkPhase.done,
          peer: samsMac,
          steps: steps,
        );
        await pace(tester, 16);
        await tester.pumpAndSettle();
        expect(find.text('All set'), findsOneWidget);
        if (Platform.isAndroid) expect(await secure(), isFalse);
        await screenshot('link-all-set-$look');

        await tap(tester, find.byKey(const ValueKey('link-continue')));
        expect(find.text('Make it yours'), findsOneWidget);
      },
    );

    testWidgets('signed-in phone, $look: the scanner, a typed code, the '
        'prompt, the device unlock, Sent and Done', (tester) async {
      darkField();
      final account = await unlocked(tester, FakeServer());
      addTearDown(account.dispose);
      final flows = FakeLinkFlows();
      account.links = flows;
      // Dark: a phone with no lock set links on the prompt alone. Light: the
      // unlock fails once, then the person unlocks.
      final dark = brightness == Brightness.dark;
      final unlock = FakeUnlock(
        dark
            ? DeviceAuthenticationResult.unavailable
            : DeviceAuthenticationResult.failed,
      );
      await show(
        tester,
        Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => openLinkOnPhone(
                context,
                account: account,
                onUnlock: () {},
                authenticator: unlock,
              ),
              child: const Text('Open Link a device'),
            ),
          ),
        ),
        brightness,
      );
      await tap(tester, find.text('Open Link a device'));
      expect(find.byType(LinkCodeTile), findsOneWidget);
      if (Platform.isAndroid) expect(await secure(), isTrue);
      await screenshot('link-approve-square-$look');
      await tap(tester, find.text('Scan a code'));
      expect(
        find.text('Point your camera at the code on your new device'),
        findsOneWidget,
      );
      await screenshot('link-approve-scanner-$look');

      await tap(tester, find.text('Type a code'));
      expect(find.text('Type the code your new device shows'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('link-code-field')),
        'k7qm2xd9t4rb',
      );
      await tester.pumpAndSettle();
      await screenshot('link-approve-typed-$look');
      await tap(tester, find.text('Link'));
      final link = flows.approval;
      expect(link.calls, ['offer', 'cancel', 'cancel', 'typed K7QM 2XD9 T4RB']);

      link.value = const LinkView(
        phase: LinkPhase.asking,
        peer: samsMac,
        via: LinkVia.typed,
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Link the device whose code you typed?'),
        findsOneWidget,
      );
      expect(
        find.text('Says it’s $samsMacShown · \u2068Mac\u2069'),
        findsOneWidget,
      );
      expect(
        find.text(
          'It will be able to read all your notes. Only link it if it’s with '
          'you right now',
        ),
        findsOneWidget,
      );
      expect(find.text('Don’t link'), findsOneWidget);
      await screenshot('link-prompt-$look');

      await tap(tester, find.byKey(const ValueKey('link-approve')));
      expect(unlock.asked, 1);
      if (!dark) {
        // Nothing is approved, and the prompt stays to try again.
        expect(link.calls.where((call) => call.startsWith('approve')), isEmpty);
        expect(
          find.text('Link the device whose code you typed?'),
          findsOneWidget,
        );
        await screenshot('link-prompt-unlock-failed-$look');
        unlock.answer = DeviceAuthenticationResult.authenticated;
        await tap(tester, find.byKey(const ValueKey('link-approve')));
        expect(unlock.asked, 2);
      }
      expect(link.calls.last, 'approve copySettings=true');

      link.value = const LinkView(phase: LinkPhase.done, peer: samsMac);
      await tester.pumpAndSettle();
      expect(find.text('Sent. Finish on $samsMacShown'), findsOneWidget);
      await screenshot('link-sent-$look');
      await tap(tester, find.text('Done'));
      expect(find.text('Open Link a device'), findsOneWidget);
    });

    testWidgets('new phone, $look: a no says so, with one way on', (
      tester,
    ) async {
      darkField();
      final link = FakeJoiningLink();
      await show(
        tester,
        JoinLinkScreen(link: link, onBack: () {}, onFinished: (_) {}),
        brightness,
      );
      link.value = const LinkView(
        phase: LinkPhase.failed,
        failure: LinkFailure.declined,
        peer: samsMac,
      );
      await tester.pumpAndSettle();
      expect(find.text('$samsMacShown said no'), findsOneWidget);
      expect(find.text('Nothing was shared'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      await screenshot('link-declined-$look');
    });
  }

  testWidgets('new phone with its camera off: the way to Settings, and Show '
      'a code', (tester) async {
    LinkScanner.debugCamera = (_, onProblem) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => onProblem(LinkCameraProblem.off),
      );
      return const SizedBox.shrink();
    };
    final link = FakeJoiningLink();
    await show(
      tester,
      JoinLinkScreen(link: link, onBack: () {}, onFinished: (_) {}),
      Brightness.light,
    );
    expect(find.text('Allow camera'), findsOneWidget);
    expect(find.text(link.value.code!.typed), findsOneWidget);
    await screenshot('link-camera-off-light');
    await tap(tester, find.text('Show the square code'));
    expect(find.byType(LinkCodeTile), findsOneWidget);
  });

  testWidgets('with no camera, a new phone shows its code and a signed-in '
      'one asks for the typed code', (tester) async {
    if (!await noCamera(tester)) {
      markTestSkipped('This device has a camera, which would ask for itself.');
      return;
    }
    final join = FakeJoiningLink();
    await show(
      tester,
      JoinLinkScreen(link: join, onBack: () {}, onFinished: (_) {}),
      Brightness.dark,
    );
    await waitFor(tester, find.text('Show the square code'));
    expect(find.text(join.value.code!.typed), findsOneWidget);
    await screenshot('link-no-camera-new-phone');

    final account = await unlocked(tester, FakeServer());
    addTearDown(account.dispose);
    account.links = FakeLinkFlows();
    await show(
      tester,
      Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () =>
                openLinkOnPhone(context, account: account, onUnlock: () {}),
            child: const Text('Open Link a device'),
          ),
        ),
      ),
      Brightness.dark,
    );
    await tap(tester, find.text('Open Link a device'));
    expect(find.byType(LinkCodeTile), findsOneWidget);
    await tap(tester, find.text('Scan a code'));
    await waitFor(tester, find.text('Type the code your new device shows'));
    await screenshot('link-no-camera-signed-in');

    // Left to itself, the page asks the system's own unlock, for Link a
    // device. Only whether the phone offers one is asked here, never the
    // prompt itself.
    final page = tester.widget<LinkScanPage>(find.byType(LinkScanPage));
    expect(page.authenticator, isA<LocalDeviceAuthenticator>());
    expect(
      (page.authenticator as LocalDeviceAuthenticator).reason,
      'Link a device',
    );
    final offered = await tester.runAsync(
      () => LocalAuthentication().isDeviceSupported().timeout(
        const Duration(seconds: 10),
        onTimeout: () => false,
      ),
    );
    debugPrint('The phone offers a device unlock: $offered');
  });
}
