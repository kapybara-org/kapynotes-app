import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/sync/link_flow.dart';
import 'package:kapy_notes/ui/link/link_join.dart';
import 'package:kapy_notes/ui/link/link_parts.dart';
import 'package:kapy_notes/ui/link/link_scanner.dart';
import 'package:material_ui/material_ui.dart';

import '../support/haptics.dart';
import '../test_fonts.dart';
import 'fake_link_flows.dart';
import 'link_harness.dart';

/// The new device's linking screens, every state through a fake link.
void main() {
  setUpAll(loadTestFonts);

  late FakeJoiningLink link;
  late List<String> said;

  setUp(() {
    link = FakeJoiningLink();
    said = [];
  });

  Future<void> pumpJoin(
    WidgetTester tester, {
    required bool phone,
    bool free = false,
    Brightness brightness = Brightness.dark,
  }) => pumpLinkScreen(
    tester,
    JoinLinkScreen(
      link: link,
      onBack: () => said.add('back'),
      onFinished: (settings) => said.add('finished settings=$settings'),
      freePlan: () => free,
    ),
    platform: phone ? TargetPlatform.iOS : TargetPlatform.macOS,
    brightness: brightness,
  );

  for (final brightness in Brightness.values) {
    testWidgets('the scanner\'s "Show a code" reads clearly on the camera, '
        '${brightness.name}', (tester) async {
      fakeCamera(fakeLinkUrl);
      addTearDown(() => LinkScanner.debugCamera = null);
      await pumpJoin(tester, phone: true, brightness: brightness);
      await tester.pumpAndSettle();
      expect(
        contrastOf(tester, 'Show a code', cameraColor),
        greaterThanOrEqualTo(4.5),
      );
    });
  }

  group('a new computer', () {
    testWidgets('shows its code with one line and the time left, and '
        '"Show a code to type" swaps in the typed code', (tester) async {
      await pumpJoin(tester, phone: false);
      await tester.pumpAndSettle();
      expect(link.calls, ['show']);
      expect(link.shown, isTrue);
      expect(
        find.text(
          'On your signed-in phone, open Settings › Link a device and tap “Scan a code”.',
        ),
        findsOneWidget,
      );
      expect(find.byType(LinkCodeTile), findsOneWidget);
      expect(find.byType(LinkTimePie), findsOneWidget);
      expect(find.byKey(const ValueKey('onboarding-window')), findsOneWidget);

      await tester.tap(find.text('Show a code to type'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'On your other device, open Settings › Link a device, choose “Type a code” and enter this code.',
        ),
        findsOneWidget,
      );
      expect(find.text('K7QM 2XD9 T4RB'), findsOneWidget);
      expect(
        tester.getTopLeft(find.byType(LinkTimePie)).dy,
        greaterThan(tester.getBottomLeft(find.text('K7QM 2XD9 T4RB')).dy),
      );

      await tester.tap(find.text('Show the square code'));
      await tester.pumpAndSettle();
      expect(find.byType(LinkCodeTile), findsOneWidget);
      // The same code, not a new one.
      expect(link.calls, ['show']);
    });

    testWidgets('a code that ran out dims, and offers a new one', (
      tester,
    ) async {
      await pumpJoin(tester, phone: false);
      await tester.pumpAndSettle();
      link.value = LinkView(
        phase: LinkPhase.failed,
        failure: LinkFailure.ranOut,
        code: link.value.code,
      );
      await tester.pumpAndSettle();
      expect(find.text('This code ran out'), findsOneWidget);
      expect(
        tester.widget<LinkCodeTile>(find.byType(LinkCodeTile)).dimmed,
        isTrue,
      );
      await tester.tap(find.text('Show a new code'));
      await tester.pumpAndSettle();
      expect(link.calls, ['show', 'show']);
      expect(find.text('This code ran out'), findsNothing);
    });

    testWidgets('once read, the code fades and it waits for the phone, '
        'saying when it can\'t reach it', (tester) async {
      await pumpJoin(tester, phone: false);
      await tester.pumpAndSettle();
      final code = link.value.code;
      link.value = LinkView(
        phase: LinkPhase.claimed,
        code: code,
        peer: samsIphone,
      );
      await tester.pumpAndSettle();
      expect(find.text('Waiting for $samsIphoneShown'), findsOneWidget);
      expect(
        tester.widget<LinkCodeTile>(find.byType(LinkCodeTile)).dimmed,
        isTrue,
      );
      expect(find.textContaining('Can’t reach it yet'), findsNothing);
      link.value = LinkView(
        phase: LinkPhase.claimed,
        code: code,
        peer: samsIphone,
        unreachable: true,
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Can’t reach it yet. Is it online with Kapy Notes open?'),
        findsOneWidget,
      );
      // Still waiting: no button, and Back is the way out.
      expect(find.byKey(const ValueKey('link-failure-action')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('link-back')));
      await tester.pumpAndSettle();
      expect(link.calls.last, 'cancel');
      expect(said, ['back']);
    });
  });

  group('a new phone', () {
    testWidgets('opens on the camera; a code it reads is checked', (
      tester,
    ) async {
      fakeCamera(fakeLinkUrl);
      await pumpJoin(tester, phone: true);
      await tester.pumpAndSettle();
      expect(link.calls, isEmpty);
      expect(
        find.text(
          'On your other phone or computer, open Settings › Link a device and point this camera at the code.',
        ),
        findsOneWidget,
      );
      expect(find.text('Show a code'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('fake-scan')));
      await tester.pumpAndSettle();
      expect(link.calls, ['scanned $fakeLinkUrl']);
      expect(find.text('Checking the code'), findsOneWidget);

      link.value = const LinkView(phase: LinkPhase.claimed, peer: samsMac);
      await tester.pumpAndSettle();
      expect(find.text('Waiting for $samsMacShown'), findsOneWidget);
    });

    testWidgets('a code that isn\'t Kapy Notes\' leaves the camera looking', (
      tester,
    ) async {
      fakeCamera('https://example.com');
      await pumpJoin(tester, phone: true);
      await tester.tap(find.byKey(const ValueKey('fake-scan')));
      await tester.pumpAndSettle();
      expect(find.text('Checking the code'), findsNothing);
      expect(find.text('That isn’t a Kapy Notes code.'), findsOneWidget);
      expect(find.byType(LinkScanner), findsOneWidget);
    });

    testWidgets('a spent code keeps the camera open for a different one', (
      tester,
    ) async {
      fakeCamera(fakeLinkUrl);
      await pumpJoin(tester, phone: true);
      link.value = const LinkView(
        phase: LinkPhase.failed,
        failure: LinkFailure.ranOut,
      );
      await tester.pumpAndSettle();
      expect(
        find.text(
          'The code may have expired or both devices may be signed out.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('fake-scan')));
      await tester.pumpAndSettle();
      expect(find.text('Checking the code'), findsOneWidget);
    });

    testWidgets('"Show a code" shows the typed code before the square', (
      tester,
    ) async {
      fakeCamera(fakeLinkUrl);
      await pumpJoin(tester, phone: true);
      await tester.tap(find.text('Show a code'));
      await tester.pumpAndSettle();
      expect(link.calls, ['show']);
      expect(find.text('K7QM 2XD9 T4RB'), findsOneWidget);
      expect(
        tester.getTopLeft(find.byType(LinkTimePie)).dy,
        greaterThan(tester.getBottomLeft(find.text('K7QM 2XD9 T4RB')).dy),
      );
      expect(
        find.text(
          'On your other device, open Settings › Link a device, choose “Type a code” and enter this code.',
        ),
        findsOneWidget,
      );
      expect(find.byType(LinkCodeTile), findsNothing);
      await tester.tap(find.text('Show the square code'));
      await tester.pumpAndSettle();
      expect(find.byType(LinkCodeTile), findsOneWidget);
      expect(
        find.text(
          'On your signed-in phone, open Settings › Link a device and tap “Scan a code”.',
        ),
        findsOneWidget,
      );
      expect(link.calls, ['show']);
    });

    for (final width in [320.0, 375.0]) {
      testWidgets('at $width and 3.1x text the top actions fit beside Back', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = 3.1;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        fakeCamera(fakeLinkUrl);
        await pumpJoin(tester, phone: true);
        tester.view.physicalSize = Size(width, 667);
        await tester.pumpAndSettle();

        void check(String label, double inset) {
          final back = tester.getRect(find.byKey(const ValueKey('link-back')));
          final button = tester.getRect(find.widgetWithText(TextButton, label));
          expect(button.left, greaterThanOrEqualTo(back.right));
          expect(button.right, width - inset);
          expect(button.height, 44);
          final text = tester.renderObject<RenderParagraph>(find.text(label));
          expect(
            text.getBoxesForSelection(
              TextSelection(baseOffset: 0, extentOffset: label.length),
            ),
            hasLength(1),
          );
        }

        check('Show a code', 12);
        tester
            .widget<LinkScanner>(find.byType(LinkScanner))
            .onProblem(LinkCameraProblem.off);
        await tester.pumpAndSettle();
        check('Allow camera', 0);
      });
    }

    testWidgets('with the camera off, it asks for it and still offers a code', (
      tester,
    ) async {
      fakeCamera(fakeLinkUrl);
      await pumpJoin(tester, phone: true);
      await tester.tap(find.byKey(const ValueKey('fake-camera-off')));
      await tester.pumpAndSettle();
      expect(find.text('Allow camera'), findsOneWidget);
      expect(find.text('K7QM 2XD9 T4RB'), findsOneWidget);
      expect(find.byType(LinkCodeTile), findsNothing);
      expect(link.calls, ['show']);
    });

    testWidgets('with no camera, it opens straight to a code', (tester) async {
      fakeCamera(fakeLinkUrl);
      await pumpJoin(tester, phone: true);
      await tester.tap(find.byKey(const ValueKey('fake-no-camera')));
      await tester.pumpAndSettle();
      expect(link.calls, ['show']);
      expect(find.text('K7QM 2XD9 T4RB'), findsOneWidget);
      expect(find.byType(LinkCodeTile), findsNothing);
    });
  });

  group('progress', () {
    testWidgets('only the step in progress has words, each shows for at '
        'least 450 ms, and All set comes after the last tick', (tester) async {
      fakeCamera(fakeLinkUrl);
      await pumpJoin(tester, phone: true);
      const steps = [
        LinkStep.signingIn,
        LinkStep.unlocking,
        LinkStep.notes,
        LinkStep.settings,
      ];
      link.value = const LinkView(
        phase: LinkPhase.progressing,
        peer: samsMac,
        steps: steps,
        step: LinkStep.signingIn,
      );
      await tester.pumpAndSettle();
      expect(find.text('Linking to $samsMacShown'), findsOneWidget);
      expect(find.text('Signing in'), findsOneWidget);
      for (final other in ['Unlocking your notes', 'Bringing your notes']) {
        expect(find.text(other), findsNothing);
      }
      expect(find.byType(LinkStepMarks), findsOneWidget);

      // The link races to the end; the screen doesn't.
      link.value = const LinkView(
        phase: LinkPhase.done,
        peer: samsMac,
        steps: steps,
      );
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Signing in'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Unlocking your notes'), findsOneWidget);
      expect(find.text('All set'), findsNothing);
      await pace(tester);
      await tester.pumpAndSettle();
      expect(find.text('All set'), findsOneWidget);
      expect(find.text('Your notes are still arriving'), findsOneWidget);

      link.value = const LinkView(
        phase: LinkPhase.done,
        peer: samsMac,
        steps: steps,
        notesProgress: 1,
      );
      await tester.pumpAndSettle();
      expect(find.text('Your notes are all here'), findsOneWidget);

      await tester.tap(find.text('Continue'));
      expect(said, ['finished settings=true']);
    });

    testWidgets('a link that finishes is felt once, as success, when All '
        'set lands; the camera finding the code is silent', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final felt = listenForHaptics();
      fakeCamera(fakeLinkUrl);
      await pumpJoin(tester, phone: true);
      const steps = [LinkStep.signingIn, LinkStep.unlocking, LinkStep.notes];
      link.value = const LinkView(
        phase: LinkPhase.progressing,
        peer: samsMac,
        steps: steps,
        step: LinkStep.signingIn,
      );
      await tester.pumpAndSettle();
      expect(felt, isEmpty);
      link.value = const LinkView(
        phase: LinkPhase.done,
        peer: samsMac,
        steps: steps,
      );
      await pace(tester);
      await tester.pumpAndSettle();
      expect(find.text('All set'), findsOneWidget);
      expect(felt, [Felt.success]);
      link.value = const LinkView(
        phase: LinkPhase.done,
        peer: samsMac,
        steps: steps,
        notesProgress: 1,
      );
      await tester.pumpAndSettle();
      expect(felt, [Felt.success]);
    });

    testWidgets('without settings, three marks and Make it yours stays', (
      tester,
    ) async {
      await pumpJoin(tester, phone: false);
      link.value = const LinkView(
        phase: LinkPhase.done,
        peer: samsIphone,
        steps: [LinkStep.signingIn, LinkStep.unlocking, LinkStep.notes],
      );
      await tester.pump();
      expect(find.byKey(const ValueKey('link-step-settings')), findsNothing);
      await pace(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      expect(said, ['finished settings=false']);
    });

    testWidgets('on Free, All set says the notes stay on each device', (
      tester,
    ) async {
      await pumpJoin(tester, phone: false, free: true);
      link.value = const LinkView(
        phase: LinkPhase.done,
        peer: samsIphone,
        steps: [LinkStep.signingIn, LinkStep.unlocking],
      );
      await pace(tester);
      await tester.pumpAndSettle();
      expect(
        find.text('Your notes stay on each device on Free'),
        findsOneWidget,
      );
    });
  });

  testWidgets('a hostile name can’t flip the words around it', (tester) async {
    await pumpJoin(tester, phone: false);
    await tester.pumpAndSettle();
    link.value = const LinkView(
      phase: LinkPhase.failed,
      failure: LinkFailure.declined,
      peer: LinkPeer(name: 'Sam\u202E\u2067on dias\u0007', platform: 'Mac'),
    );
    await tester.pumpAndSettle();
    expect(find.text('\u2068Samon dias\u2069 said no'), findsOneWidget);
  });

  group('every failure says one title, one line and one action', () {
    final cases = <LinkFailure, (String, String?, String)>{
      LinkFailure.noAnswer: (
        '$samsMacShown didn’t answer',
        'Nothing was shared',
        'Try again',
      ),
      LinkFailure.declined: (
        '$samsMacShown said no',
        'Nothing was shared',
        'Try again',
      ),
      LinkFailure.notCollected: ('This link ran out', null, 'Start again'),
      LinkFailure.offline: (
        'You’re offline',
        'Connect to link this device',
        'Try again',
      ),
      LinkFailure.didntMatch: (
        'This code didn’t match',
        'Nothing was linked',
        'Start again',
      ),
      LinkFailure.twoDevices: (
        'Two devices tried this code',
        'Nothing was linked',
        'Show a new code',
      ),
      LinkFailure.lockChanged: (
        'Your notes’ lock changed on another device',
        'Nothing was linked',
        'Start again',
      ),
      LinkFailure.other: (
        'Something went wrong',
        'Nothing was shared',
        'Try again',
      ),
    };
    for (final MapEntry(key: failure, value: (title, line, action))
        in cases.entries) {
      testWidgets(failure.name, (tester) async {
        fakeCamera(fakeLinkUrl);
        await pumpJoin(tester, phone: true);
        link.value = LinkView(
          phase: LinkPhase.failed,
          failure: failure,
          peer: samsMac,
        );
        await tester.pumpAndSettle();
        expect(find.text(title), findsOneWidget);
        if (line != null) expect(find.text(line), findsOneWidget);
        expect(find.text(action), findsOneWidget);
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
        if (action == 'Show a new code') {
          expect(link.calls, ['show']);
        } else {
          // Back to the camera, which reads the next code.
          expect(find.text(title), findsNothing);
          expect(find.text('Show a code'), findsOneWidget);
        }
      });
    }
  });

  testWidgets('no word on any screen is a technical one', (tester) async {
    for (final failure in LinkFailure.values) {
      final words = joiningFailureWords(failure, samsMac);
      final approving = approvingFailureWords(failure, samsMac, scanned: true);
      for (final text in [
        words.title,
        ?words.line,
        words.action,
        approving.title,
        ?approving.line,
        approving.action,
        ?approvingFailureToast(failure),
      ]) {
        for (final banned in const [
          'passphrase',
          'token',
          'key',
          'encryption',
          'QR',
          'E2E',
        ]) {
          expect(
            text.toLowerCase().contains(banned.toLowerCase()),
            isFalse,
            reason: '$text has $banned',
          );
        }
        // Short strings carry no full stop.
        expect(text.endsWith('.'), isFalse, reason: text);
      }
    }
  });
}
