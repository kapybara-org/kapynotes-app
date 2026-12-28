import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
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

    testWidgets('closing their page leaves the form as it was', (tester) async {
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
      Size? size,
      AuthResult? providerResult,
      FakeAuth? auth,
    }) async {
      final app = await _signedOut(tester, on: on, auth: auth);
      app.auth.providerResult = providerResult;
      if (links) app.account.links = FakeLinkFlows();
      final store = MemoryStore();
      tester.view
        ..physicalSize =
            size ?? (phone ? const Size(390, 844) : const Size(1100, 700))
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
      // At the accessibility sizes the buttons scroll with the words.
      await tester.ensureVisible(_byKey('onboarding-sign-in'));
      await tester.pumpAndSettle();
      await tester.tap(_byKey('onboarding-sign-in'));
      await tester.pumpAndSettle();
      return app;
    }

    final device = _byKey('sign-in-with-device');
    final email = _byKey('sign-in-with-email');

    testWidgets('on a computer, Apple and Google above the email form, as '
        'in Settings', (tester) async {
      _platform(TargetPlatform.macOS);
      await flow(tester, phone: false);
      expect(find.text('Your notes, everywhere'), findsOneWidget);
      expect(tester.getSize(_google), tester.getSize(_apple));
      expect(
        tester.getTopLeft(_apple).dy,
        lessThan(tester.getTopLeft(_google).dy),
      );
      expect(
        tester.getTopLeft(_byKey('sign-in-email')).dy,
        greaterThan(tester.getBottomLeft(_google).dy),
      );
      expect(device, findsOneWidget);
      expect(find.text('Use a one-time code instead'), findsOneWidget);
      expect(find.text('Forgot password?'), findsOneWidget);
      _platformReset();
    });

    for (final (platform, first) in [
      (TargetPlatform.iOS, _apple),
      (TargetPlatform.android, _google),
    ]) {
      testWidgets('on ${platform.name}, three full-width ways in, '
          '${first == _apple ? 'Apple' : 'Google'} first, then email, then '
          'another device', (tester) async {
        _platform(platform);
        await flow(tester, phone: true);
        final second = first == _apple ? _google : _apple;
        final width = tester.getSize(email).width;
        for (final way in [_apple, _google, email]) {
          expect(tester.getSize(way), tester.getSize(email));
        }
        expect(width, greaterThan(340));
        expect(
          tester.getTopLeft(first).dy,
          lessThan(tester.getTopLeft(second).dy),
        );
        expect(
          tester.getTopLeft(second).dy,
          lessThan(tester.getTopLeft(email).dy),
        );
        expect(
          tester.getTopLeft(device).dy,
          greaterThan(tester.getBottomLeft(email).dy),
        );
        // The marks and the words line up from one button to the next.
        Rect markOf(Finder way) => tester.getRect(
          find.descendant(of: way, matching: find.byType(OverflowBox)),
        );
        expect(markOf(_apple).center.dx, markOf(_google).center.dx);
        expect(markOf(_google).center.dx, markOf(email).center.dx);
        expect(
          tester.getCenter(find.text('Continue with Apple')).dx,
          tester.getCenter(find.text('Continue with email')).dx,
        );
        expect(
          find.text('New here? The same buttons make your account.'),
          findsOneWidget,
        );
        // Nothing to type yet, so no keyboard.
        expect(_byKey('sign-in-email'), findsNothing);
        expect(tester.testTextInput.isVisible, isFalse);
        _platformReset();
      });
    }

    for (final phone in [true, false]) {
      testWidgets("Apple's proportions on ${phone ? 'a phone' : 'a computer'}: "
          "the button 233% of its title${phone ? ', with 48 to press' : ''}", (
        tester,
      ) async {
        _platform(phone ? TargetPlatform.iOS : TargetPlatform.macOS);
        final app = await flow(tester, phone: phone);
        final height = phone ? 44.0 : 33.0;
        for (final way in [_apple, _google, if (phone) email]) {
          final face = find.descendant(
            of: way,
            matching: find.byType(Material),
          );
          expect(tester.getSize(face.first).height, height);
          if (phone) expect(tester.getSize(way).height, 48);
        }
        final title = tester.widget<Text>(find.text('Continue with Apple'));
        // Apple's rule: the height is 233% of the title, to the nearest
        // point, which makes the title 43% of it.
        expect((title.style!.fontSize! * 2.33).round(), height);
        if (phone) {
          // The edge of the touch area, outside the button, still presses it.
          final rect = tester.getRect(_google);
          await tester.tapAt(Offset(rect.center.dx, rect.top + 1));
          await tester.pumpAndSettle();
          expect(app.flows.runs, [SignInProvider.google]);
        }
        _platformReset();
      });
    }

    testWidgets('a small phone shows all three ways and another device '
        'without scrolling', (tester) async {
      _platform(TargetPlatform.iOS);
      await flow(tester, phone: true, size: const Size(375, 667));
      for (final way in [_apple, _google, email, device]) {
        expect(tester.getBottomLeft(way).dy, lessThanOrEqualTo(667));
      }
      _platformReset();
    });

    for (final scale in const [2.0, 3.1]) {
      testWidgets('at ${scale}x text the ways in hold their words and scroll '
          'into view', (tester) async {
        _platform(TargetPlatform.iOS);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await flow(tester, phone: true, size: const Size(375, 667));
        expect(tester.takeException(), isNull);
        await tester.ensureVisible(_apple);
        await tester.pumpAndSettle();
        expect(tester.getBottomLeft(_apple).dy, lessThanOrEqualTo(667));
        await tester.ensureVisible(device);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(device);
        await tester.pumpAndSettle();
        _platformReset();
      });
    }

    testWidgets('Continue with email opens the password, the code one tap '
        'away, and Back returns to the ways in', (tester) async {
      _platform(TargetPlatform.iOS);
      final app = await flow(tester, phone: true);
      await tester.tap(email);
      await tester.pumpAndSettle();
      expect(_byKey('sign-in-email'), findsOneWidget);
      expect(_byKey('sign-in-password'), findsOneWidget);
      expect(_apple, findsNothing);
      // Chosen, it needs typing: the keyboard comes up.
      expect(tester.testTextInput.isVisible, isTrue);
      // The code first, then Forgot password, then the way back to Apple,
      // Google and another device, which waits there and not here.
      expect(device, findsNothing);
      final rows = [
        _byKey('sign-in-use-code'),
        _byKey('sign-in-forgot'),
        _byKey('sign-in-other-ways'),
      ];
      for (var i = 1; i < rows.length; i++) {
        expect(
          tester.getTopLeft(rows[i - 1]).dy,
          lessThan(tester.getTopLeft(rows[i]).dy),
        );
      }
      await tester.tap(_byKey('sign-in-other-ways'));
      await tester.pumpAndSettle();
      expect(_apple, findsOneWidget);
      expect(device, findsOneWidget);
      await tester.tap(email);
      await tester.pumpAndSettle();
      await tester.tap(_byKey('sign-in-use-code'));
      await tester.pumpAndSettle();
      expect(find.text('Email me a code'), findsOneWidget);
      expect(_byKey('sign-in-password'), findsNothing);
      await tester.enterText(_byKey('sign-in-email'), 'someone@example.com');
      await tester.tap(_byKey('sign-in-continue'));
      await tester.pumpAndSettle();
      expect(app.auth.sentCodeTo, 'someone@example.com');
      expect(_byKey('sign-in-code'), findsOneWidget);
      // Back walks back one step at a time, then to the ways in.
      await tester.tap(_byKey('link-back'));
      await tester.pumpAndSettle();
      expect(find.text('Email me a code'), findsOneWidget);
      await tester.tap(_byKey('link-back'));
      await tester.pumpAndSettle();
      expect(_byKey('sign-in-password'), findsOneWidget);
      await tester.tap(_byKey('link-back'));
      await tester.pumpAndSettle();
      expect(_apple, findsOneWidget);
      await tester.tap(_byKey('link-back'));
      await tester.pumpAndSettle();
      expect(find.text('Get started'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      _platformReset();
    });

    testWidgets('only the email form where the server has them off', (
      tester,
    ) async {
      _platform(TargetPlatform.iOS);
      await flow(tester, phone: true, on: SignInProviders.none);
      expect(_google, findsNothing);
      expect(_apple, findsNothing);
      expect(email, findsNothing);
      expect(_byKey('sign-in-password'), findsOneWidget);
      expect(device, findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);
      _platformReset();
    });

    for (final phone in [true, false]) {
      testWidgets('signed in with Google from the sign-in page, the steps go '
          'on (${phone ? 'phone' : 'computer'})', (tester) async {
        _platform(phone ? TargetPlatform.iOS : TargetPlatform.macOS);
        final app = await flow(tester, phone: phone);
        await tester.tap(_google);
        await tester.pumpAndSettle();
        expect(app.account.state, AccountState.needsPassphrase);
        expect(_google, findsNothing);
        // Settings' own passphrase step, with Later where Back was.
        expect(_byKey('passphrase-setup'), findsOneWidget);
        expect(_byKey('link-back'), findsNothing);
        await tester.tap(_byKey('sign-in-later'));
        await tester.pumpAndSettle();
        expect(find.text('Make it yours'), findsWidgets);
        _platformReset();
      });
    }

    testWidgets('a new account chooses its name and passphrase and saves its '
        'recovery key straight after signing in, then the steps go on', (
      tester,
    ) async {
      _platform(TargetPlatform.iOS);
      final app = await flow(tester, phone: true, auth: FakeAuth(name: ''));
      await tester.tap(_apple);
      await tester.pumpAndSettle();
      expect(find.text('What should people call you?'), findsOneWidget);
      expect(_byKey('sign-in-later'), findsOneWidget);
      await tester.enterText(_byKey('profile-name'), 'Maya');
      await tester.pump();
      await tester.tap(_byKey('save-profile'));
      await tester.pumpAndSettle();
      expect(_byKey('passphrase-setup'), findsOneWidget);
      // Argon2id runs in a real isolate, which the fake clock can't advance.
      await tester.runAsync(() async {
        await tester.tap(_byKey('confirm-passphrase-saved'));
        await Future<void>.delayed(const Duration(seconds: 2));
      });
      await tester.pumpAndSettle();
      expect(find.text('Save your recovery key'), findsOneWidget);
      await tester.tap(find.text("I've saved my recovery key"));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(app.account.state, AccountState.ready);
      expect(find.text('Make it yours'), findsWidgets);
      expect(_byKey('sign-in-later'), findsNothing);
      _platformReset();
    }, timeout: const Timeout(Duration(minutes: 2)));

    testWidgets('left for later, the last step says nothing about syncing', (
      tester,
    ) async {
      _platform(TargetPlatform.macOS);
      final app = await flow(tester, phone: false);
      await tester.tap(_google);
      await tester.pumpAndSettle();
      // Esc on the setup step leaves it for later too.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text('Make it yours'), findsWidgets);
      expect(app.account.state, AccountState.needsPassphrase);
      for (
        var i = 0;
        i < 8 && find.text('Start writing').evaluate().isEmpty;
        i++
      ) {
        final quiet = _byKey('onboarding-not-now');
        final notNow = find.text('Not now');
        await tester.tap(
          quiet.evaluate().isNotEmpty
              ? quiet
              : notNow.evaluate().isNotEmpty
              ? notNow
              : _byKey('onboarding-primary'),
        );
        await tester.pumpAndSettle();
      }
      expect(find.text('You’re all set'), findsOneWidget);
      expect(find.textContaining('sync'), findsNothing);
      expect(find.textContaining('on their way'), findsNothing);
      _platformReset();
    });

    testWidgets('an address with an account goes to the code, with why', (
      tester,
    ) async {
      _platform(TargetPlatform.iOS);
      final app = await flow(
        tester,
        phone: true,
        providerResult: AuthConfirmEmail('someone@example.com', 't' * 43),
      );
      await tester.tap(_apple);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'This email already has a Kapy Notes account. Enter the code we '
          'sent to someone@example.com to add Apple to it.',
        ),
        findsOneWidget,
      );
      await tester.enterText(_byKey('sign-in-code'), app.auth.code);
      await tester.tap(_byKey('sign-in-continue'));
      await tester.pumpAndSettle();
      expect(app.auth.links.single.ticket, 't' * 43);
      expect(_byKey('passphrase-setup'), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      _platformReset();
    });
  });

  for (final firstRun in [false, true]) {
    testWidgets(
      'a locked account ${firstRun ? 'straight after a first-run '
                'sign-in leaves Delete account to Settings' : 'keeps Delete account '
                'in Settings'}',
      (tester) async {
        _platform(TargetPlatform.iOS);
        final server = FakeServer();
        final store = MemoryStore();
        final notes = NotesStore(store);
        final account = signedOutAccount(store, notes, server: server);
        await tester.runAsync(() async {
          final elsewhere = MemoryStore();
          final otherNotes = NotesStore(elsewhere);
          final other = signedOutAccount(elsewhere, otherNotes, server: server);
          await otherNotes.load();
          await other.restore();
          await other.signIn(email: 'someone@example.com', password: 'x');
          await other.createPassphrase('a good passphrase');
          await notes.load();
          await account.restore();
          await account.signIn(email: 'someone@example.com', password: 'x');
        });
        expect(account.state, AccountState.locked);
        await _pump(tester, SyncPane(account: account, firstRun: firstRun));
        expect(_byKey('unlock-sign-out'), findsOneWidget);
        expect(
          _byKey('delete-account'),
          firstRun ? findsNothing : findsOneWidget,
        );
        _platformReset();
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }

  group('waiting, closing and failing', () {
    Future<({Account account, FakeAuth auth, FakeSignInFlows flows})> phone(
      WidgetTester tester,
    ) async {
      _platform(TargetPlatform.iOS);
      final app = await _signedOut(tester);
      app.account.links = FakeLinkFlows();
      await _pump(
        tester,
        SyncPane(account: app.account),
        size: const Size(390, 844),
      );
      return app;
    }

    Finder spinnerIn(Finder way) => find.descendant(
      of: way,
      matching: find.byType(CircularProgressIndicator),
    );

    testWidgets('the button pressed spins at once and the others wait', (
      tester,
    ) async {
      final app = await phone(tester);
      app.flows.hold = Completer<void>();
      await tester.tap(_apple);
      await tester.pump();
      expect(spinnerIn(_apple), findsOneWidget);
      expect(spinnerIn(_google), findsNothing);
      await tester.tap(_google);
      await tester.tap(_byKey('sign-in-with-email'));
      await tester.pump();
      expect(app.flows.runs, [SignInProvider.apple]);
      expect(_byKey('sign-in-email'), findsNothing);
      app.flows.next = const SignInFlowCancelled();
      app.flows.hold!.complete();
      await tester.pumpAndSettle();
      expect(spinnerIn(_apple), findsNothing);
      _platformReset();
    });

    testWidgets("closing Apple's sheet puts the page back with no error", (
      tester,
    ) async {
      final app = await phone(tester);
      app.flows.next = const SignInFlowCancelled();
      await tester.tap(_apple);
      await tester.pumpAndSettle();
      expect(_apple, findsOneWidget);
      expect(_byKey('sign-in-problem'), findsNothing);
      expect(app.account.lastError, isNull);
      expect(tester.testTextInput.isVisible, isFalse);
      // And the buttons answer again.
      await tester.tap(_google);
      await tester.pumpAndSettle();
      expect(app.flows.runs, [SignInProvider.apple, SignInProvider.google]);
      _platformReset();
    });

    testWidgets('a failure says what to do next, under the buttons', (
      tester,
    ) async {
      final app = await phone(tester);
      app.flows.next = const SignInFlowFailed(SignInFlowProblem.offline);
      await tester.tap(_google);
      await tester.pumpAndSettle();
      final problem = _byKey('sign-in-problem');
      expect(
        find.descendant(
          of: problem,
          matching: find.text(
            'Couldn’t reach Google. Check your connection and try again.',
          ),
          matchRoot: true,
        ),
        findsOneWidget,
      );
      expect(
        tester.getTopLeft(problem).dy,
        greaterThan(tester.getBottomLeft(_byKey('sign-in-with-email')).dy),
      );
      expect(
        tester.getTopLeft(problem).dy,
        lessThan(tester.getTopLeft(_byKey('sign-in-with-device')).dy),
      );
      _platformReset();
    });

    testWidgets("the server's refusal is said there too", (tester) async {
      final app = await phone(tester);
      app.auth.providerResult = const AuthRejected(
        'no',
        status: 401,
        code: 'invalid-token',
      );
      await tester.tap(_apple);
      await tester.pumpAndSettle();
      expect(
        find.text('Apple couldn’t confirm it’s you. Try again.'),
        findsOneWidget,
      );
      _platformReset();
    });

    testWidgets('Settings on a phone opens with no keyboard', (tester) async {
      await phone(tester);
      expect(tester.testTextInput.isVisible, isFalse);
      expect(_byKey('sign-in-email'), findsNothing);
      _platformReset();
    });

    testWidgets("on a computer, Cancel lets go of a browser that's still "
        'open', (tester) async {
      _platform(TargetPlatform.linux);
      final app = await _signedOut(tester);
      app.flows.hold = Completer<void>();
      await _pump(tester, SyncPane(account: app.account));
      await tester.tap(_google);
      await tester.pump();
      expect(spinnerIn(_google), findsOneWidget);
      expect(
        tester.widget<SettingsRowButton>(_byKey('sign-in-continue')).onPressed,
        isNull,
        reason: 'the email form waits while the browser is open',
      );
      final cancels = app.flows.cancels;
      await tester.tap(_byKey('sign-in-stop-waiting'));
      await tester.pump();
      expect(app.flows.cancels, cancels + 1);
      app.flows.next = const SignInFlowCancelled();
      app.flows.hold!.complete();
      await tester.pumpAndSettle();
      expect(_byKey('sign-in-stop-waiting'), findsNothing);
      expect(spinnerIn(_google), findsNothing);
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
      expect(
        find.text('Email to this address isn’t reaching you'),
        findsOneWidget,
      );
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
        // 44 to see, and 48 to press.
        expect(tester.getSize(_apple).height, 48);
        Color fill(Finder way) => tester
            .widget<Material>(
              find.descendant(of: way, matching: find.byType(Material)),
            )
            .color!;
        // Apple solid black, white in dark mode; Google white in both, so
        // in dark mode the two are a white pair.
        expect(
          fill(_apple),
          brightness == Brightness.dark
              ? const Color(0xFFFFFFFF)
              : const Color(0xFF000000),
        );
        expect(fill(_google), const Color(0xFFFFFFFF));
        expect(find.bySemanticsLabel('Continue with Apple'), findsOneWidget);
        _platformReset();
      });
    }
  });
}
