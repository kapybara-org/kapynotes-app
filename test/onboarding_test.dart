import 'dart:async';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/core/desktop_integration.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/billing/plan_terms.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/update_checker.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/import/import_model.dart' show ImportApp;
import 'package:kapy_notes/ui/import/import_notes.dart'
    show ImportNotes, importAppsHere;
import 'package:kapy_notes/ui/import/import_parts.dart' show ImportAppWords;
import 'package:kapy_notes/ui/onboarding/onboarding_art.dart';
import 'package:kapy_notes/ui/onboarding/onboarding_flow.dart';
import 'package:kapy_notes/ui/theme_cards.dart';
import 'package:kapy_notes/ui/settings/settings_sections.dart';
import 'package:kapy_notes/ui/settings_dialog.dart' show SettingsDialog;
import 'package:kapy_notes/ui/settings_rows.dart' show SettingsSwitch;
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'app_test.dart' show DeferredMemoryStore, MemoryStore, openSettings;
import 'billing/billing_fakes.dart';
import 'fake_kapy_ai.dart';
import 'support/onboarding_account.dart';
import 'sync/fake_server.dart' show FakeServer;
import 'test_fonts.dart';

const _iPhone = Size(390, 844);

/// Launches the app over [store] the way a real install does, and returns
/// its layout prefs. With [settle] false the clock is left where the first
/// frame put it, for the tests that time the motion.
Future<LayoutPrefs> _launch(
  WidgetTester tester,
  MemoryStore store, {
  Size size = const Size(1200, 800),
  TargetPlatform? platform,
  Account Function(NotesStore notes)? account,
  KapyAi? kapyAi,
  bool signedIn = false,
  bool reduceMotion = false,
  bool settle = true,
  UpdateChecker? updates,
  DesktopIntegration? Function(LayoutPrefs prefs)? integration,
}) async {
  if (platform != null) {
    AppPlatform.debugTargetPlatformOverride = platform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  }
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  if (reduceMotion) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }

  final notes = NotesStore(store);
  final prefs = LayoutPrefs(store);
  final shortcuts = ShortcutPrefs(store);
  await notes.load();
  prefs.load();
  shortcuts.load();
  final made = account?.call(notes);
  if (signedIn) {
    await tester.runAsync(() async {
      await made!.restore();
      await made.signIn(email: 'someone@example.com', password: 'x');
      await made.createPassphrase('a good passphrase');
      await made.billing!.refresh();
    });
  }
  await tester.pumpWidget(
    KapyNotesApp(
      store: store,
      notes: notes,
      rates: RatesRepository(store),
      prefs: prefs,
      shortcuts: shortcuts,
      account: made,
      kapyAi: kapyAi,
      updates: updates,
      desktopIntegration: integration?.call(prefs),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    for (
      var i = 0;
      i < 20 && find.byType(OnboardingVisual).evaluate().isEmpty;
      i++
    ) {
      await tester.pump();
    }
  }
  return prefs;
}

Account Function(NotesStore notes) _signedOut(
  MemoryStore store, {
  FakePurchaseStore? purchases,
}) =>
    (notes) => signedOutAccount(store, notes, purchases: purchases);

Finder get _flow => find.byType(OnboardingFlow);
Finder get _primary => find.byKey(const ValueKey('onboarding-primary'));

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// Presses whatever moves the step on: the quiet choice where the step has
/// one, else the primary button.
Future<void> _onward(WidgetTester tester) {
  final quiet = find.byKey(const ValueKey('onboarding-not-now'));
  if (quiet.evaluate().isNotEmpty) return _tap(tester, quiet);
  return _tap(tester, _primary);
}

/// Passes the day's question with Not now, after checking it's the step
/// on screen.
Future<void> _notAskedEachDay(WidgetTester tester) async {
  expect(
    find.byKey(const ValueKey('onboarding-check-in-time')),
    findsOneWidget,
  );
  await _tap(tester, find.byKey(const ValueKey('onboarding-not-now')));
}

Future<void> _skip(WidgetTester tester) =>
    _tap(tester, find.byKey(const ValueKey('onboarding-skip')));

int _dots(WidgetTester tester) => find
    .byWidgetPredicate(
      (widget) =>
          widget.key is ValueKey<String> &&
          (widget.key! as ValueKey<String>).value.startsWith('onboarding-dot-'),
    )
    .evaluate()
    .length;

/// Every transform the visual side applies, as matrices.
Iterable<Matrix4> _transforms(WidgetTester tester) => tester
    .widgetList<Transform>(
      find.descendant(
        of: find.byType(OnboardingVisual),
        matching: find.byType(Transform),
      ),
    )
    .map((transform) => transform.transform);

/// The figures on the welcome card that are none of its three sums.
Iterable<double> _totals(WidgetTester tester) => tester
    .widgetList<Text>(
      find.descendant(
        of: find.byType(OnboardingVisual),
        matching: find.byType(Text),
      ),
    )
    .map((text) => double.tryParse(text.data ?? ''))
    .whereType<double>()
    .where((value) => ![12.40, 3.99, 6.50].contains(value));

