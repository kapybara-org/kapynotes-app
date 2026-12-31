import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/auth_api.dart';
import 'package:kapy_notes/ui/account/encryption_pane.dart';
import 'package:kapy_notes/ui/account/sync_pane.dart';
import 'package:kapy_notes/ui/onboarding/onboarding_flow.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/ai_fakes.dart' show MemoryStore;
import '../support/onboarding_account.dart';
import '../test_fonts.dart';
import 'encryption_pane_test.dart' show openFromSettings, pane, unlocked;
import 'fake_server.dart';
import 'fake_sign_in_flows.dart';
import 'sync_pane_test.dart' show harness, openPasswordCodeStep, signedIn;

/// Every screen that waits for an emailed code says where else to look for it.

Finder _byKey(String key) => find.byKey(ValueKey(key));

final _line = find.text(codeInJunkLine);

/// The line is said once, under the sentence that says a code was sent, in
/// that sentence's own style.
void _expectLineUnder(WidgetTester tester, Pattern sent) {
  final sentence = find.textContaining(sent);
  expect(sentence, findsOneWidget);
  expect(_line, findsOneWidget);
  expect(
    tester.getTopLeft(_line).dy,
    greaterThanOrEqualTo(tester.getBottomLeft(sentence).dy),
  );
  expect(tester.widget<Text>(_line).style, tester.widget<Text>(sentence).style);
}

Future<({Account account, FakeAuth auth})> _signedOut(
  WidgetTester tester, {
  AuthResult? providerResult,
}) async {
  final store = MemoryStore();
  final notes = NotesStore(store);
  final auth = FakeAuth()
    ..providersOn = const SignInProviders(google: true, apple: true)
    ..providerResult = providerResult;
  final account = signedOutAccount(
    store,
    notes,
    auth: auth,
    signInFlows: FakeSignInFlows(),
  );
  await tester.runAsync(() async {
    await notes.load();
    await account.restore();
  });
  return (account: account, auth: auth);
}

void _platform(TargetPlatform platform) {
  debugDefaultTargetPlatformOverride = platform;
  AppPlatform.debugTargetPlatformOverride = platform;
  addTearDown(() {
    debugDefaultTargetPlatformOverride = null;
    AppPlatform.debugTargetPlatformOverride = null;
  });
}

void _view(WidgetTester tester, Size size) {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _press(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Ends the "code sent" toast and whatever else is waiting on a timer.
Future<void> _settle(WidgetTester tester) async {
  Toast.debugTimeUp();
  await tester.pump(const Duration(seconds: 10));
  await tester.pumpAndSettle();
}

Future<void> _pumpPanel(WidgetTester tester, Account account) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: KapyTheme.dark(),
      home: Scaffold(
        body: SingleChildScrollView(child: SyncPane(account: account)),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _askFor(WidgetTester tester, String way) async {
  await _press(tester, _byKey(way));
  await tester.enterText(_byKey('sign-in-email'), 'someone@example.com');
  expect(_line, findsNothing);
  await _press(tester, _byKey('sign-in-continue'));
}

void main() {
  setUpAll(loadTestFonts);

  for (final phone in [false, true]) {
    final on = phone ? 'a phone' : 'a computer';

    for (final (name, way, sent) in [
      ('sign-in', 'sign-in-use-code', 'Enter the 6-digit code sent to'),
      ('a password reset', 'sign-in-forgot', 'choose a new password'),
    ]) {
      testWidgets('$name on $on, once the code is sent', (tester) async {
        _platform(phone ? TargetPlatform.iOS : TargetPlatform.linux);
        _view(tester, phone ? const Size(400, 800) : const Size(900, 900));
        final app = await _signedOut(tester);
        await _pumpPanel(tester, app.account);
        expect(_line, findsNothing);
        if (phone) await _press(tester, _byKey('sign-in-with-email'));
        await _askFor(tester, way);
        _expectLineUnder(tester, sent);
        await _settle(tester);
      });
    }

    testWidgets('adding Google to an account on $on', (tester) async {
      _platform(phone ? TargetPlatform.android : TargetPlatform.linux);
      _view(tester, phone ? const Size(400, 800) : const Size(900, 900));
      final app = await _signedOut(
        tester,
        providerResult: AuthConfirmEmail('someone@example.com', 't' * 43),
      );
      await _pumpPanel(tester, app.account);
      expect(_line, findsNothing);
      await _press(tester, _byKey('continue-with-google'));
      _expectLineUnder(tester, 'to add Google to it');
      await _settle(tester);
    });
  }

  testWidgets('setting a password, once the code is sent', (tester) async {
    final account = await signedIn(tester, FakeAuth());
    await tester.pumpWidget(harness(account));
    await tester.pumpAndSettle();
    expect(_line, findsNothing);
    await openPasswordCodeStep(tester);
    _expectLineUnder(tester, 'We sent a 6-digit code to');
    await _settle(tester);
  });

  testWidgets('changing how notes are locked, once the code is sent', (
    tester,
  ) async {
    final account = await unlocked(tester, FakeServer());
    await tester.pumpWidget(pane(account));
    await tester.pumpAndSettle();
    await openFromSettings(tester, 'change-passphrase');
    expect(_line, findsNothing);
    await _press(tester, _byKey('key-change-continue'));
    _expectLineUnder(tester, 'We sent a 6-digit code to');
    await _settle(tester);
  });

  group('above a small phone’s keyboard', () {
    const keyboard = 253.0;
    const height = 568.0;

    /// The field is whole above the keyboard, and can be tapped.
    void expectInReach(WidgetTester tester, Finder field) {
      expect(
        tester.getRect(field).bottom,
        lessThanOrEqualTo(height - keyboard),
      );
      expect(field.hitTestable(), findsOneWidget);
    }

    testWidgets('the first run’s code field stays in view', (tester) async {
      _platform(TargetPlatform.iOS);
      _view(tester, const Size(320, height));
      tester.platformDispatcher.textScaleFactorTestValue = 1.2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final app = await _signedOut(tester);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: OnboardingFlow(
            prefs: LayoutPrefs(MemoryStore())..load(),
            account: app.account,
            onImport: (_) async => false,
            onFinish: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await _press(tester, _byKey('onboarding-sign-in'));
      await _press(tester, _byKey('sign-in-with-email'));
      await _press(tester, _byKey('sign-in-use-code'));
      await tester.enterText(_byKey('sign-in-email'), 'someone@example.com');
      // Up since the address was typed, and it stays up.
      tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();
      await _press(tester, _byKey('sign-in-continue'));
      await _settle(tester);
      expectInReach(tester, _byKey('sign-in-code'));
    });

    testWidgets('the key change’s code field comes into view when typed in', (
      tester,
    ) async {
      _platform(TargetPlatform.iOS);
      _view(tester, const Size(320, height));
      final account = await unlocked(tester, FakeServer());
      await tester.pumpWidget(pane(account));
      await tester.pumpAndSettle();
      await openFromSettings(tester, 'change-passphrase');
      await _press(tester, _byKey('key-change-continue'));
      tester.view.viewInsets = const FakeViewPadding(bottom: keyboard);
      await tester.pumpAndSettle();
      await _settle(tester);
      await tester.enterText(_byKey('key-change-code'), '1');
      await tester.pumpAndSettle();
      expectInReach(tester, _byKey('key-change-code'));
    });
  });
}
