import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/billing/billing_api.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/billing/entitlements.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/billing/pro_sheet.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_picker.dart';
import 'package:kapy_notes/ui/store_rating_scope.dart';

import 'billing_fakes.dart';
import '../fake_kapy_ai.dart';
import '../support/store_rating.dart';
import '../test_fonts.dart';

class _Session extends ChangeNotifier {
  String? userId;
  void signIn(String id) {
    userId = id;
    notifyListeners();
  }

  void signOut() {
    userId = null;
    notifyListeners();
  }
}

void main() {
  late _Session session;
  late FakeBillingApi api;
  late FakePurchaseStore store;
  late Billing billing;
  late List<Uri> openedCheckouts;

  setUpAll(loadTestFonts);

  setUp(() {
    session = _Session();
    api = FakeBillingApi();
    store = FakePurchaseStore();
    openedCheckouts = [];
    billing = Billing(
      session: session,
      userId: () => session.userId,
      token: () => session.userId == null ? null : 'token',
      api: (_) => api,
      store: store,
      launchWebCheckout: (url) async {
        openedCheckouts.add(url);
        return true;
      },
      confirmEvery: const Duration(milliseconds: 10),
      confirmFor: const Duration(milliseconds: 50),
    );
  });

  tearDown(() => billing.dispose());

  Future<void> pumpSheet(
    WidgetTester tester, {
    Size size = const Size(900, 1000),
    Brightness brightness = Brightness.dark,
    bool asSheet = false,
    TargetPlatform? platform,
    ProFocus focus = ProFocus.notes,
  }) async {
    AppPlatform.debugTargetPlatformOverride = platform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: brightness == Brightness.dark
            ? KapyTheme.dark()
            : KapyTheme.light(),
        home: Scaffold(
          body: ProSheet(billing: billing, asSheet: asSheet, focus: focus),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  FilledButton buyButton(WidgetTester tester) =>
      tester.widget<FilledButton>(find.byKey(const ValueKey('pro-buy')));

  for (final brightness in Brightness.values) {
    testWidgets('the Pro title is orange words, so it reads at 4.5:1 in '
        '${brightness.name}', (tester) async {
      await pumpSheet(tester, brightness: brightness);
      final palette = tester.element(find.text('Kapy Notes Pro')).palette;
      final ink = tester.widget<Text>(find.text('Kapy Notes Pro')).style!.color;
      expect(ink, palette.accentText);
    });
  }

  testWidgets('signed out, it sells Pro and says what needs an account', (
    tester,
  ) async {
    await pumpSheet(tester);

    // Buying is allowed with no account, because unlimited notes works
    // without one — and what does not is said before the money.
    expect(find.text('Get Pro Lifetime'), findsOneWidget);
    expect(find.text(r'$24.00'), findsOneWidget);
    expect(
      find.text(
        'Unlimited notes start on this device at once. Sign in to use Pro on '
        'your other devices too, with sync, sharing and Kapy AI Cloud.',
      ),
      findsOneWidget,
    );
    // Restoring is offered too: a wiped device unlocks its notes again.
    expect(find.byKey(const ValueKey('pro-restore')), findsOneWidget);
    expect(find.byKey(const ValueKey('pro-sign-in')), findsOneWidget);
  });

  testWidgets('it lists all of Pro: Kapy AI Cloud and recaps too', (
    tester,
  ) async {
    await pumpSheet(tester);

    expect(find.text('Unlimited notes, sync and sharing'), findsOneWidget);
    expect(find.text('Kapy AI Cloud, 500 credits a month'), findsOneWidget);
    expect(find.text('Monthly and yearly recaps'), findsOneWidget);
    expect(find.text('1 GB'), findsOneWidget);
    expect(find.text('2 hours'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('pro-benefit-voice')),
      findsNothing,
      reason: 'online voice has a row only when somebody came for it',
    );
  });

  testWidgets('bought with no account, it says where the purchase is', (
    tester,
  ) async {
    await pumpSheet(tester);
    await tester.tap(find.byKey(const ValueKey('pro-buy')));
    await tester.pump();
    await tester.pump();

    expect(store.log, contains('buy pro_lifetime as nobody'));
    expect(find.byKey(const ValueKey('pro-owned-here')), findsOneWidget);
    expect(find.textContaining('on this device'), findsWidgets);
    expect(
      find.textContaining('Sign in to use Pro on your other devices'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('pro-buy')), findsNothing);
  });

  testWidgets('a free account sees the store price and can buy', (
    tester,
  ) async {
    session.signIn('user-1');
    await pumpSheet(tester);

    expect(find.text('Get Pro Lifetime'), findsOneWidget);
    expect(find.text(r'$24.00'), findsOneWidget);
    expect(find.byKey(const ValueKey('pro-restore')), findsOneWidget);

    store.onBuy = () => api.answer = () => entitlementsFor(pro: true);
    await tester.tap(find.byKey(const ValueKey('pro-buy')));
    await tester.pump();
    await tester.pump();

    expect(store.log, contains('buy pro_lifetime as user-1'));
    expect(find.text('Pro Lifetime is yours. Thank you.'), findsOneWidget);
    expect(
      find.textContaining('Pro Lifetime is on this account'),
      findsOneWidget,
    );
    // Bought, so the buy button gives way to the packs.
    expect(find.byKey(const ValueKey('pro-buy')), findsNothing);
    expect(find.byKey(const ValueKey('pro-pack-voice_1000')), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('desktop opens web checkout and never offers mobile packs', (
    tester,
  ) async {
    store.supported = false;
    session.signIn('user-1');
    await pumpSheet(tester, platform: TargetPlatform.macOS);

    expect(find.text('Price shown\nat checkout'), findsOneWidget);
    expect(find.text('Secure web checkout. No subscription.'), findsOneWidget);
    expect(find.byKey(const ValueKey('pro-restore')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('pro-buy')));
    await tester.pumpAndSettle();

    expect(openedCheckouts, [api.checkoutUrl]);
    expect(
      find.textContaining('Finish the purchase in your browser'),
      findsOneWidget,
    );

    api.answer = () => entitlementsFor(pro: true);
    await billing.refresh();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pro-pack-storage_5gb')), findsNothing);
    expect(find.byKey(const ValueKey('pro-pack-voice_1000')), findsNothing);
  });

  testWidgets("the Mac App Store's copy sells through Apple, as an iPhone "
      'does, in the desktop layout', (tester) async {
    AppPlatform.debugIsMacAppStoreOverride = true;
    addTearDown(() => AppPlatform.debugIsMacAppStoreOverride = null);
    await pumpSheet(tester, platform: TargetPlatform.macOS);

    expect(find.text('Get Pro Lifetime'), findsOneWidget);
    expect(find.text(r'$24.00'), findsOneWidget);
    expect(
      find.textContaining('Unlimited notes start on this device at once.'),
      findsOneWidget,
    );
    expect(find.text('No subscription. Lifetime updates included.'), findsOne);
    expect(
      find.textContaining('Paid once through your Apple Account.'),
      findsOne,
    );
    expect(find.byKey(const ValueKey('pro-restore')), findsOneWidget);
    expect(find.byKey(const ValueKey('pro-sign-in')), findsOneWidget);
    expect(find.byKey(const ValueKey('pro-trial-offer')), findsNothing);
    expect(find.textContaining('browser'), findsNothing);
    expect(find.textContaining('web'), findsNothing);
    expect(find.textContaining('checkout'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('pro-buy')));
    await tester.pump();
    await tester.pump();
    expect(store.log, contains('buy pro_lifetime as nobody'));
    expect(openedCheckouts, isEmpty);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('desktop asks a signed-out person to sign in before checkout', (
    tester,
  ) async {
    store.supported = false;
    await pumpSheet(tester, platform: TargetPlatform.windows);

    expect(find.text('Sign in to buy on the web'), findsOneWidget);
    expect(
      find.textContaining(
        'Sign in to use Pro on your other devices too. Payment',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('Unlimited notes start on this device'),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('pro-restore')), findsNothing);
    // The offer's own button signs in, so there is no second one under it.
    expect(find.byKey(const ValueKey('pro-sign-in')), findsNothing);
  });

  testWidgets('the button waits for a price rather than guessing one', (
    tester,
  ) async {
    store.offerList = const [];
    session.signIn('user-1');
    await pumpSheet(tester);

    expect(buyButton(tester).onPressed, isNull);
    expect(find.text('No answer from the App Store.'), findsOneWidget);
    expect(find.byKey(const ValueKey('pro-offers-retry')), findsOneWidget);
  });

  testWidgets(
    'while the limits are off it says sync and sharing are everyone’s',
    (tester) async {
      session.signIn('user-1');
      await pumpSheet(tester);

      expect(find.textContaining('Included for now'), findsOneWidget);
    },
  );

  testWidgets('a trial says what is left of it, and that it ends by itself', (
    tester,
  ) async {
    api.answer = () => trialFor(const Duration(days: 5, hours: 1));
    session.signIn('user-1');
    await pumpSheet(tester);

    expect(find.byKey(const ValueKey('pro-trial')), findsOneWidget);
    expect(find.textContaining('6 days left'), findsOneWidget);
    expect(find.textContaining('will not be charged'), findsOneWidget);
    // Not the everyone line: during a trial, sync is on because of the trial.
    expect(find.textContaining('Included for now'), findsNothing);
    expect(find.textContaining('Included during your trial'), findsOneWidget);
    // Pro Lifetime is still the thing to buy, and no pack is: one bought
    // during a trial would be stranded on Free when the trial ended.
    expect(find.byKey(const ValueKey('pro-buy')), findsOneWidget);
    expect(find.byKey(const ValueKey('pro-pack-storage_5gb')), findsNothing);
    expect(find.byKey(const ValueKey('pro-pack-voice_1000')), findsNothing);
    // Which also stops the timer waiting for the trial to end.
    session.signOut();
  });

  testWidgets('after the trial it says what Pro would give back', (
    tester,
  ) async {
    api.answer = afterTrial;
    session.signIn('user-1');
    await pumpSheet(tester);

    expect(find.byKey(const ValueKey('pro-trial')), findsNothing);
    expect(find.textContaining('Write unlimited notes'), findsOneWidget);
  });

  testWidgets('a Pro account at the storage cap cannot buy more storage', (
    tester,
  ) async {
    api.answer = () => entitlementsFor(
      pro: true,
      storageBytes: proStorageBytes + maxBonusStorageBytes,
    );
    session.signIn('user-1');
    await pumpSheet(tester);

    final storage = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('pro-pack-storage_5gb')),
    );
    final voice = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('pro-pack-voice_1000')),
    );
    expect(storage.onPressed, isNull);
    expect(voice.onPressed, isNotNull);
    expect(
      find.text('Your account has reached its storage limit.'),
      findsOneWidget,
    );
  });

  testWidgets('a payment the server has not heard of stays on screen', (
    tester,
  ) async {
    session.signIn('user-1');
    await pumpSheet(tester);

    await tester.tap(find.byKey(const ValueKey('pro-buy')));
    await tester.pumpAndSettle();

    expect(billing.activity, BillingActivity.idle);
    expect(find.textContaining('payment has gone through'), findsOneWidget);
    expect(find.text('Pro Lifetime is yours. Thank you.'), findsNothing);
  });

  testWidgets('the compact phone layout keeps the offer immediately visible', (
    tester,
  ) async {
    session.signIn('user-1');
    await pumpSheet(
      tester,
      size: const Size(328, 712),
      brightness: Brightness.light,
      asSheet: true,
      platform: TargetPlatform.iOS,
    );

    expect(tester.takeException(), isNull);
    expect(find.text('Write without limits.'), findsOneWidget);
    expect(find.byKey(const ValueKey('pro-price')), findsOneWidget);
    expect(
      tester.getRect(find.byKey(const ValueKey('pro-buy'))).bottom,
      lessThan(520),
    );
  });

  testWidgets('phone Pro sheet golden', (tester) async {
    session.signIn('user-1');
    await pumpSheet(
      tester,
      size: const Size(328, 712),
      brightness: Brightness.light,
      asSheet: true,
      platform: TargetPlatform.iOS,
    );

    await expectLater(
      find.byType(ProSheet),
      matchesGoldenFile('goldens/pro_sheet_phone_light.png'),
    );

    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -430),
    );
    await tester.pumpAndSettle();
    await expectLater(
      find.byType(ProSheet),
      matchesGoldenFile('goldens/pro_sheet_phone_light_details.png'),
    );
  });

  testWidgets('phone Pro sheet golden, opened from Voice (KAP-977)', (
    tester,
  ) async {
    session.signIn('user-1');
    await pumpSheet(
      tester,
      size: const Size(328, 712),
      brightness: Brightness.light,
      asSheet: true,
      platform: TargetPlatform.iOS,
      focus: ProFocus.voice,
    );
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -430),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('pro-benefit-voice')), findsOneWidget);
    await expectLater(
      find.byType(ProSheet),
      matchesGoldenFile('goldens/pro_sheet_phone_light_voice.png'),
    );
  });

  group('signing in from the sheet', () {
    late int signIns;

    /// A page with a button that opens the sheet, as the note limit, Kapy AI
    /// and Import do. [signIn] stands for Settings › Account: [signsIn] says
    /// whether the person finishes signing in there or closes it.
    Future<void> pumpHost(
      WidgetTester tester, {
      required TargetPlatform platform,
      bool signsIn = true,
      bool withSignIn = true,
    }) async {
      signIns = 0;
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(900, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      Future<void> signIn() async {
        signIns++;
        if (signsIn) session.signIn('user-1');
      }

      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showProSheet(
                  context,
                  billing: billing,
                  signIn: withSignIn ? signIn : null,
                ),
                child: const Text('Where they started'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Where they started'));
      await tester.pumpAndSettle();
      expect(find.byType(ProSheet), findsOneWidget);
    }

    testWidgets(
      'on a computer the offer opens sign-in, and signed in it is back with '
      'buying one tap away',
      (tester) async {
        store.supported = false;
        await pumpHost(tester, platform: TargetPlatform.macOS);

        await tester.tap(find.text('Sign in to buy on the web'));
        await tester.pumpAndSettle();

        expect(signIns, 1);
        expect(find.byType(ProSheet), findsOneWidget);
        expect(find.text('Sign in to buy on the web'), findsNothing);
        expect(buyButton(tester).onPressed, isNotNull);
        expect(find.text('Get Pro Lifetime'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('pro-buy')));
        await tester.pump();
        await tester.pump();
        expect(api.checkoutCalls, 1);
        expect(openedCheckouts, [api.checkoutUrl]);
        await tester.pump(const Duration(seconds: 1));
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );

    testWidgets(
      'signed in from the page Kapy AI Cloud opened, to an account that has '
      'Pro, Kapy AI Cloud is the picked model once it closes (KAP-976)',
      (tester) async {
        store.supported = false;
        api.answer = () => entitlementsFor(pro: true);
        final ai = _BillingKapyAi(billing);
        final picked = <KapyModel>[];
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        tester.view.physicalSize = const Size(900, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: KapyTheme.dark(),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => upgradeToCloud(
                    ai,
                    () => showProSheet(
                      context,
                      billing: billing,
                      signIn: () async => session.signIn('user-1'),
                    ),
                    picked.add,
                    mounted: () => context.mounted,
                  ),
                  child: const Text('Kapy AI Cloud'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Kapy AI Cloud'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sign in to buy on the web'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('pro-owned')), findsOneWidget);
        expect(picked, isEmpty, reason: 'the page is still open');

        await tester.tapAt(const Offset(4, 4));
        await tester.pumpAndSettle();
        expect(find.byType(ProSheet), findsNothing);
        expect(billing.hasPro, isTrue);
        expect(picked, [KapyModel.cloud]);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );

    testWidgets('closing sign-in puts them back where they started', (
      tester,
    ) async {
      store.supported = false;
      await pumpHost(tester, platform: TargetPlatform.macOS, signsIn: false);

      await tester.tap(find.text('Sign in to buy on the web'));
      await tester.pumpAndSettle();

      expect(signIns, 1);
      expect(find.byType(ProSheet), findsNothing);
      expect(find.text('Where they started'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets(
      'on a phone Sign in first does the same, and the price comes back for '
      'the account',
      (tester) async {
        await pumpHost(tester, platform: TargetPlatform.iOS);

        await tester.tap(find.byKey(const ValueKey('pro-sign-in')));
        await tester.pumpAndSettle();

        expect(signIns, 1);
        expect(find.byType(ProSheet), findsOneWidget);
        expect(find.byKey(const ValueKey('pro-sign-in')), findsNothing);
        // Signing in clears what the store offered nobody; the sheet asks
        // again as the account.
        expect(store.log, contains('offers as user-1'));
        expect(find.text(r'$24.00'), findsOneWidget);
        expect(buyButton(tester).onPressed, isNotNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets('with Pro already on the phone, Sign in does the same', (
      tester,
    ) async {
      await pumpHost(tester, platform: TargetPlatform.iOS);
      await tester.tap(find.byKey(const ValueKey('pro-buy')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pro-owned-here')), findsOneWidget);

      // Pro bought with no account joins the account on signing in.
      api.answer = () => entitlementsFor(pro: true);
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();

      expect(signIns, 1);
      expect(find.byKey(const ValueKey('pro-owned')), findsOneWidget);
      expect(find.byKey(const ValueKey('pro-price')), findsNothing);
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('a new account says its trial has started, and still sells', (
      tester,
    ) async {
      store.supported = false;
      api.answer = () => trialFor(const Duration(days: 13, hours: 23));
      await pumpHost(tester, platform: TargetPlatform.macOS);

      await tester.tap(find.text('Sign in to buy on the web'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('pro-trial')), findsOneWidget);
      expect(find.textContaining('14 days left'), findsOneWidget);
      expect(find.text('Get Pro Lifetime'), findsOneWidget);
      expect(buyButton(tester).onPressed, isNotNull);
      session.signOut();
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets(
      'an account that already has Pro sees that, never a price, even before '
      'the server answers',
      (tester) async {
        final answer = Completer<void>();
        final held = _HeldBillingApi(answer.future)
          ..answer = () => entitlementsFor(pro: true);
        billing.dispose();
        billing = Billing(
          session: session,
          userId: () => session.userId,
          token: () => session.userId == null ? null : 'token',
          api: (_) => held,
          store: store,
        );
        await pumpHost(tester, platform: TargetPlatform.iOS);

        await tester.tap(find.byKey(const ValueKey('pro-sign-in')));
        // Not settled: the wait turns until the answer comes.
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 300));
        }

        expect(find.byKey(const ValueKey('pro-checking')), findsOneWidget);
        expect(find.byKey(const ValueKey('pro-price')), findsNothing);
        expect(find.byKey(const ValueKey('pro-buy')), findsNothing);
        // As tall as the offer it stands in for, so the sheet holds still.
        expect(
          tester.getSize(find.byKey(const ValueKey('pro-checking'))).height,
          greaterThanOrEqualTo(182),
        );

        answer.complete();
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('pro-checking')), findsNothing);
        expect(find.byKey(const ValueKey('pro-owned')), findsOneWidget);
        expect(find.byKey(const ValueKey('pro-price')), findsNothing);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets(
      'with no answer at all from the server, not even from claiming earlier '
      'purchases, the offer stands rather than waiting',
      (tester) async {
        api
          ..entitlementsFailure = StateError('offline')
          ..adoptFailure = StateError('offline');
        await pumpHost(tester, platform: TargetPlatform.iOS);

        await tester.tap(find.byKey(const ValueKey('pro-sign-in')));
        await tester.pumpAndSettle();

        expect(billing.entitlements, isNull);
        expect(find.byKey(const ValueKey('pro-checking')), findsNothing);
        expect(find.text(r'$24.00'), findsOneWidget);
        expect(buyButton(tester).onPressed, isNotNull);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets(
      'on a phone the rating request waits through sign-in and the sheet '
      'coming back',
      (tester) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        final rating = ToldRating();
        addTearDown(rating.dispose);
        var signIns = 0;
        await tester.pumpWidget(
          StoreRatingScope(
            rating: rating,
            child: MaterialApp(
              theme: KapyTheme.dark(),
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showProSheet(
                      context,
                      billing: billing,
                      signIn: () async {
                        signIns++;
                        session.signIn('user-1');
                      },
                    ),
                    child: const Text('Where they started'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Where they started'));
        await tester.pumpAndSettle();
        expect(rating.told, ['hold']);

        await tester.tap(find.byKey(const ValueKey('pro-sign-in')));
        await tester.pumpAndSettle();

        expect(signIns, 1);
        expect(find.byType(ProSheet), findsOneWidget);
        // Opened twice, about paying both times: each holds the request back.
        expect(rating.told, ['hold', 'hold']);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );

    testWidgets(
      'from Settings, where the sign-in form is right behind, it just closes',
      (tester) async {
        await pumpHost(tester, platform: TargetPlatform.iOS, withSignIn: false);

        await tester.tap(find.byKey(const ValueKey('pro-sign-in')));
        await tester.pumpAndSettle();

        expect(find.byType(ProSheet), findsNothing);
        expect(signIns, 0);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  });
}

/// The server's answer, held back until [hold] completes.
class _HeldBillingApi extends FakeBillingApi {
  _HeldBillingApi(this.hold);

  final Future<void> hold;

  @override
  Future<Entitlements> entitlements() async {
    await hold;
    return super.entitlements();
  }

  @override
  Future<AdoptedPurchases> adopt() async {
    await hold;
    return super.adopt();
  }
}

/// Kapy AI with Pro as the app reads it: from [billing].
class _BillingKapyAi extends FakeKapyAi {
  _BillingKapyAi(this.billing);

  final Billing billing;

  @override
  bool get isPro => billing.hasPro;
}