void main() {
  setUpAll(loadTestFonts);

  group('runs once per device', () {
    testWidgets('a new install opens on the steps, over the welcome note', (
      tester,
    ) async {
      final store = MemoryStore();
      await _launch(tester, store);
      expect(_flow, findsOneWidget);
      expect(store.data[Onboarding.setupKey], isFalse);
      expect(
        find.byKey(const ValueKey('onboarding-back')),
        findsNothing,
        reason: 'the first step has nothing to go back to',
      );

      await _skip(tester);
      expect(_flow, findsNothing);
      expect(store.data[Onboarding.setupKey], isTrue);
      expect(find.text('Welcome to Kapy Notes'), findsWidgets);

      await tester.pumpWidget(const SizedBox());
      await _launch(tester, store);
      expect(_flow, findsNothing, reason: 'skipped means done for good');
    });

    testWidgets('steps left unfinished come back on the next launch', (
      tester,
    ) async {
      final store = MemoryStore();
      await _launch(tester, store);
      await _tap(tester, _primary);
      await tester.pumpWidget(const SizedBox());

      await _launch(tester, store);
      expect(_flow, findsOneWidget);
    });

    testWidgets('a launch that starts with typing keeps them for the next', (
      tester,
    ) async {
      final store = DeferredMemoryStore();
      final notes = NotesStore(store);
      await tester.pumpWidget(
        KapyNotesApp(
          store: store,
          notes: notes,
          rates: RatesRepository(store),
          prefs: LayoutPrefs(store),
          shortcuts: ShortcutPrefs(store),
        ),
      );
      await tester.pump();
      await tester.enterText(
        find.byKey(const ValueKey('instant-capture-editor')),
        'Call the dentist at 9',
      );
      store.completeLoad();
      await tester.pumpAndSettle();
      expect(_flow, findsNothing);
      expect(store.data[Onboarding.setupKey], isFalse);

      await tester.pumpWidget(const SizedBox());
      await _launch(tester, store);
      expect(_flow, findsOneWidget);
    });

    testWidgets('an install that met the welcome note never sees them', (
      tester,
    ) async {
      final store = MemoryStore()
        ..data[Onboarding.storeKey] = Onboarding.welcomeRevision;
      await _launch(tester, store);
      expect(_flow, findsNothing);
      expect(store.data[Onboarding.setupKey], isNull);
    });

    testWidgets('a device that already holds notes never sees them', (
      tester,
    ) async {
      final store = MemoryStore()
        ..data['notes.v1'] = [
          Note(
            id: 'mine',
            body: 'Groceries\nmilk 2.50',
            createdAt: DateTime(2026, 11, 1),
            updatedAt: DateTime(2026, 11, 1),
          ).toJson(),
        ];
      await _launch(tester, store);
      expect(_flow, findsNothing);
      expect(store.data[Onboarding.setupKey], isNull);
    });
  });

  group('moving through the steps', () {
    // KAP-887: Get started goes on without an account, and Sign in, a
    // button the same size under it, opens today's sign-in.
    for (final (platform, size) in [
      (null, const Size(1200, 800)),
      (TargetPlatform.iOS, _iPhone),
    ]) {
      testWidgets('on ${platform?.name ?? 'a desktop'}, Get started goes on '
          'without an account, and Sign in under it opens sign-in', (
        tester,
      ) async {
        final store = MemoryStore();
        await _launch(
          tester,
          store,
          size: size,
          platform: platform,
          account: _signedOut(store, purchases: FakePurchaseStore()),
        );
        final signIn = find.byKey(const ValueKey('onboarding-sign-in'));
        expect(
          find.descendant(of: signIn, matching: find.text('Sign in')),
          findsOneWidget,
        );
        expect(tester.getSize(signIn), tester.getSize(_primary));
        expect(
          tester.getTopLeft(signIn).dy,
          greaterThan(tester.getBottomLeft(_primary).dy),
        );
        expect(find.text('I already have an account'), findsNothing);

        await _tap(tester, _primary);
        expect(find.text('Make it yours'), findsOneWidget);
        await _tap(tester, find.byKey(const ValueKey('onboarding-back')));
        expect(find.text('Get started'), findsOneWidget);

        await _tap(tester, signIn);
        expect(find.text('Your notes, everywhere'), findsOneWidget);
        expect(find.byKey(const ValueKey('sign-in-email')), findsOneWidget);
        expect(find.text('Continue without an account'), findsNothing);
        await _tap(tester, find.byKey(const ValueKey('link-back')));
        expect(find.text('Get started'), findsOneWidget);
        await _tap(tester, _primary);
        expect(find.text('Make it yours'), findsOneWidget);
      });
    }

    testWidgets('Get started, Back, Not now and Start writing', (tester) async {
      final store = MemoryStore();
      await _launch(tester, store);
      expect(_dots(tester), 5, reason: 'no account, Kapy AI or Pro here');
      expect(find.text('Get started'), findsOneWidget);

      await _tap(tester, _primary);
      expect(find.text('Make it yours'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('onboarding-back')));
      expect(find.text('Get started'), findsOneWidget);

      await _tap(tester, _primary);
      await _tap(tester, _primary);
      expect(find.text('Bring your notes'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('onboarding-not-now')));
      await _notAskedEachDay(tester);
      expect(find.text('You’re all set'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('onboarding-skip')),
        findsNothing,
        reason: 'the last step has one way out',
      );
      expect(find.byKey(const ValueKey('onboarding-back')), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('onboarding-back')));
      expect(
        find.byKey(const ValueKey('onboarding-check-in-time')),
        findsOneWidget,
      );
      await _notAskedEachDay(tester);

      await _tap(tester, find.text('Start writing'));
      expect(_flow, findsNothing);
      expect(store.data[Onboarding.setupKey], isTrue);
    });

    testWidgets('Choose an app… opens Import, with the apps the step drew', (
      tester,
    ) async {
      await _launch(tester, MemoryStore());
      await _tap(tester, _primary);
      await _tap(tester, _primary);
      expect(find.text('Bring your notes'), findsOneWidget);
      final drawn = onboardingImportApps.take(3).map((app) => app.label);
      expect(
        find.text(
          'Bring in notes from ${drawn.join(', ')} and more, with their '
          'notebooks and tags.',
        ),
        findsOneWidget,
      );
      for (final app in onboardingImportApps) {
        expect(
          find.descendant(
            of: find.byType(OnboardingVisual),
            matching: find.text(ImportAppWords.of(app).subtitle),
          ),
          findsOneWidget,
        );
      }

      await _tap(tester, find.text('Choose an app…'));
      expect(find.byType(ImportNotes), findsOneWidget);
      expect(find.textContaining('Kapy Notes export'), findsNothing);
    });

    test('the import step leaves out Reminders, which holds to-dos', () {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      expect(importAppsHere(const []), contains(ImportApp.reminders));
      expect(onboardingImportApps, [
        ImportApp.evernote,
        ImportApp.appleNotes,
        ImportApp.keep,
        ImportApp.todoist,
      ]);
    });

    test('the import step shows Apple Notes once, and on every computer', () {
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
        AppPlatform.debugTargetPlatformOverride = platform;
        expect(
          onboardingImportApps.where((app) => app.label == 'Apple Notes'),
          [ImportApp.appleNotes],
        );
      }
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      expect(onboardingImportApps, [
        ImportApp.evernote,
        ImportApp.appleCopy,
        ImportApp.keep,
        ImportApp.todoist,
      ]);
    });

    testWidgets('Esc ends them from any step', (tester) async {
      final store = MemoryStore();
      await _launch(tester, store);
      await _tap(tester, _primary);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_flow, findsNothing);
      expect(store.data[Onboarding.setupKey], isTrue);
    });

    testWidgets('Esc ends them where they are, and never moves a step on', (
      tester,
    ) async {
      for (var steps = 0; steps < 3; steps++) {
        final store = MemoryStore();
        await _launch(tester, store);
        for (var i = 0; i < steps; i++) {
          await _tap(tester, _primary);
        }
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(_flow, findsNothing, reason: 'step ${steps + 1}');
        expect(find.text('You’re all set'), findsNothing);
        expect(store.data[Onboarding.setupKey], isTrue);
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('Skip on a later step ends them too', (tester) async {
      final store = MemoryStore();
      await _launch(tester, store);
      await _tap(tester, _primary);
      await _tap(tester, _primary);
      await _skip(tester);
      expect(_flow, findsNothing);
      expect(store.data[Onboarding.setupKey], isTrue);
    });

    for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
      final computer = platform == TargetPlatform.macOS;
      testWidgets(
        computer
            ? 'on a computer, Skip before the day\'s question is a no to it, '
                  'so the notes list never offers it'
            : 'on a phone, Skip leaves the day\'s question for the list to '
                  'offer later',
        (tester) async {
          final prefs = await _launch(
            tester,
            MemoryStore(),
            platform: platform,
            size: computer ? const Size(1200, 800) : const Size(393, 852),
          );
          expect(prefs.checkIn.offered, isFalse);
          await _skip(tester);
          expect(_flow, findsNothing);
          expect(prefs.checkIn.offered, computer);
        },
      );
    }

    for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
      final computer = platform == TargetPlatform.macOS;
      testWidgets(
        computer
            ? 'on a computer, a first launch has no What\'s new for the '
                  'version it installed, only for the next'
            : 'on a phone, a first launch leaves What\'s new as it was',
        (tester) async {
          PackageInfo.setMockInitialValues(
            appName: 'Kapy Notes',
            packageName: 'com.kapybara.kapynotes',
            version: '1.39.0',
            buildNumber: '1',
            buildSignature: '',
          );
          final prefs = await _launch(
            tester,
            MemoryStore(),
            platform: platform,
            size: computer ? const Size(1200, 800) : const Size(393, 852),
          );
          expect(_flow, findsOneWidget);
          expect(prefs.showWhatsNew('1.39.0'), !computer);
          expect(prefs.showWhatsNew('1.40.0'), isTrue);
          expect(
            prefs.closedToTray,
            !computer,
            reason: 'a first run\'s first × to the tray says so (KAP-1049)',
          );
        },
      );
    }

    testWidgets('a launch after the first leaves What\'s new alone', (
      tester,
    ) async {
      PackageInfo.setMockInitialValues(
        appName: 'Kapy Notes',
        packageName: 'com.kapybara.kapynotes',
        version: '1.39.0',
        buildNumber: '1',
        buildSignature: '',
      );
      final store = MemoryStore();
      store.data[Onboarding.setupKey] = true;
      final prefs = await _launch(
        tester,
        store,
        platform: TargetPlatform.macOS,
      );
      expect(_flow, findsNothing);
      expect(prefs.showWhatsNew('1.39.0'), isTrue);
    });

    for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
      final computer = platform == TargetPlatform.macOS;
      testWidgets(
        computer
            ? 'on a computer, All set leaves the sums to Welcome and the note'
            : 'on a phone, All set still says the total follows',
        (tester) async {
          await _launch(
            tester,
            MemoryStore(),
            platform: platform,
            size: computer ? const Size(1200, 800) : const Size(393, 852),
          );
          await _tap(tester, _primary);
          await _tap(tester, _primary);
          await _tap(tester, find.byKey(const ValueKey('onboarding-not-now')));
          await _notAskedEachDay(tester);
          expect(find.text('You’re all set'), findsOneWidget);
          const sums = 'Change a number and the total follows.';
          expect(
            find.textContaining(sums),
            computer ? findsNothing : findsOneWidget,
          );
          expect(
            find.textContaining(
              'Your first note shows what Kapy Notes can do.',
            ),
            findsOneWidget,
          );
        },
      );
    }

    for (final (name, platform, supported) in [
      ('on a computer that can open it at login', TargetPlatform.macOS, true),
      ('on a computer that cannot', TargetPlatform.macOS, false),
      ('on a phone', TargetPlatform.iOS, true),
    ]) {
      testWidgets(
        '$name, All set ${platform == TargetPlatform.macOS && supported ? 'says it opens with the computer, its switch on' : 'says nothing of login'} (KAP-1049)',
        (tester) async {
          late final _LoginItemIntegration fake;
          await _launch(
            tester,
            MemoryStore(),
            platform: platform,
            size: platform == TargetPlatform.macOS
                ? const Size(1200, 800)
                : const Size(393, 852),
            integration: (prefs) =>
                fake = _LoginItemIntegration(prefs, supported: supported),
          );
          await _tap(tester, _primary);
          await _tap(tester, _primary);
          await _tap(tester, find.byKey(const ValueKey('onboarding-not-now')));
          await _notAskedEachDay(tester);
          expect(find.text('You’re all set'), findsOneWidget);
          final line = find.byKey(const ValueKey('onboarding-login-item'));
          if (platform != TargetPlatform.macOS || !supported) {
            expect(line, findsNothing);
            expect(find.text(opensAtLoginWords), findsNothing);
            return;
          }
          expect(find.text(opensAtLoginWords), findsOneWidget);
          // It says what the switch does, not what to do.
          expect(
            find.text('Opens with your computer, so reminders come on time'),
            findsOneWidget,
          );
          expect(
            find.bySemanticsLabel(
              'Opens with your computer, so reminders come on time',
            ),
            findsOneWidget,
          );
          bool switchOn() => tester
              .widget<SettingsSwitch>(
                find.descendant(
                  of: line,
                  matching: find.byType(SettingsSwitch),
                ),
              )
              .value;
          expect(switchOn(), isTrue);
          await _tap(tester, line);
          expect(fake.enabled, isFalse);
          expect(switchOn(), isFalse);
          await _tap(tester, line);
          expect(fake.enabled, isTrue);
        },
      );
    }

    testWidgets('Make it yours sets the look the whole app uses', (
      tester,
    ) async {
      final prefs = await _launch(tester, MemoryStore());
      await _tap(tester, _primary);
      await _tap(tester, find.byKey(const ValueKey('appearance-light')));
      await _tap(tester, find.byKey(const ValueKey('theme-fjord')));
      expect(prefs.appearance, AppearanceMode.light);
      expect(prefs.theme, AppTheme.fjord);
      expect(
        Theme.of(tester.element(_primary)).brightness,
        Brightness.light,
        reason: 'the steps show the pick at once',
      );
    });

    testWidgets("Make it yours shows the look on a phone's own screen on a "
        "phone, and on a computer's window on a computer (KAP-1049)", (
      tester,
    ) async {
      Finder inArt(String text) => find.descendant(
        of: find.byType(OnboardingVisual),
        matching: find.text(text),
      );
      for (final phone in [false, true]) {
        await _launch(
          tester,
          MemoryStore(),
          size: phone ? _iPhone : const Size(1200, 800),
          platform: phone ? TargetPlatform.iOS : null,
        );
        await _tap(tester, _primary);
        expect(find.text('Make it yours'), findsOneWidget);
        expect(inArt('Welcome to Kapy Notes'), findsWidgets);
        expect(
          inArt('Trip budget'),
          phone ? findsNothing : findsOneWidget,
          reason: phone ? 'no notes list beside the note' : 'the list beside',
        );
        final lights = find.descendant(
          of: find.byKey(const ValueKey('appearance-window-light')),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox &&
                widget.decoration is BoxDecoration &&
                (widget.decoration as BoxDecoration).color ==
                    const Color(0xFFFF5F57),
          ),
        );
        expect(
          lights,
          phone ? findsNothing : findsOneWidget,
          reason: 'a phone has no traffic lights',
        );
        if (phone) {
          final art = find.byType(OnboardingVisual);
          expect(
            tester.getSize(art).width,
            moreOrLessEquals(118 * 1.5),
            reason: 'large enough to read',
          );
          final panel = find
              .ancestor(of: art, matching: find.byType(Container))
              .first;
          expect(
            tester.getRect(art).bottom,
            greaterThan(tester.getRect(panel).bottom),
            reason: "it runs off the panel's foot",
          );
        }
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('Kapy AI can be turned off before it is ever seen', (
      tester,
    ) async {
      final ai = FakeKapyAi();
      await _launch(tester, MemoryStore(), kapyAi: ai);
      expect(_dots(tester), 6);
      await _tap(tester, _primary);
      await _tap(tester, _primary);
      await _tap(tester, find.byKey(const ValueKey('onboarding-not-now')));
      expect(find.text('Ask your notes'), findsOneWidget);
      expect(find.text('Turn it off any time in Settings'), findsOneWidget);

      await _tap(tester, find.byKey(const ValueKey('onboarding-kapy-ai')));
      expect(ai.enabled, isFalse);
    });

    testWidgets('with nothing here to answer, Kapy AI says what would', (
      tester,
    ) async {
      final ai = FakeKapyAi(
        deviceState: const DeviceModelState(
          status: DeviceModelStatus.unavailable,
        ),
      );
      await _launch(tester, MemoryStore(), kapyAi: ai);
      await _tap(tester, _primary);
      await _tap(tester, _primary);
      await _tap(tester, find.byKey(const ValueKey('onboarding-not-now')));
      expect(
        find.text(
          'No model on this device. Kapy AI Cloud on Pro still answers, '
          'and so does a key you add',
        ),
        findsOneWidget,
      );
    });
  });

  group('account and Pro', () {
    testWidgets('a desktop offers sign-in, then Pro paid on the web', (
      tester,
    ) async {
      final store = MemoryStore();
      await _launch(tester, store, account: _signedOut(store));
      expect(_dots(tester), 6, reason: 'Get started goes on without one');
      await _tap(tester, find.byKey(const ValueKey('onboarding-sign-in')));
      expect(find.text('Your notes, everywhere'), findsOneWidget);
      // Email and password first, filled by the password manager, with the
      // one-time code as the other way.
      final email = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const ValueKey('sign-in-email')),
          matching: find.byType(TextField),
        ),
      );
      final password = tester.widget<TextField>(
        find.descendant(
          of: find.byKey(const ValueKey('sign-in-password')),
          matching: find.byType(TextField),
        ),
      );
      expect(email.autofillHints, [
        AutofillHints.email,
        AutofillHints.username,
      ]);
      expect(password.autofillHints, [AutofillHints.password]);
      const byCode = 'Use a one-time code instead';
      expect(find.text(byCode), findsOneWidget);
      await _tap(tester, find.text(byCode));
      expect(find.text('Email me a code'), findsOneWidget);
      expect(find.byKey(const ValueKey('sign-in-password')), findsNothing);
      await _tap(tester, find.text('Sign in with your password'));

      await _tap(tester, find.byKey(const ValueKey('link-back')));
      await _tap(tester, _primary);
      await _tap(tester, _primary);
      await _tap(tester, find.byKey(const ValueKey('onboarding-not-now')));
      await _notAskedEachDay(tester);
      expect(find.text('Write without limits'), findsOneWidget);
      expect(find.text('Price shown at checkout'), findsOneWidget);
      expect(
        find.text(
          'Paid once, not a subscription. Payment opens in your browser, '
          'and you’ll sign in first.',
        ),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('onboarding-restore')), findsNothing);
      final notNow = find.byKey(const ValueKey('onboarding-not-now'));
      final buy = find.byKey(const ValueKey('onboarding-buy'));
      expect(tester.getSize(notNow), tester.getSize(buy));

      await _tap(tester, buy);
      expect(
        find.text('Your notes, everywhere'),
        findsOneWidget,
        reason: 'buying on the web needs an account first',
      );
      await _tap(tester, find.byKey(const ValueKey('link-back')));
      expect(find.text('Write without limits'), findsOneWidget);

      await _tap(tester, notNow);
      expect(find.text('You’re all set'), findsOneWidget);
    });

    testWidgets('a desktop says Pro’s web price when the server has said it', (
      tester,
    ) async {
      final store = MemoryStore();
      store.data['plans.v1'] = {
        'enforced': true,
        'checkedAt': DateTime.now().millisecondsSinceEpoch,
        'trialDays': 14,
        'freeNoteLimit': 20,
        'proWebPrice': {'amount': 2400, 'currency': 'USD'},
      };
      final terms = PlanTerms(store: store, api: _NoTerms())..loadCache();
      addTearDown(terms.dispose);
      await _launch(
        tester,
        store,
        account: (notes) => signedOutAccount(store, notes, terms: terms),
      );
      await _tap(tester, _primary);
      await _tap(tester, _primary);
      await _tap(tester, find.byKey(const ValueKey('onboarding-not-now')));
      await _notAskedEachDay(tester);
      expect(find.text('Write without limits'), findsOneWidget);
      expect(find.text(r'US$24 once'), findsOneWidget);
      expect(find.text('Price shown at checkout'), findsNothing);
    });

    testWidgets('a phone shows the store’s own price, and Restore', (
      tester,
    ) async {
      final store = MemoryStore();
      await _launch(
        tester,
        store,
        size: _iPhone,
        platform: TargetPlatform.iOS,
        account: _signedOut(store, purchases: FakePurchaseStore()),
      );
      expect(
        tester.getSize(_flow).width,
        _iPhone.width,
        reason: 'a phone gets the whole screen',
      );
      await _tap(tester, _primary);
      await _tap(tester, _primary);
      await _tap(tester, find.byKey(const ValueKey('onboarding-not-now')));
      await _notAskedEachDay(tester);
      expect(find.text('Write without limits'), findsOneWidget);
      expect(find.text(r'$24.00 once'), findsOneWidget);
      expect(find.text('Paid once. Not a subscription.'), findsOneWidget);
      expect(find.byKey(const ValueKey('onboarding-restore')), findsOneWidget);
      expect(
        tester.getSize(find.byKey(const ValueKey('onboarding-not-now'))),
        tester.getSize(find.byKey(const ValueKey('onboarding-buy'))),
      );
    });

    testWidgets('a phone keeps the main button in one place on every step, '
        'so a second tap there never lands on Not now (KAP-1049)', (
      tester,
    ) async {
      for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
        final store = MemoryStore();
        await _launch(
          tester,
          store,
          size: _iPhone,
          platform: platform,
          account: _signedOut(store, purchases: FakePurchaseStore()),
        );
        final where = tester.getRect(_primary);
        final steps = <String>[];
        Future<void> same(String step, Finder main) async {
          steps.add(step);
          expect(tester.getRect(main), where, reason: '$step, $platform');
        }

        await same('Welcome', _primary);
        await _tap(tester, _primary);
        await same('Make it yours', _primary);
        await _tap(tester, _primary);
        expect(find.text('Bring your notes'), findsOneWidget);
        await same('Bring your notes', _primary);
        final notNow = find.byKey(const ValueKey('onboarding-not-now'));
        expect(tester.getRect(notNow).top, greaterThan(where.bottom));
        await _tap(tester, notNow);
        await same('the day’s question', _primary);
        await _notAskedEachDay(tester);
        expect(find.text('Write without limits'), findsOneWidget);
        // Pro's pair has no second button under it, so it sits at the foot,
        // where Welcome's Sign in does, and leaves its room to the step.
        expect(
          tester.getRect(find.byKey(const ValueKey('onboarding-buy'))).top,
          where.bottom + 10,
          reason: 'Pro, $platform',
        );
        expect(steps, hasLength(4));
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('a device already signed in gets the short version', (
      tester,
    ) async {
      final store = MemoryStore();
      await _launch(
        tester,
        store,
        account: _signedOut(store),
        signedIn: true,
        kapyAi: FakeKapyAi(),
      );
      expect(_flow, findsOneWidget);
      expect(_dots(tester), 4, reason: 'Welcome, Make it yours, Pro, Done');
      await _tap(tester, _primary);
      expect(find.text('Make it yours'), findsOneWidget);
      await _tap(tester, _primary);
      expect(find.text('Write without limits'), findsOneWidget);
      expect(
        find.text(
          'Paid once, not a subscription. Payment opens in your browser.',
        ),
        findsOneWidget,
      );
      await _tap(tester, find.byKey(const ValueKey('onboarding-not-now')));
      expect(find.text('Welcome back'), findsOneWidget);
      expect(
        find.text(
          'Your notes are on their way to this computer. They’ll appear as '
          'they arrive.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('signing in to an account that exists goes straight to '
        'unlocking, and Later cuts the steps short without saying the notes '
        'are coming', (tester) async {
      final server = FakeServer();
      await tester.runAsync(() async {
        final elsewhere = MemoryStore();
        final notes = NotesStore(elsewhere);
        final other = signedOutAccount(elsewhere, notes, server: server);
        await notes.load();
        await other.restore();
        await other.signIn(email: 'someone@example.com', password: 'x');
        await other.createPassphrase('a good passphrase');
      });
      final store = MemoryStore();
      late Account account;
      await _launch(
        tester,
        store,
        account: (notes) =>
            account = signedOutAccount(store, notes, server: server),
        kapyAi: FakeKapyAi(),
      );
      await _tap(tester, find.byKey(const ValueKey('onboarding-sign-in')));
      expect(find.text('Your notes, everywhere'), findsOneWidget);
      await tester.runAsync(
        () => account.signIn(email: 'someone@example.com', password: 'x'),
      );
      await tester.pumpAndSettle();
      expect(account.state, AccountState.locked);
      // Unlocking, as Settings asks for it, comes straight after.
      expect(find.text('Your notes, everywhere'), findsNothing);
      expect(find.byKey(const ValueKey('link-back')), findsNothing);
      // Closing the account waits in Settings, not the step after signing in.
      expect(find.byKey(const ValueKey('unlock-sign-out')), findsOneWidget);
      expect(find.byKey(const ValueKey('delete-account')), findsNothing);
      await _tap(tester, find.byKey(const ValueKey('sign-in-later')));
      expect(find.text('Make it yours'), findsOneWidget);
      expect(
        _dots(tester),
        4,
        reason: 'Import and Kapy AI drop out, and signing in is no step',
      );
      await _tap(tester, _primary);
      expect(find.text('Write without limits'), findsOneWidget);
      await _onward(tester);
      expect(find.text('Welcome back'), findsOneWidget);
      expect(
        find.textContaining('stay locked on this', findRichText: true),
        findsOneWidget,
      );
      expect(find.textContaining('on their way'), findsNothing);
    }, timeout: const Timeout(Duration(minutes: 2)));

    testWidgets('signing out of the unlock straight after signing in offers '
        'the ways in again, under Back', (tester) async {
      final server = FakeServer();
      await tester.runAsync(() async {
        final elsewhere = MemoryStore();
        final notes = NotesStore(elsewhere);
        final other = signedOutAccount(elsewhere, notes, server: server);
        await notes.load();
        await other.restore();
        await other.signIn(email: 'someone@example.com', password: 'x');
        await other.createPassphrase('a good passphrase');
      });
      final store = MemoryStore();
      late Account account;
      await _launch(
        tester,
        store,
        account: (notes) =>
            account = signedOutAccount(store, notes, server: server),
        kapyAi: FakeKapyAi(),
      );
      await _tap(tester, find.byKey(const ValueKey('onboarding-sign-in')));
      await tester.runAsync(
        () => account.signIn(email: 'someone@example.com', password: 'x'),
      );
      await tester.pumpAndSettle();
      expect(account.state, AccountState.locked);
      await tester.tap(find.byKey(const ValueKey('unlock-sign-out')));
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(account.state, AccountState.signedOut);
      expect(find.text('Your notes, everywhere'), findsOneWidget);
      expect(find.byKey(const ValueKey('link-back')), findsOneWidget);
      expect(find.byKey(const ValueKey('sign-in-later')), findsNothing);
    }, timeout: const Timeout(Duration(minutes: 2)));

    // KAP-988: signed out, Pro says what a new account starts with, with
    // Sign in one tap away; signed in by it, Pro says the trial is on.
    PlanTerms enforcedTerms(MemoryStore store) {
      store.data['plans.v1'] = {
        'enforced': true,
        'checkedAt': DateTime.now().millisecondsSinceEpoch,
        'trialDays': 14,
        'freeNoteLimit': 20,
      };
      final terms = PlanTerms(store: store, api: _NoTerms())..loadCache();
      addTearDown(terms.dispose);
      return terms;
    }

    Future<void> toPro(WidgetTester tester) async {
      for (
        var i = 0;
        i < 6 && find.text('Write without limits').evaluate().isEmpty;
        i++
      ) {
        await _onward(tester);
      }
      expect(find.text('Write without limits'), findsOneWidget);
    }

    const offer = 'New accounts get 14 days of Pro free, no card needed.';
    final offerLine = find.byKey(const ValueKey('onboarding-trial-offer'));
    final proSignIn = find.byKey(const ValueKey('onboarding-pro-sign-in'));

    testWidgets("on an iPhone SE every step's picture gives way, so what "
        'the step offers stays above its main button (KAP-1049)', (
      tester,
    ) async {
      tester.view.padding = const FakeViewPadding(top: 20);
      tester.view.viewPadding = const FakeViewPadding(top: 20);
      final store = MemoryStore();
      await _launch(
        tester,
        store,
        size: const Size(375, 667),
        platform: TargetPlatform.iOS,
        account: _signedOut(store, purchases: FakePurchaseStore()),
        kapyAi: FakeKapyAi(),
      );
      void above(Finder offered, String step) => expect(
        tester.getRect(offered).bottom,
        lessThanOrEqualTo(tester.getRect(_primary).top),
        reason: step,
      );

      await _tap(tester, _primary);
      above(find.byType(AppearanceModes), 'Make it yours');
      above(find.byType(ThemeSwatches), 'Make it yours');
      await _tap(tester, _primary);
      await _onward(tester);
      above(find.byKey(const ValueKey('onboarding-kapy-ai')), 'Kapy AI');
      await _tap(tester, _primary);
      above(
        find.byKey(const ValueKey('onboarding-check-in-time')),
        'the day’s question',
      );
    });

    testWidgets("Make it yours' phone shows its note down to the total with "
        'room under it, or is left out, at every height (KAP-1049)', (
      tester,
    ) async {
      tester.view.padding = const FakeViewPadding(top: 20);
      tester.view.viewPadding = const FakeViewPadding(top: 20);
      final picture = find.byKey(const ValueKey('onboarding-picture'));
      final shown = <double>[];
      for (final height in [for (var h = 560.0; h <= 760; h += 10) h, 667.0]) {
        // A new app each time, not the last one carried on.
        await tester.pumpWidget(const SizedBox());
        final store = MemoryStore();
        await _launch(
          tester,
          store,
          size: Size(375, height),
          platform: TargetPlatform.iOS,
          account: _signedOut(store, purchases: FakePurchaseStore()),
          kapyAi: FakeKapyAi(),
        );
        await _tap(tester, _primary);
        expect(find.byType(AppearanceModes), findsOneWidget);
        if (picture.evaluate().isEmpty) continue;
        shown.add(height);
        expect(
          tester.getRect(find.text('22.89').last).bottom,
          lessThanOrEqualTo(tester.getRect(picture).bottom - 8),
          reason: '375 x $height',
        );
      }
      expect(shown, contains(667), reason: 'an iPhone SE keeps it');
      expect(shown, isNot(contains(620)), reason: 'too short to keep it');
    });

    testWidgets("on a short phone Pro's picture gives way, so the price, "
        'the trial and the row with Terms show whole; a tall one keeps it '
        'whole (KAP-1049)', (tester) async {
      final picture = find.byKey(const ValueKey('onboarding-pro-picture'));
      for (final (platform, size, top, bottom) in const [
        (TargetPlatform.android, Size(360, 640), 24.0, 16.0),
        (TargetPlatform.android, Size(360, 800), 24.0, 48.0),
        (TargetPlatform.android, Size(360, 800), 24.0, 16.0),
        (TargetPlatform.iOS, Size(375, 667), 20.0, 0.0),
        (TargetPlatform.iOS, Size(375, 812), 44.0, 34.0),
        (TargetPlatform.iOS, Size(390, 844), 47.0, 34.0),
        (TargetPlatform.android, Size(412, 915), 24.0, 48.0),
      ]) {
        final where = '${platform.name} $size';
        final store = MemoryStore();
        final terms = enforcedTerms(store);
        tester.view.padding = FakeViewPadding(top: top, bottom: bottom);
        tester.view.viewPadding = FakeViewPadding(top: top, bottom: bottom);
        await _launch(
          tester,
          store,
          size: size,
          platform: platform,
          account: (notes) => signedOutAccount(
            store,
            notes,
            terms: terms,
            billingApi: FakeBillingApi(),
            purchases: FakePurchaseStore(),
          ),
        );
        await toPro(tester);
        final buy = tester.getRect(
          find.byKey(const ValueKey('onboarding-buy')),
        );
        expect(find.text('Restore purchases'), findsOneWidget, reason: where);
        expect(
          offerLine,
          platform == TargetPlatform.iOS ? findsNothing : findsOneWidget,
          reason: where,
        );
        for (final line in [
          find.text('Paid once. Not a subscription.'),
          if (platform == TargetPlatform.android) offerLine,
          find.text('Terms'),
        ]) {
          expect(
            tester.getRect(line).bottom,
            lessThanOrEqualTo(buy.top),
            reason: '$where: $line',
          );
        }
        if (size.height >= 812) {
          expect(tester.getSize(picture).height, 180, reason: where);
        }
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets("in a phone's layout, Pro's buttons leave the trial line and "
        'Terms and Privacy in sight above them (KAP-1049)', (tester) async {
      for (final size in const [Size(400, 760), Size(600, 760)]) {
        final store = MemoryStore();
        final terms = enforcedTerms(store);
        await _launch(
          tester,
          store,
          size: size,
          account: (notes) => signedOutAccount(
            store,
            notes,
            terms: terms,
            billingApi: FakeBillingApi(),
          ),
        );
        await toPro(tester);
        final buttons = tester.getRect(
          find.byKey(const ValueKey('onboarding-buy')),
        );
        for (final line in [
          find.text('Paid once. Not a subscription.'),
          offerLine,
          find.text('Terms'),
          find.text('Privacy'),
        ]) {
          expect(
            tester.getRect(line).bottom,
            lessThanOrEqualTo(buttons.top),
            reason: '$size: $line',
          );
        }
        await tester.pumpWidget(const SizedBox());
      }
    });

    testWidgets('signed out, Pro says a new account gets days of Pro free, '
        'and Sign in from it comes back to Pro, which says Pro is on', (
      tester,
    ) async {
      final store = MemoryStore();
      final terms = enforcedTerms(store);
      final ends = DateTime.now().add(const Duration(days: 14));
      final api = FakeBillingApi()
        ..answer = () => trialFor(const Duration(days: 14));
      late Account account;
      await _launch(
        tester,
        store,
        account: (notes) => account = signedOutAccount(
          store,
          notes,
          terms: terms,
          billingApi: api,
        ),
      );
      await toPro(tester);
      expect(tester.widget<Text>(offerLine).data, offer);
      expect(proSignIn, findsOneWidget);

      await _tap(tester, proSignIn);
      expect(find.text('Your notes, everywhere'), findsOneWidget);
      expect(find.byKey(const ValueKey('sign-in-trial-offer')), findsOneWidget);
      await tester.runAsync(() async {
        await account.signIn(email: 'someone@example.com', password: 'x');
        await account.billing!.refresh();
      });
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const ValueKey('sign-in-later')));

      expect(find.text('Pro is on'), findsOneWidget);
      expect(
        find.textContaining('Your account has Pro until ${ends.day} '),
        findsOneWidget,
      );
      expect(find.text('Write without limits'), findsNothing);
      expect(offerLine, findsNothing);
      expect(proSignIn, findsNothing);
    }, timeout: const Timeout(Duration(minutes: 2)));

    testWidgets('on an iPhone, Pro offers no days and no Sign in', (
      tester,
    ) async {
      final store = MemoryStore();
      final terms = enforcedTerms(store);
      await _launch(
        tester,
        store,
        size: _iPhone,
        platform: TargetPlatform.iOS,
        account: (notes) => signedOutAccount(
          store,
          notes,
          terms: terms,
          purchases: FakePurchaseStore(),
        ),
      );
      await toPro(tester);
      expect(offerLine, findsNothing);
      expect(proSignIn, findsNothing);
      expect(find.byKey(const ValueKey('onboarding-restore')), findsOneWidget);
    });

    testWidgets('Back from the sign-in Pro led to on Android is Pro again, '
        'still offering the days', (tester) async {
      final store = MemoryStore();
      final terms = enforcedTerms(store);
      await _launch(
        tester,
        store,
        size: _iPhone,
        platform: TargetPlatform.android,
        account: (notes) => signedOutAccount(
          store,
          notes,
          terms: terms,
          purchases: FakePurchaseStore(),
        ),
      );
      await toPro(tester);
      expect(tester.widget<Text>(offerLine).data, offer);
      expect(
        tester.getTopLeft(proSignIn).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(offerLine).dy),
      );
      await _tap(tester, proSignIn);
      expect(find.text('Your notes, everywhere'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('link-back')));
      expect(find.text('Write without limits'), findsOneWidget);
      expect(offerLine, findsOneWidget);
    });

    testWidgets('no days on offer before plans are enforced, or signed in on '
        'Free', (tester) async {
      final store = MemoryStore();
      await _launch(tester, store, account: _signedOut(store));
      await toPro(tester);
      expect(offerLine, findsNothing);
      expect(proSignIn, findsNothing);
    });

    testWidgets('signed in on Free, Pro describes Free and offers no days', (
      tester,
    ) async {
      final store = MemoryStore();
      final terms = enforcedTerms(store);
      final api = FakeBillingApi()..answer = afterTrial;
      await _launch(
        tester,
        store,
        signedIn: true,
        account: (notes) =>
            signedOutAccount(store, notes, terms: terms, billingApi: api),
      );
      await toPro(tester);
      expect(offerLine, findsNothing);
      expect(proSignIn, findsNothing);
      expect(find.text('Pro is on'), findsNothing);
    });

    testWidgets('Pro pressed while signed out comes back to Pro once signed '
        'in, and Back from signing in forgets it', (tester) async {
      final store = MemoryStore();
      late Account account;
      await _launch(
        tester,
        store,
        account: (notes) => account = signedOutAccount(store, notes),
      );
      for (
        var i = 0;
        i < 6 && find.text('Write without limits').evaluate().isEmpty;
        i++
      ) {
        await _onward(tester);
      }
      expect(find.text('Write without limits'), findsOneWidget);
      final buy = find.byKey(const ValueKey('onboarding-buy'));

      // Back from the sign-in it led to, then signing in from the first step,
      // goes on from there rather than jumping to Pro.
      await _tap(tester, buy);
      expect(find.text('Your notes, everywhere'), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('link-back')));
      expect(find.text('Write without limits'), findsOneWidget);
      for (
        var i = 0;
        i < 6 &&
            find.byKey(const ValueKey('onboarding-sign-in')).evaluate().isEmpty;
        i++
      ) {
        await _tap(tester, find.byKey(const ValueKey('onboarding-back')));
      }
      await _tap(tester, find.byKey(const ValueKey('onboarding-sign-in')));
      await tester.runAsync(
        () => account.signIn(email: 'someone@example.com', password: 'x'),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const ValueKey('sign-in-later')));
      expect(find.text('Write without limits'), findsNothing);
      expect(find.text('Make it yours'), findsOneWidget);

      // Signing in from Pro's own press comes straight back to Pro.
      await tester.runAsync(account.signOut);
      await tester.pumpAndSettle();
      for (
        var i = 0;
        i < 6 && find.text('Write without limits').evaluate().isEmpty;
        i++
      ) {
        await _onward(tester);
      }
      expect(find.text('Write without limits'), findsOneWidget);
      await _tap(tester, buy);
      expect(find.text('Your notes, everywhere'), findsOneWidget);
      await tester.runAsync(
        () => account.signIn(email: 'someone@example.com', password: 'x'),
      );
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const ValueKey('sign-in-later')));
      expect(find.text('Write without limits'), findsOneWidget);
    }, timeout: const Timeout(Duration(minutes: 2)));
  });

  group('motion', () {
    testWidgets('the welcome total counts up once, then rests at 22.89', (
      tester,
    ) async {
      await _launch(tester, MemoryStore(), settle: false);
      await tester.pump(const Duration(milliseconds: 800));
      final mid = _totals(tester).single;
      expect(mid, greaterThan(0));
      expect(mid, lessThan(welcomeNoteTotal));

      await tester.pumpAndSettle();
      expect(_totals(tester).single, welcomeNoteTotal);
      expect(_transforms(tester).every((m) => m.isIdentity()), isTrue);
      expect(
        tester.binding.hasScheduledFrame,
        isFalse,
        reason: 'nothing loops',
      );
    });

    testWidgets('a step change slides in from the side and stretches its dot', (
      tester,
    ) async {
      await _launch(tester, MemoryStore());
      double dot(int i) =>
          tester.getSize(find.byKey(ValueKey('onboarding-dot-$i'))).width;
      final small = dot(1);

      await tester.tap(_primary);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 160));
      final moving = tester
          .widgetList<Transform>(
            find.ancestor(
              of: find.text('Make it yours'),
              matching: find.byType(Transform),
            ),
          )
          .map((t) => t.transform.getTranslation().x)
          .where((x) => x != 0);
      expect(
        moving.single,
        greaterThan(0),
        reason: 'forward comes from the right',
      );
      expect(dot(1), greaterThan(small));
      expect(dot(1), lessThan(dot(0) + 10));

      await tester.pumpAndSettle();
      expect(dot(1) - dot(0), 10, reason: '16 points against 6');
      expect(
        tester
            .widgetList<Transform>(
              find.ancestor(
                of: find.text('Make it yours'),
                matching: find.byType(Transform),
              ),
            )
            .every((t) => t.transform.getTranslation().x == 0),
        isTrue,
      );
    });

    testWidgets('the step leaving fades out as it was, without replaying', (
      tester,
    ) async {
      await _launch(tester, MemoryStore());
      final leaving = tester.state(find.byType(OnboardingVisual));
      await tester.tap(_primary);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        tester.stateList(find.byType(OnboardingVisual)),
        contains(leaving),
      );
      expect(_totals(tester), contains(welcomeNoteTotal));
    });

    testWidgets(
      'Reduce Motion shows the finished picture with nothing moving',
      (tester) async {
        await _launch(tester, MemoryStore(), reduceMotion: true, settle: false);
        await tester.pump();
        expect(_totals(tester).single, welcomeNoteTotal);
        expect(_transforms(tester).every((m) => m.isIdentity()), isTrue);

        await tester.pumpAndSettle();
        await tester.tap(_primary);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(
          tester
              .widgetList<Transform>(
                find.ancestor(
                  of: find.text('Make it yours'),
                  matching: find.byType(Transform),
                ),
              )
              .every((t) => t.transform.getTranslation().x == 0),
          isTrue,
          reason: 'a crossfade, with no slide',
        );
      },
    );
  });

  group('the dialogs the steps open', () {
    Future<void> toImport(WidgetTester tester) async {
      await _tap(tester, _primary);
      await _tap(tester, _primary);
      expect(find.text('Bring your notes'), findsOneWidget);
      await _tap(tester, find.text('Choose an app…'));
      expect(find.byType(ImportNotes), findsOneWidget);
    }

    void expectStillOnImport(WidgetTester tester) {
      expect(find.byType(ImportNotes), findsNothing);
      expect(_flow, findsOneWidget, reason: 'Esc closes only the dialog');
      expect(find.text('Bring your notes'), findsOneWidget);
      expect(find.text('You’re all set'), findsNothing);
      expect(find.byKey(const ValueKey('onboarding-not-now')), findsOneWidget);
    }

    testWidgets('Esc on Import closes it and stays on the same step', (
      tester,
    ) async {
      final store = MemoryStore();
      await _launch(tester, store);
      await toImport(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expectStillOnImport(tester);
      expect(store.data[Onboarding.setupKey], isFalse);

      await _tap(tester, find.text('Choose an app…'));
      expect(find.byType(ImportNotes), findsOneWidget, reason: 'and reopens');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expectStillOnImport(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_flow, findsNothing, reason: 'the next Esc is onboarding’s own');
    });

    testWidgets('closing Import with its own close button stays too', (
      tester,
    ) async {
      await _launch(tester, MemoryStore());
      await toImport(tester);
      await _tap(tester, find.byKey(const ValueKey('import-close')));
      expectStillOnImport(tester);
    });

    testWidgets('Esc and Back on a phone’s Import sheet stay on the step', (
      tester,
    ) async {
      final store = MemoryStore();
      await _launch(
        tester,
        store,
        size: _iPhone,
        platform: TargetPlatform.iOS,
        account: _signedOut(store, purchases: FakePurchaseStore()),
      );
      await _tap(tester, _primary);
      await _tap(tester, _primary);
      expect(find.text('Bring your notes'), findsOneWidget);

      await _tap(tester, find.text('Choose an app…'));
      expect(find.byType(ImportNotes), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(_flow, findsOneWidget);
      expect(find.text('You’re all set'), findsNothing);
      if (find.byType(ImportNotes).evaluate().isNotEmpty) {
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
      }
      expectStillOnImport(tester);

      await _tap(tester, find.text('Choose an app…'));
      expect(find.byType(ImportNotes), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expectStillOnImport(tester);
    });

    testWidgets(
      'Import’s Pro page signs in through the steps’ own Sign in, and back',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final store = MemoryStore();
        final notes = NotesStore(store);
        await notes.load();
        Future<void> Function()? signIn;
        var opened = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: KapyTheme.dark(),
            home: OnboardingFlow(
              prefs: LayoutPrefs(store),
              account: signedOutAccount(store, notes),
              onFinish: () {},
              onImport: (context) async {
                opened++;
                signIn = OnboardingFlow.signInFrom(context);
                await showDialog<void>(
                  context: context,
                  builder: (_) => const Text('Importing'),
                );
                return false;
              },
            ),
          ),
        );
        await _tap(tester, _primary);
        await _tap(tester, _primary);
        await _tap(tester, find.text('Choose an app…'));
        expect(find.text('Importing'), findsOneWidget);
        expect(signIn, isNotNull);

        var done = false;
        unawaited(signIn!().then((_) => done = true));
        await tester.pumpAndSettle();
        expect(find.text('Importing'), findsNothing, reason: 'Import closes');
        expect(find.text('Your notes, everywhere'), findsOneWidget);
        expect(done, isFalse);

        // Leaving Sign in instead lands back on Import, as it was.
        await _tap(tester, find.byKey(const ValueKey('link-back')));
        expect(done, isTrue);
        expect(find.text('Bring your notes'), findsOneWidget);
        expect(opened, 1, reason: 'still signed out, so nothing reopens');
      },
    );

    testWidgets(
      'signed in from Import’s Pro page, Import opens again over the steps',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final store = MemoryStore();
        final notes = NotesStore(store);
        await notes.load();
        final account = signedOutAccount(store, notes);
        await tester.runAsync(account.restore);
        Future<void> Function()? signIn;
        var opened = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: KapyTheme.dark(),
            home: OnboardingFlow(
              prefs: LayoutPrefs(store),
              account: account,
              onFinish: () {},
              onImport: (context) async {
                opened++;
                signIn = OnboardingFlow.signInFrom(context);
                await showDialog<void>(
                  context: context,
                  builder: (_) => const Text('Importing'),
                );
                return false;
              },
            ),
          ),
        );
        await _tap(tester, _primary);
        await _tap(tester, _primary);
        await _tap(tester, find.text('Choose an app…'));
        var done = false;
        unawaited(signIn!().then((_) => done = true));
        await tester.pumpAndSettle();
        expect(find.text('Your notes, everywhere'), findsOneWidget);

        await tester.runAsync(
          () => account.signIn(email: 'someone@example.com', password: 'x'),
        );
        await tester.pumpAndSettle();
        await _tap(tester, find.byKey(const ValueKey('sign-in-later')));
        expect(done, isTrue);
        expect(opened, 2, reason: 'signed in now, so Import opens again');
        expect(find.text('Importing'), findsOneWidget);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    testWidgets('outside the steps there is no steps’ Sign in', (tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (value) {
              context = value;
              return const SizedBox();
            },
          ),
        ),
      );
      expect(OnboardingFlow.signInFrom(context), isNull);
    });

    testWidgets('only Done on Import moves on to the next step', (
      tester,
    ) async {
      var result = false;
      var opened = 0;
      tester.view.physicalSize = const Size(1200, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final store = MemoryStore();
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: OnboardingFlow(
            prefs: LayoutPrefs(store),
            onFinish: () {},
            onImport: (_) async {
              opened++;
              return result;
            },
          ),
        ),
      );
      await _tap(tester, _primary);
      await _tap(tester, _primary);
      await _tap(tester, find.text('Choose an app…'));
      expect(opened, 1);
      expect(find.text('Bring your notes'), findsOneWidget);

      result = true;
      await _tap(tester, find.text('Choose an app…'));
      expect(opened, 2);
      expect(
        find.byKey(const ValueKey('onboarding-check-in-time')),
        findsOneWidget,
      );
    });
  });

  group('Back on the last step', () {
    testWidgets('a phone has it, and the system’s back takes it too', (
      tester,
    ) async {
      final store = MemoryStore();
      await _launch(
        tester,
        store,
        size: _iPhone,
        platform: TargetPlatform.iOS,
        account: _signedOut(store, purchases: FakePurchaseStore()),
      );
      while (find.text('You’re all set').evaluate().isEmpty) {
        await _onward(tester);
      }
      expect(find.byKey(const ValueKey('onboarding-skip')), findsNothing);
      expect(find.byKey(const ValueKey('onboarding-back')), findsOneWidget);

      await _tap(tester, find.byKey(const ValueKey('onboarding-back')));
      expect(find.text('You’re all set'), findsNothing);
      expect(_flow, findsOneWidget);

      await _onward(tester);
      expect(find.text('You’re all set'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(_flow, findsOneWidget, reason: 'back is a step, not the end');
      expect(find.text('You’re all set'), findsNothing);
    });

    testWidgets('the short version’s last step has it too', (tester) async {
      final store = MemoryStore();
      await _launch(
        tester,
        store,
        account: _signedOut(store),
        signedIn: true,
        kapyAi: FakeKapyAi(),
      );
      while (find.text('Welcome back').evaluate().isEmpty) {
        await _onward(tester);
      }
      expect(find.byKey(const ValueKey('onboarding-back')), findsOneWidget);
      await _tap(tester, find.byKey(const ValueKey('onboarding-back')));
      expect(find.text('Welcome back'), findsNothing);
    });
  });

  // KAP-885: Skip ends the steps for good, so Settings › About plays them
  // again.
  group('Replay intro', () {
    testWidgets('plays every step again from About, and undoes nothing', (
      tester,
    ) async {
      final store = MemoryStore();
      store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
      store.data[Onboarding.setupKey] = true;
      final available = kapyAiAvailable;
      kapyAiAvailable = true;
      addTearDown(() => kapyAiAvailable = available);
      final ai = FakeKapyAi();
      final prefs = await _launch(
        tester,
        store,
        account: _signedOut(store),
        signedIn: true,
        kapyAi: ai,
        updates: UpdateChecker(
          store,
          client: MockClient((_) async => throw StateError('no network')),
          packageInfo: PackageInfo(
            appName: 'Kapy Notes',
            packageName: 'com.kapybara.kapynotes',
            version: '1.0.0',
            buildNumber: '1',
          ),
        ),
      );
      expect(_flow, findsNothing, reason: 'set up already');
      prefs.theme = AppTheme.fjord;
      await tester.pumpAndSettle();
      final notesBefore = store.data['notes.v2'];

      await openSettings(tester, section: SettingsSection.about);
      await _tap(tester, find.byKey(const ValueKey('replay-intro')));
      expect(_flow, findsOneWidget);
      expect(find.byType(SettingsDialog), findsNothing);
      expect(
        find.descendant(
          of: _flow,
          matching: find.text('Welcome to Kapy Notes'),
        ),
        findsWidgets,
      );
      expect(
        _dots(tester),
        7,
        reason:
            'Welcome, Make it yours, Import, Kapy AI, How was your day, Pro, '
            'Done',
      );

      await _tap(tester, _primary);
      expect(find.text('Make it yours'), findsOneWidget);
      expect(prefs.theme, AppTheme.fjord, reason: 'shown as it is');
      await _onward(tester);
      expect(find.text('Bring your notes'), findsOneWidget);
      await _onward(tester);
      expect(find.text('Ask your notes'), findsOneWidget);
      await _onward(tester);
      expect(
        find.byKey(const ValueKey('onboarding-check-in-time')),
        findsOneWidget,
      );
      await _onward(tester);
      expect(find.text('Write without limits'), findsOneWidget);
      await _onward(tester);
      expect(find.text('You’re all set'), findsOneWidget);
      expect(
        find.text('You can change any of this in Settings.'),
        findsOneWidget,
      );
      await _tap(tester, _primary);

      expect(_flow, findsNothing);
      expect(prefs.theme, AppTheme.fjord);
      expect(ai.enabled, isTrue);
      expect(store.data[Onboarding.setupKey], isTrue);
      expect(prefs.checkIn.isOn, isFalse, reason: 'Not now turns nothing on');
      expect(store.data['notes.v2'], notesBefore, reason: 'no welcome note');
    });

    testWidgets('Skip on its second step still ends it at once', (
      tester,
    ) async {
      final store = MemoryStore();
      store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
      store.data[Onboarding.setupKey] = true;
      await _launch(
        tester,
        store,
        updates: UpdateChecker(
          store,
          client: MockClient((_) async => throw StateError('no network')),
          packageInfo: PackageInfo(
            appName: 'Kapy Notes',
            packageName: 'com.kapybara.kapynotes',
            version: '1.0.0',
            buildNumber: '1',
          ),
        ),
      );
      await openSettings(tester, section: SettingsSection.about);
      await _tap(tester, find.byKey(const ValueKey('replay-intro')));
      await _tap(tester, _primary);
      await _skip(tester);
      expect(_flow, findsNothing);
      expect(store.data[Onboarding.setupKey], isTrue);
    });
  });

  group('Skip on a phone', () {
    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      for (final scale in [1.0, 1.15, 1.3, 2.0]) {
        testWidgets(
          '${platform.name} shows the whole word at text scale $scale',
          (tester) async {
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
            await _launch(
              tester,
              MemoryStore(),
              size: _iPhone,
              platform: platform,
            );
            final skip = find.byKey(const ValueKey('onboarding-skip'));
            final word = tester.renderObject<RenderParagraph>(
              find.descendant(of: skip, matching: find.text('Skip')),
            );
            expect(
              word.size.width,
              greaterThanOrEqualTo(word.getMaxIntrinsicWidth(double.infinity)),
              reason: 'the label is drawn at its own width, not cut to a box',
            );
            expect(word.didExceedMaxLines, isFalse);

            final button = tester.getRect(skip);
            expect(
              button.right,
              _iPhone.width - 8,
              reason: 'it keeps its place',
            );
            expect(button.height, greaterThanOrEqualTo(40));
            expect(button.width, greaterThanOrEqualTo(48));
            expect(
              tester
                  .getRect(find.byKey(const ValueKey('onboarding-dot-0')))
                  .right,
              lessThan(button.left),
              reason: 'the dots stay clear of it',
            );
          },
        );
      }
    }
  });
}

class _NoTerms implements PlanTermsApi {
  @override
  Future<PlanTermsAnswer> fetch() => Completer<PlanTermsAnswer>().future;
}

/// A login item that answers from memory, as the runner would.
class _LoginItemIntegration extends DesktopIntegration {
  _LoginItemIntegration(LayoutPrefs prefs, {required this.supported})
    : super(layoutPrefs: prefs);

  final bool supported;
  bool enabled = true;

  @override
  bool get loginItemSupported => supported;

  @override
  bool get loginItemEnabled => enabled;

  @override
  Future<String?> setLoginItemEnabled(bool value) async {
    enabled = value;
    notifyListeners();
    return null;
  }
}
