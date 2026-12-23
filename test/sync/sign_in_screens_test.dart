import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/auth_api.dart';
import 'package:kapy_notes/sync/sign_in/sign_in_flow.dart';
import 'package:kapy_notes/ui/account/provider_buttons.dart';
import 'package:kapy_notes/ui/account/sign_in_ways.dart';
import 'package:kapy_notes/ui/account/sync_pane.dart';
import 'package:kapy_notes/ui/onboarding/onboarding_flow.dart';
import 'package:kapy_notes/ui/settings_rows.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/ai_fakes.dart' show MemoryStore;
import '../link/fake_link_flows.dart';
import '../support/onboarding_account.dart';
import '../test_fonts.dart';
import 'fake_server.dart';
import 'fake_sign_in_flows.dart';

const _both = SignInProviders(google: true, apple: true);

Finder _byKey(String key) => find.byKey(ValueKey(key));

final _google = _byKey('continue-with-google');
final _apple = _byKey('continue-with-apple');

/// A signed-out device whose server takes [on].
Future<({Account account, FakeAuth auth, FakeSignInFlows flows})> _signedOut(
  WidgetTester tester, {
  SignInProviders on = _both,
  FakeAuth? auth,
}) async {
  final store = MemoryStore();
  final notes = NotesStore(store);
  final fakeAuth = (auth ?? FakeAuth())..providersOn = on;
  final flows = FakeSignInFlows();
  final account = signedOutAccount(
    store,
    notes,
    auth: fakeAuth,
    signInFlows: flows,
  );
  await tester.runAsync(() async {
    await notes.load();
    await account.restore();
  });
  return (account: account, auth: fakeAuth, flows: flows);
}

/// Sets Flutter's platform and the app's, as a desktop or a phone runs.
void _platform(TargetPlatform platform) {
  debugDefaultTargetPlatformOverride = platform;
  AppPlatform.debugTargetPlatformOverride = platform;
}

void _platformReset() {
  debugDefaultTargetPlatformOverride = null;
  AppPlatform.debugTargetPlatformOverride = null;
}

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  Size size = const Size(900, 900),
  Brightness brightness = Brightness.dark,
}) async {
  tester.view
    ..physicalSize = size
    ..devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: brightness == Brightness.dark
          ? KapyTheme.dark()
          : KapyTheme.light(),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadTestFonts);

  group('Settings › Account & sync, signed out', () {
    for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
      testWidgets('Continue with Google and Apple sit above the form at the '
          'same size on ${platform.name}', (tester) async {
        _platform(platform);
        final app = await _signedOut(tester);
        await _pump(tester, SyncPane(account: app.account));
        expect(_google, findsOneWidget);
        expect(_apple, findsOneWidget);
        expect(find.text('Continue with Google'), findsOneWidget);
        expect(find.text('Continue with Apple'), findsOneWidget);
        expect(tester.getSize(_google), tester.getSize(_apple));
        expect(tester.getTopLeft(_google).dx, tester.getTopLeft(_apple).dx);
        final appleFirst = platform == TargetPlatform.macOS;
        expect(
          tester.getTopLeft(_apple).dy < tester.getTopLeft(_google).dy,
          appleFirst,
        );
        expect(
          tester.getTopLeft(_byKey('sign-in-email')).dy,
          greaterThan(tester.getBottomLeft(_google).dy),
        );
        expect(find.text('or'), findsOneWidget);
        // The emailed code, the password and another device all stay.
        expect(find.text('Use a one-time code instead'), findsOneWidget);
        expect(find.text('Forgot password?'), findsOneWidget);
        _platformReset();
      });
    }

    testWidgets('hidden while the server has them off, one by one', (
      tester,
    ) async {
      _platform(TargetPlatform.linux);
      final off = await _signedOut(tester, on: SignInProviders.none);
      await _pump(tester, SyncPane(account: off.account));
      expect(_google, findsNothing);
      expect(_apple, findsNothing);
      expect(find.text('or'), findsNothing);

      final googleOnly = await _signedOut(
        tester,
        on: const SignInProviders(google: true),
      );
      await _pump(tester, SyncPane(account: googleOnly.account));
      expect(_google, findsOneWidget);
      expect(_apple, findsNothing);
      _platformReset();
    });

    testWidgets('an address with an account asks for the code, says why, '
        'and adds Google once signed in', (tester) async {
      _platform(TargetPlatform.linux);
      final app = await _signedOut(tester);
      app.auth.providerResult = AuthConfirmEmail(
        'someone@example.com',
        't' * 43,
      );
      await _pump(tester, SyncPane(account: app.account));
      await tester.tap(_google);
      await tester.pumpAndSettle();

      expect(
        find.text(
          'This email already has a Kapy Notes account. Enter the code we '
          'sent to someone@example.com to add Google to it.',
        ),
        findsOneWidget,
      );
      expect(_byKey('sign-in-code'), findsOneWidget);
      expect(_google, findsNothing);
      expect(app.auth.sentCodeTo, isNull);

      await tester.enterText(_byKey('sign-in-code'), app.auth.code);
      await tester.tap(_byKey('sign-in-continue'));
      await tester.pumpAndSettle();
      expect(app.auth.links.single.ticket, 't' * 43);
      expect(app.account.state, isNot(AccountState.signedOut));
      _platformReset();
    });

    testWidgets("Google not added after the code is said, and the session "
        'stays', (tester) async {
      _platform(TargetPlatform.linux);
      final app = await _signedOut(tester);
      app.auth
        ..providerResult = AuthConfirmEmail('someone@example.com', 't' * 43)
        ..linkAnswer = const MethodUnreachable();
      await _pump(tester, SyncPane(account: app.account));
      await tester.tap(_google);
      await tester.pumpAndSettle();
      await tester.enterText(_byKey('sign-in-code'), app.auth.code);
      await tester.tap(_byKey('sign-in-continue'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Google wasn’t added to your account. You can add it in Settings, '
          'under Sign-in and security.',
        ),
        findsOneWidget,
      );
      expect(app.account.token, isNotNull);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      _platformReset();
    });

    testWidgets('closing their page leaves the form as it was', (
      tester,
    ) async {
      _platform(TargetPlatform.linux);
      final app = await _signedOut(tester);
      app.flows.next = const SignInFlowCancelled();
      await _pump(tester, SyncPane(account: app.account));
      await tester.tap(_apple);
      await tester.pumpAndSettle();
      expect(_apple, findsOneWidget);
      expect(_byKey('sign-in-email'), findsOneWidget);
      expect(app.account.lastError, isNull);
      _platformReset();
    });
  });

  group('onboarding', () {
    Future<({Account account, FakeAuth auth, FakeSignInFlows flows})> flow(
      WidgetTester tester, {
      required bool phone,
      SignInProviders on = _both,
      bool links = true,
    }) async {
      final app = await _signedOut(tester, on: on);
      if (links) app.account.links = FakeLinkFlows();
      final store = MemoryStore();
      tester.view
        ..physicalSize = phone ? const Size(390, 844) : const Size(1100, 700)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: KapyTheme.dark(),
          home: OnboardingFlow(
            prefs: LayoutPrefs(store)..load(),
            account: app.account,
            onImport: (_) async => false,
            onFinish: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(_byKey('onboarding-sign-in'));
      await tester.pumpAndSettle();
      return app;
    }

    final cardGoogle = _byKey('sign-in-with-google');
    final cardApple = _byKey('sign-in-with-apple');
    final cardDevice = _byKey('sign-in-with-device');
    final cardEmail = _byKey('sign-in-with-email');

    testWidgets('the choice has Google and Apple beside the other ways, '
        'side by side and the same size on a computer', (tester) async {
      _platform(TargetPlatform.macOS);
      await flow(tester, phone: false);
      expect(find.text('How do you want to sign in?'), findsOneWidget);
      expect(find.text('Continue with Google'), findsOneWidget);
      expect(find.text('Continue with Apple'), findsOneWidget);
      expect(tester.getSize(cardGoogle), tester.getSize(cardApple));
      expect(tester.getTopLeft(cardGoogle).dy, tester.getTopLeft(cardApple).dy);
      expect(tester.getSize(cardDevice), tester.getSize(cardEmail));
      expect(tester.getSize(cardApple).width, tester.getSize(cardEmail).width);
      _platformReset();
    });

    testWidgets('stacked at one width on a phone', (tester) async {
      _platform(TargetPlatform.iOS);
      await flow(tester, phone: true);
      for (final card in [cardDevice, cardEmail, cardApple, cardGoogle]) {
        expect(tester.getSize(card).width, tester.getSize(cardEmail).width);
      }
      expect(tester.getSize(cardGoogle), tester.getSize(cardApple));
      _platformReset();
    });

    testWidgets('none while the server has them off', (tester) async {
      _platform(TargetPlatform.macOS);
      await flow(tester, phone: false, on: SignInProviders.none);
      expect(cardGoogle, findsNothing);
      expect(cardApple, findsNothing);
      expect(cardDevice, findsOneWidget);
      _platformReset();
    });

    testWidgets('signed in with Google from the choice, the steps go on', (
      tester,
    ) async {
      _platform(TargetPlatform.macOS);
      final app = await flow(tester, phone: false);
      await tester.tap(cardGoogle);
      await tester.pumpAndSettle();
      expect(app.account.state, isNot(AccountState.signedOut));
      expect(find.text('How do you want to sign in?'), findsNothing);
      expect(find.text('Make it yours'), findsWidgets);
      _platformReset();
    });

    testWidgets('an address with an account goes to the code, with why', (
      tester,
    ) async {
      _platform(TargetPlatform.macOS);
      final app = await _signedOut(tester);
      app.auth.providerResult = AuthConfirmEmail('someone@example.com', 't' * 43);
      final store = MemoryStore();
      tester.view
        ..physicalSize = const Size(1100, 700)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: OnboardingFlow(
            prefs: LayoutPrefs(store)..load(),
            account: app.account,
            onImport: (_) async => false,
            onFinish: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(_byKey('onboarding-sign-in'));
      await tester.pumpAndSettle();
      await tester.tap(cardApple);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'This email already has a Kapy Notes account. Enter the code we '
          'sent to someone@example.com to add Apple to it.',
        ),
        findsOneWidget,
      );
      expect(_byKey('onboarding-code'), findsOneWidget);
      await tester.enterText(_byKey('onboarding-code'), app.auth.code);
      await tester.tap(_byKey('onboarding-primary'));
      await tester.pumpAndSettle();
      expect(app.auth.links.single.ticket, 't' * 43);
      _platformReset();
    });

    testWidgets('the email form reached from the choice is the email form '
        'alone', (tester) async {
      _platform(TargetPlatform.macOS);
      await flow(tester, phone: false);
      await tester.tap(cardEmail);
      await tester.pumpAndSettle();
      expect(_byKey('onboarding-email'), findsOneWidget);
      expect(_google, findsNothing);
      expect(_apple, findsNothing);
      _platformReset();
    });
  });

  group('Sign-in and security › Ways to sign in', () {
    Future<({Account account, FakeAuth auth, FakeSignInFlows flows})> ready(
      WidgetTester tester, {
      List<SignInMethod>? methods,
    }) async {
      final app = await _signedOut(tester);
      app.auth.methods =
          methods ??
          [
            const SignInMethod(
              kind: SignInMethodKind.code,
              email: 'someone@example.com',
            ),
            const SignInMethod(
              kind: SignInMethodKind.google,
              email: 'someone@gmail.com',
              removable: true,
            ),
          ];
      await tester.runAsync(() async {
        await app.account.signIn(email: 'someone@example.com', password: 'x');
        await app.account.createPassphrase('a good passphrase');
      });
      return app;
    }

    Widget rows(Account account) => ListenableBuilder(
      listenable: account,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SettingsLabel('Ways to sign in'),
          SettingsGroup(
            children: [
              EmailCodeRow(account: account),
              for (final provider in providerWays(account))
                ProviderWayRow(account: account, provider: provider),
            ],
          ),
        ],
      ),
    );

    testWidgets('the emailed code is always there, with nothing to remove; '
        'Google linked, Apple to add', (tester) async {
      _platform(TargetPlatform.linux);
      final app = await ready(tester);
      await _pump(tester, rows(app.account));
      expect(find.text('Email code'), findsOneWidget);
      expect(find.text('someone@example.com'), findsOneWidget);
      expect(find.text('someone@gmail.com'), findsOneWidget);
      expect(_byKey('remove-google'), findsOneWidget);
      expect(_byKey('add-apple'), findsOneWidget);
      expect(_byKey('remove-apple'), findsNothing);
      expect(find.text('Remove…'), findsOneWidget);
      _platformReset();
    });

    testWidgets('Add is offered only where this device can add it', (
      tester,
    ) async {
      _platform(TargetPlatform.linux);
      final app = await ready(tester);
      app.flows.runnable = {SignInProvider.google};
      await _pump(tester, rows(app.account));
      expect(_byKey('add-apple'), findsNothing);
      expect(_byKey('remove-google'), findsOneWidget);
      _platformReset();
    });

    testWidgets('Remove asks first, and Cancel keeps it', (tester) async {
      _platform(TargetPlatform.linux);
      final app = await ready(tester);
      await _pump(tester, rows(app.account));
      await tester.tap(_byKey('remove-google'));
      await tester.pumpAndSettle();
      expect(find.text('Remove Google?'), findsOneWidget);
      expect(
        find.text(
          'You won’t sign in to Kapy Notes with Google any more. You can '
          'still sign in with a code we email you.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(app.auth.unlinks, isEmpty);

      await tester.tap(_byKey('remove-google'));
      await tester.pumpAndSettle();
      await tester.tap(_byKey('remove-google-confirm'));
      await tester.pumpAndSettle();
      expect(app.auth.unlinks, [SignInProvider.google]);
      expect(find.text('Google removed'), findsOneWidget);
      expect(_byKey('add-google'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      _platformReset();
    });

    testWidgets('the last way in is refused in plain words', (tester) async {
      _platform(TargetPlatform.linux);
      final app = await ready(
        tester,
        methods: [
          const SignInMethod(
            kind: SignInMethodKind.code,
            email: 'x@privaterelay.appleid.com',
            reachable: false,
          ),
          const SignInMethod(
            kind: SignInMethodKind.apple,
            email: 'x@privaterelay.appleid.com',
            privateEmail: true,
          ),
        ],
      );
      app.auth.unlinkAnswer = const MethodRefused(
        code: 'last-way-in',
        status: 409,
      );
      await _pump(tester, rows(app.account));
      expect(find.text('Hidden email'), findsOneWidget);
      expect(find.text('Email to this address isn’t reaching you'), findsOneWidget);
      await tester.tap(_byKey('remove-apple'));
      await tester.pumpAndSettle();
      await tester.tap(_byKey('remove-apple-confirm'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Apple can’t be removed: it’s the only way into this account that '
          'still works. Add a password first.',
        ),
        findsOneWidget,
      );
      expect(_byKey('remove-apple'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      _platformReset();
    });

    testWidgets('Add runs Google\'s sign-in and links it', (tester) async {
      _platform(TargetPlatform.linux);
      final app = await ready(
        tester,
        methods: [
          const SignInMethod(
            kind: SignInMethodKind.code,
            email: 'someone@example.com',
          ),
        ],
      );
      await _pump(tester, rows(app.account));
      app.auth.methods.add(
        const SignInMethod(
          kind: SignInMethodKind.google,
          email: 'someone@gmail.com',
          removable: true,
        ),
      );
      await tester.tap(_byKey('add-google'));
      await tester.pumpAndSettle();
      expect(app.auth.links.single.credential?.provider, SignInProvider.google);
      expect(find.text('Google added'), findsOneWidget);
      expect(_byKey('remove-google'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      _platformReset();
    });
  });

  group('the buttons themselves', () {
    for (final brightness in Brightness.values) {
      testWidgets('equal in ${brightness.name}, in their own colours', (
        tester,
      ) async {
        _platform(TargetPlatform.iOS);
        await _pump(
          tester,
          ProviderButtons(
            providers: const [SignInProvider.apple, SignInProvider.google],
            phone: true,
            onPressed: (_) {},
          ),
          brightness: brightness,
        );
        expect(tester.getSize(_apple), tester.getSize(_google));
        expect(tester.getSize(_apple).height, 50);
        final appleFill = tester
            .widget<Material>(
              find.descendant(of: _apple, matching: find.byType(Material)),
            )
            .color;
        expect(
          appleFill,
          brightness == Brightness.dark
              ? const Color(0xFFFFFFFF)
              : const Color(0xFF000000),
        );
        expect(
          find.bySemanticsLabel('Continue with Apple'),
          findsOneWidget,
        );
        _platformReset();
      });
    }
  });
}
