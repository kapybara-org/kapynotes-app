import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:kapy_notes/ai/talk/platform_talk_audio.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/billing/entitlements.dart';
import 'package:kapy_notes/billing/plan_terms.dart';
import 'package:kapy_notes/billing/purchase_store.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/sync/sync_api.dart';
import 'package:kapy_notes/ui/billing/pro_sheet.dart';
import 'package:kapy_notes/ui/billing/talk_time_format.dart';
import 'package:kapy_notes/ui/billing/talk_time_ruler.dart';
import 'package:kapy_notes/ui/billing/talk_time_sheet.dart';
import 'package:material_ui/material_ui.dart';

import 'billing_fakes.dart';

final _phone = TargetPlatformVariant.only(TargetPlatform.iOS);
final _computer = TargetPlatformVariant.only(TargetPlatform.macOS);
final _windows = TargetPlatformVariant.only(TargetPlatform.windows);

void main() {
  late FakeSession session;
  late FakeBillingApi api;
  late FakePurchaseStore store;
  late LocalStore cache;
  late FakePlanTermsApi termsApi;
  late PlanTerms terms;
  late Billing billing;
  late List<Uri> opened;

  /// What the sheet returned, each time it closed.
  late List<TalkTime?> results;

  setUp(() {
    session = FakeSession();
    api = FakeBillingApi()..answer = proWithTalk;
    store = FakePurchaseStore()..offerList = talkOffers();
    cache = memoryStore();
    termsApi = FakePlanTermsApi(talkPrices: talkWebPrices());
    terms = termsFor(termsApi);
    opened = [];
    results = [];
  });

  Billing build() => Billing(
    session: session,
    userId: () => session.userId,
    token: () => session.userId == null ? null : 'token',
    api: (_) => api,
    store: store,
    cache: cache,
    terms: terms,
    launchWebCheckout: (url) async {
      opened.add(url);
      return true;
    },
    confirmEvery: const Duration(milliseconds: 10),
    confirmFor: const Duration(milliseconds: 50),
  );

  Future<void> openSheet(WidgetTester tester) async {
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  /// Signs in, then pumps a page whose button opens the sheet.
  Future<void> pumpPage(
    WidgetTester tester, {
    Size size = const Size(375, 812),
    Brightness brightness = Brightness.light,
    double textScale = 1,
    TalkTimeFrom from = TalkTimeFrom.settings,
    bool open = true,
    bool reduceMotion = true,
  }) async {
    final platform = debugDefaultTargetPlatformOverride;
    AppPlatform.debugTargetPlatformOverride = platform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    if (platform == TargetPlatform.macOS ||
        platform == TargetPlatform.windows) {
      store.supported = false;
    }
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    billing = build();
    addTearDown(() => billing.dispose());
    session.signIn('user-1');
    await tester.pumpWidget(
      MaterialApp(
        theme: brightness == Brightness.dark
            ? KapyTheme.dark()
            : KapyTheme.light(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(textScale),
            // Held still unless a test is about the motion, so waiting
            // states settle.
            disableAnimations: reduceMotion,
          ),
          child: child!,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => TextButton(
                  onPressed: () async => results.add(
                    await showTalkTimeSheet(
                      context,
                      billing: billing,
                      from: from,
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (open) await openSheet(tester);
  }

  Finder main() => find.byKey(const ValueKey('talk-main'));
  FilledButton mainButton(WidgetTester tester) =>
      tester.widget<FilledButton>(main());
  String mainLabel(WidgetTester tester) => tester
      .widgetList<Text>(
        find.descendant(of: main(), matching: find.byType(Text)),
      )
      .map((text) => text.data)
      .join();
  String length(WidgetTester tester) => tester
      .widget<Text>(find.byKey(const ValueKey('talk-length')))
      .textSpan!
      .toPlainText();
  TalkTimeRuler ruler(WidgetTester tester) =>
      tester.widget<TalkTimeRuler>(find.byType(TalkTimeRuler));
  Finder line() => find.byKey(const ValueKey('talk-line'));

  group('choosing', () {
    testWidgets('opens on 5 h, with the store’s price on the button', (
      tester,
    ) async {
      await pumpPage(tester);

      expect(find.text('Add talk time'), findsOneWidget);
      expect(find.text('0 min left'), findsOneWidget);
      expect(length(tester), '5 h');
      expect(mainLabel(tester), r'Buy for $9.99');
      expect(mainButton(tester).onPressed, isNotNull);
      expect(find.byKey(const ValueKey('talk-in-all')), findsNothing);
      expect(
        find.text('Added to the time you have, and kept until you use it.'),
        findsOneWidget,
      );
      expect(find.textContaining('month'), findsNothing);
      expect(line(), findsNothing);
      expect(find.text('Opens checkout in your browser.'), findsNothing);
      expect(tester.takeException(), isNull);
    }, variant: _phone);

    testWidgets('with time already there, the balance and the total', (
      tester,
    ) async {
      api.answer = () =>
          proWithTalk(balance: const Duration(hours: 1, minutes: 12));
      await pumpPage(tester);

      expect(find.text('1 h 12 min left'), findsOneWidget);
      expect(find.textContaining('bought'), findsNothing);
      expect(find.text('6 h 12 min in all'), findsOneWidget);
    }, variant: _phone);

    testWidgets('getting the prices: the ruler already works', (tester) async {
      store.offersGate = Completer<void>();
      await pumpPage(tester);

      expect(mainLabel(tester), 'Getting the price');
      expect(mainButton(tester).onPressed, isNull);
      expect(ruler(tester).enabled, isTrue);

      store.offersGate!.complete();
      await tester.pumpAndSettle();
      expect(mainLabel(tester), r'Buy for $9.99');
    }, variant: _phone);

    testWidgets('offline: says so, and Buy waits for the connection', (
      tester,
    ) async {
      store.offersFailure = const StoreOfflineException();
      await pumpPage(tester);

      expect(find.text(TalkTimeSheet.offline), findsOneWidget);
      expect(mainLabel(tester), 'Buy');
      expect(mainButton(tester).onPressed, isNull);
      expect(ruler(tester).enabled, isTrue);
    }, variant: _phone);

    testWidgets('a store that answered without prices can be asked again', (
      tester,
    ) async {
      store.offersFailure = Exception('the store said no');
      await pumpPage(tester);

      expect(find.text(TalkTimeSheet.priceDidntLoad), findsOneWidget);
      expect(find.text(TalkTimeSheet.offline), findsNothing);
      expect(mainLabel(tester), 'Try again');

      store.offersFailure = null;
      await tester.tap(main());
      await tester.pumpAndSettle();
      expect(mainLabel(tester), r'Buy for $9.99');
      expect(line(), findsNothing);
    }, variant: _phone);

    testWidgets('not on sale, nothing opens', (tester) async {
      api.answer = () => entitlementsFor(pro: true);
      await pumpPage(tester);

      expect(find.byType(TalkTimeSheet), findsNothing);
      expect(results, [null]);
    }, variant: _phone);
  });

  group('buying', () {
    testWidgets('while paying, the ruler is dimmed and locked', (tester) async {
      store.buyGate = Completer<void>();
      await pumpPage(tester);
      await tester.tap(main());
      await tester.pump();

      expect(mainLabel(tester), 'Buying');
      expect(mainButton(tester).onPressed, isNull);
      expect(ruler(tester).enabled, isFalse);
      expect(
        tester
            .widget<Opacity>(
              find.descendant(
                of: find.byType(TalkTimeRuler),
                matching: find.byType(Opacity),
              ),
            )
            .opacity,
        0.35,
      );

      store.buyGate!.complete();
      await tester.pumpAndSettle();
    }, variant: _phone);

    testWidgets('bought: the new balance is the hero, then Done returns it', (
      tester,
    ) async {
      store.onBuy = () =>
          api.answer = () => proWithTalk(balance: const Duration(hours: 5));
      await pumpPage(tester);
      await tester.tap(main());
      await tester.pumpAndSettle();

      expect(find.text('5 h added'), findsOneWidget);
      expect(length(tester), '5 h');
      expect(find.text('of talk time ready'), findsOneWidget);
      expect(find.text('Kept until you use it.'), findsOneWidget);
      expect(find.textContaining('month'), findsNothing);
      expect(find.textContaining('Bought'), findsNothing);
      expect(mainLabel(tester), 'Done');

      await tester.tap(main());
      await tester.pumpAndSettle();
      expect(find.byType(TalkTimeSheet), findsNothing);
      expect(results.single?.creditSeconds, 18000);
    }, variant: _phone);

    testWidgets('bought from voice mode, it starts the talk', (tester) async {
      store.onBuy = () =>
          api.answer = () =>
              proWithTalk(balance: const Duration(hours: 5, minutes: 12));
      api.answer = () => proWithTalk(balance: const Duration(minutes: 12));
      await pumpPage(tester, from: TalkTimeFrom.usedUp);
      await tester.tap(main());
      await tester.pumpAndSettle();

      expect(length(tester), '5 h 12 min');
      expect(mainLabel(tester), 'Start talking');
    }, variant: _phone);

    testWidgets('closed with the cross after it arrived, it still returns it', (
      tester,
    ) async {
      store.onBuy = () =>
          api.answer = () => proWithTalk(balance: const Duration(hours: 5));
      await pumpPage(tester);
      await tester.tap(main());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('talk-close')));
      await tester.pumpAndSettle();

      expect(results.single?.creditSeconds, 18000);
    }, variant: _phone);

    testWidgets(
      'didn’t go through: one line, and the same button tries again',
      (tester) async {
        store.next = const PurchaseFailed('Something went wrong at the store.');
        await pumpPage(tester);
        await tester.tap(main());
        await tester.pumpAndSettle();

        expect(find.text(TalkTimeSheet.didntGoThrough), findsOneWidget);
        expect(mainLabel(tester), r'Buy for $9.99');
        expect(ruler(tester).enabled, isTrue);

        store.next = const PurchaseCompleted();
        store.onBuy = () =>
            api.answer = () => proWithTalk(balance: const Duration(hours: 5));
        await tester.tap(main());
        await tester.pumpAndSettle();
        expect(
          store.log.where((entry) => entry == 'buy talk_300 as user-1'),
          hasLength(2),
        );
        expect(find.text('5 h added'), findsOneWidget);
      },
      variant: _phone,
    );

    testWidgets('waiting for approval: says so, with Done', (tester) async {
      store.next = const PurchasePending();
      await pumpPage(tester);
      await tester.tap(main());
      await tester.pumpAndSettle();

      expect(find.text(TalkTimeSheet.waitingForApproval), findsOneWidget);
      expect(mainLabel(tester), 'Done');
      expect(ruler(tester).enabled, isFalse);

      await tester.tap(main());
      await tester.pumpAndSettle();
      expect(results, [null]);
    }, variant: _phone);

    testWidgets('paid but not here yet: says so, and turns to Bought when it '
        'arrives', (tester) async {
      await pumpPage(tester);
      await tester.tap(main());
      await tester.pumpAndSettle();

      expect(find.textContaining('payment has gone through'), findsOneWidget);
      expect(mainLabel(tester), 'Done');

      api.answer = () => proWithTalk(balance: const Duration(hours: 5));
      await billing.refresh();
      await tester.pumpAndSettle();
      expect(find.text('5 h added'), findsOneWidget);
    }, variant: _phone);

    testWidgets('cancelled says nothing', (tester) async {
      store.next = const PurchaseCancelled();
      await pumpPage(tester);
      await tester.tap(main());
      await tester.pumpAndSettle();

      expect(line(), findsNothing);
      expect(mainLabel(tester), r'Buy for $9.99');
      expect(ruler(tester).enabled, isTrue);
    }, variant: _phone);

    testWidgets('it opens on the last length bought', (tester) async {
      store.onBuy = () =>
          api.answer = () => proWithTalk(balance: const Duration(hours: 15));
      await pumpPage(tester);
      await tester.drag(find.byType(TalkTimeRuler), const Offset(-112, 0));
      await tester.pumpAndSettle();
      expect(length(tester), '15 h');
      await tester.tap(main());
      await tester.pumpAndSettle();
      await tester.tap(main());
      await tester.pumpAndSettle();

      await openSheet(tester);
      expect(length(tester), '15 h');
    }, variant: _phone);
  });

  group('trial and Free', () {
    testWidgets('on the trial with time left: what Pro gives, and See Pro', (
      tester,
    ) async {
      api.answer = () => entitlementsFor(
        talkTime: talkTimeFor(
          used: const Duration(minutes: 4),
          quota: const Duration(minutes: 10),
          pro: const Duration(hours: 3),
          period: TalkPeriod.trial,
          canBuy: false,
        ),
      );
      await pumpPage(tester);

      expect(find.text('6 min left in your trial'), findsOneWidget);
      expect(length(tester), '3 h');
      expect(find.text('with Pro'), findsOneWidget);
      expect(find.textContaining('month'), findsNothing);
      expect(
        find.text(
          'And you can buy more whenever you need it. It’s kept until you '
          'use it.',
        ),
        findsOneWidget,
      );
      expect(find.byType(TalkTimeRuler), findsNothing);
      expect(find.textContaining(r'$'), findsNothing);
      expect(mainLabel(tester), 'See Pro');
      expect(store.log.where((entry) => entry.startsWith('offers')), isEmpty);

      await tester.tap(main());
      await tester.pumpAndSettle();
      expect(find.byType(ProSheet), findsOneWidget);
    }, variant: _phone);

    testWidgets('on the trial, used up', (tester) async {
      api.answer = () => entitlementsFor(
        talkTime: talkTimeFor(
          used: const Duration(minutes: 10),
          quota: const Duration(minutes: 10),
          period: TalkPeriod.trial,
          canBuy: false,
        ),
      );
      await pumpPage(tester);
      expect(find.text('Your trial’s talk time is used up'), findsOneWidget);
      expect(find.textContaining('10 min'), findsNothing);
    }, variant: _phone);

    testWidgets('on the trial, before the server sets what Pro brings, no '
        'amount is named', (tester) async {
      api.answer = () => entitlementsFor(
        talkTime: talkTimeFor(
          used: const Duration(minutes: 4),
          quota: const Duration(minutes: 10),
          period: TalkPeriod.trial,
          canBuy: false,
        ),
      );
      await pumpPage(tester);

      expect(find.text('6 min left in your trial'), findsOneWidget);
      expect(find.byKey(const ValueKey('talk-length')), findsNothing);
      expect(find.text('Get Pro to buy talk time'), findsOneWidget);
      expect(
        find.text('Buy it whenever you need it. It’s kept until you use it.'),
        findsOneWidget,
      );
      expect(find.text('with Pro'), findsNothing);
      expect(find.textContaining('And you can buy more'), findsNothing);
      expect(mainLabel(tester), 'See Pro');
    }, variant: _phone);

    testWidgets('on Free, what Pro brings is the server’s amount', (
      tester,
    ) async {
      api.answer = () => entitlementsFor(
        talkTime: talkTimeFor(pro: const Duration(minutes: 90), canBuy: false),
      );
      await pumpPage(tester);
      expect(find.text('Talking with Kapy comes with Pro'), findsOneWidget);
      expect(length(tester), '1 h 30 min');
      expect(find.text('with Pro'), findsOneWidget);
      expect(find.text('Get Pro to buy talk time'), findsNothing);
      expect(mainLabel(tester), 'See Pro');
      expect(tester.getSize(find.byType(TalkTimeSheet)).height, 584);
    }, variant: _phone);

    testWidgets('on Free, with no amount set, none is named', (tester) async {
      api.answer = () => entitlementsFor(
        talkTime: talkTimeFor(quota: Duration.zero, canBuy: false),
      );
      await pumpPage(tester);
      expect(find.text('Talking with Kapy comes with Pro'), findsOneWidget);
      expect(find.byKey(const ValueKey('talk-length')), findsNothing);
      expect(find.text('Get Pro to buy talk time'), findsOneWidget);
      expect(
        find.text('Buy it whenever you need it. It’s kept until you use it.'),
        findsOneWidget,
      );
      expect(find.textContaining('min'), findsNothing);
      expect(mainLabel(tester), 'See Pro');
      expect(tester.getSize(find.byType(TalkTimeSheet)).height, lessThan(400));
    }, variant: _phone);

    testWidgets('once Pro arrives, the lengths come back', (tester) async {
      api.answer = () => entitlementsFor(
        talkTime: talkTimeFor(quota: Duration.zero, canBuy: false),
      );
      await pumpPage(tester);
      expect(find.byType(TalkTimeRuler), findsNothing);

      api.answer = proWithTalk;
      await billing.refresh();
      await tester.pumpAndSettle();
      expect(find.byType(TalkTimeRuler), findsOneWidget);
      expect(mainLabel(tester), r'Buy for $9.99');
    }, variant: _phone);
  });

  group('on a computer', () {
    testWidgets('the server’s price in US dollars, and the browser', (
      tester,
    ) async {
      await pumpPage(tester, size: const Size(1200, 900));

      expect(mainLabel(tester), r'Buy for US$9.99');
      expect(find.text('Opens checkout in your browser.'), findsOneWidget);
      expect(find.text('Drag, scroll, or use the arrow keys'), findsOneWidget);
      expect(find.byType(Dialog), findsOneWidget);

      await tester.tap(main());
      await tester.pumpAndSettle();
      expect(api.checkoutSkus, [Sku.talk300]);
      expect(opened, [api.checkoutUrl]);
      expect(find.text('Finish in your browser'), findsOneWidget);
      expect(
        find.text(
          'Checkout for 5 h of talk time opened in your browser. It’s '
          'added here as soon as the payment goes through. If you close '
          'this, it’s still added once you pay.',
        ),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('talk-checkout-again')));
      await tester.pumpAndSettle();
      expect(api.checkoutSkus, [Sku.talk300, Sku.talk300]);
      expect(find.text('Finish in your browser'), findsOneWidget);

      // Coming back from the browser, the time has arrived.
      api.answer = () => proWithTalk(balance: const Duration(hours: 5));
      await billing.refreshIfStale();
      await tester.pumpAndSettle();
      expect(find.text('5 h added'), findsOneWidget);
      expect(mainLabel(tester), 'Done');
      await tester.tap(main());
      await tester.pumpAndSettle();
      expect(results.single?.creditSeconds, 18000);
    }, variant: _computer);

    testWidgets('the account answering without the time keeps the browser '
        'waiting', (tester) async {
      await pumpPage(tester, size: const Size(1200, 900));
      await tester.tap(main());
      await tester.pumpAndSettle();
      expect(find.text('Finish in your browser'), findsOneWidget);

      await billing.refresh();
      await tester.pumpAndSettle();
      expect(find.text('Finish in your browser'), findsOneWidget);
      expect(find.text('5 h added'), findsNothing);
    }, variant: _computer);

    testWidgets('closing the browser’s page returns nothing yet', (
      tester,
    ) async {
      await pumpPage(tester, size: const Size(1200, 900));
      await tester.tap(main());
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('talk-browser-close')));
      await tester.pumpAndSettle();
      expect(results, [null]);
    }, variant: _computer);

    testWidgets('offline: no price and no Buy', (tester) async {
      termsApi.failure = http.ClientException('Connection refused');
      await pumpPage(tester, size: const Size(1200, 900));

      expect(find.text(TalkTimeSheet.offline), findsOneWidget);
      expect(mainButton(tester).onPressed, isNull);
    }, variant: _computer);

    testWidgets('an account the server says has no Pro is told so', (
      tester,
    ) async {
      api.checkoutFailure = const SyncRefusedException(409, 'talk-needs-pro', {
        'error': 'talk-needs-pro',
      });
      await pumpPage(tester, size: const Size(1200, 900));
      await tester.tap(main());
      await tester.pumpAndSettle();
      expect(find.text(Billing.talkNeedsPro), findsOneWidget);
      expect(opened, isEmpty);
    }, variant: _computer);
  });

  group('the ruler', () {
    testWidgets('a drag snaps to a length, with a click at each', (
      tester,
    ) async {
      final haptics = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'HapticFeedback.vibrate') {
            haptics.add(call.arguments as String);
          }
          return null;
        },
      );
      await pumpPage(tester);

      // 56 points a length: 130 to the left is two and a bit.
      final gesture = await tester.startGesture(
        tester.getCenter(find.byType(TalkTimeRuler)),
      );
      for (var moved = 0; moved < 130; moved += 10) {
        await gesture.moveBy(const Offset(-10, 0));
        await tester.pump();
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(length(tester), '15 h');
      expect(mainLabel(tester), r'Buy for $29.99');
      expect(
        haptics.where((kind) => kind == 'HapticFeedbackType.selectionClick'),
        hasLength(2),
      );

      // Far past the end: it stops at 50 h, with a firmer bump.
      await tester.drag(find.byType(TalkTimeRuler), const Offset(-1200, 0));
      await tester.pumpAndSettle();
      expect(length(tester), '50 h');
      expect(haptics.last, 'HapticFeedbackType.mediumImpact');

      await tester.drag(find.byType(TalkTimeRuler), const Offset(2000, 0));
      await tester.pumpAndSettle();
      expect(length(tester), '5 h');
      expect(haptics.last, 'HapticFeedbackType.mediumImpact');
    }, variant: _phone);

    testWidgets('a fling coasts, then snaps', (tester) async {
      await pumpPage(tester);
      await tester.fling(
        find.byType(TalkTimeRuler),
        const Offset(-60, 0),
        1500,
      );
      await tester.pumpAndSettle();
      final minutes = ruler(tester).minutes;
      expect(minutes % 300, 0);
      expect(minutes, greaterThan(900));
    }, variant: _phone);

    testWidgets('the arrow keys and the scroll wheel move it on a computer', (
      tester,
    ) async {
      await pumpPage(tester, size: const Size(1200, 900));
      final rulerCentre = tester.getCenter(find.byType(TalkTimeRuler));

      // Clicking it gives it the keys.
      await tester.tapAt(rulerCentre);
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(length(tester), '10 h');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(length(tester), '5 h');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(length(tester), '5 h', reason: '5 h is the shortest');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(length(tester), '10 h');

      final pointer = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(pointer.hover(rulerCentre));
      await tester.sendEventToBinding(pointer.scroll(const Offset(0, 60)));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(length(tester), '15 h');
    }, variant: _computer);

    testWidgets('a screen reader meets one adjustable control', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpPage(tester);

      expect(
        tester.getSemantics(find.byType(TalkTimeRuler)),
        matchesSemantics(
          label: 'Talk time',
          value: r'5 hours, $9.99',
          increasedValue: r'10 hours, $19.99',
          isSlider: true,
          isEnabled: true,
          hasEnabledState: true,
          hasIncreaseAction: true,
        ),
      );
      expect(find.bySemanticsLabel('5 hours'), findsOneWidget);

      final node = tester.getSemantics(find.byType(TalkTimeRuler));
      node.owner!.performAction(node.id, SemanticsAction.increase);
      await tester.pumpAndSettle();
      expect(length(tester), '10 h');
      final stepped = tester.getSemantics(find.byType(TalkTimeRuler));
      expect(stepped.increasedValue, r'15 hours, $29.99');
      expect(stepped.decreasedValue, r'5 hours, $9.99');
      semantics.dispose();
    }, variant: _phone);
  });

  group('from voice mode, used up', () {
    final accounts = <String, Entitlements Function()>{
      'Pro while talk time is on sale': proWithTalk,
      'Pro with nothing on sale': () => entitlementsFor(pro: true),
      'a trial': () => entitlementsFor(
        talkTime: talkTimeFor(
          used: const Duration(minutes: 10),
          quota: const Duration(minutes: 10),
          period: TalkPeriod.trial,
          canBuy: false,
        ),
      ),
      'Free': () => entitlementsFor(talkTime: talkTimeFor(canBuy: false)),
    };
    for (final MapEntry(key: who, value: answer) in accounts.entries) {
      final offered = who == 'Pro while talk time is on sale';
      testWidgets('$who ${offered ? 'is' : 'isn’t'} offered more', (
        tester,
      ) async {
        api.answer = answer;
        await pumpPage(tester, open: false);
        final context = tester.element(find.text('Open'));
        expect(addTalkTimeFrom(context, billing) != null, offered);
      }, variant: _phone);
    }

    testWidgets('signed out, nothing is offered', (tester) async {
      await pumpPage(tester, open: false);
      final context = tester.element(find.text('Open'));
      expect(addTalkTimeFrom(context, null), isNull);
    }, variant: _phone);

    testWidgets('is true once bought time arrives, and false when closed '
        'without it', (tester) async {
      api.answer = proWithTalk;
      await pumpPage(tester, open: false);
      final add = addTalkTimeFrom(tester.element(find.text('Open')), billing)!;

      final closed = add();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('talk-close')));
      await tester.pumpAndSettle();
      expect(await closed, isFalse);

      store.onBuy = () =>
          api.answer = () => proWithTalk(balance: const Duration(hours: 5));
      final bought = add();
      await tester.pumpAndSettle();
      await tester.tap(main());
      await tester.pumpAndSettle();
      expect(mainLabel(tester), 'Start talking');
      await tester.tap(main());
      await tester.pumpAndSettle();
      expect(await bought, isTrue);
    }, variant: _phone);
  });

  group('5-hour steps', () {
    testWidgets('only 5 h to 50 h is offered, and a half-hour length kept '
        'from before opens on 5 h and buys 5 h', (tester) async {
      cache.put('billing.talk.v1', {'minutes': 150});
      await pumpPage(tester);

      expect(ruler(tester).lengths, [for (var m = 300; m <= 3000; m += 300) m]);
      expect(length(tester), '5 h');
      await tester.tap(main());
      await tester.pumpAndSettle();
      expect(store.log, contains('buy talk_300 as user-1'));
      expect(store.log.where((line) => line.startsWith('buy')), hasLength(1));
    }, variant: _phone);

    testWidgets('at 50 h it goes no further, and a step back is 45 h', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      cache.put('billing.talk.v1', {'minutes': 3000});
      await pumpPage(tester);
      expect(length(tester), '50 h');
      expect(mainLabel(tester), r'Buy for $99.99');

      final node = tester.getSemantics(find.byType(TalkTimeRuler));
      expect(node.increasedValue, isEmpty);
      expect(node.decreasedValue, r'45 hours, $89.99');
      expect(
        node.getSemanticsData().hasAction(SemanticsAction.increase),
        isFalse,
      );
      node.owner!.performAction(node.id, SemanticsAction.decrease);
      await tester.pumpAndSettle();
      expect(length(tester), '45 h');
      semantics.dispose();
    }, variant: _phone);
  });

  group('lengths a longer one costs as little as', () {
    testWidgets('are left off the ruler, and the one chosen moves on to the '
        'next longer', (tester) async {
      store.offerList = unevenTalkOffers();
      cache.put('billing.talk.v1', {'minutes': 2400});
      await pumpPage(tester);

      expect(length(tester), '50 h');
      expect(mainLabel(tester), 'Buy for £79.99');
      expect(ruler(tester).lengths, isNot(contains(1200)));
      expect(ruler(tester).lengths, isNot(contains(2400)));
      expect(ruler(tester).lengths, isNot(contains(2700)));

      await tester.tap(main());
      await tester.pumpAndSettle();
      expect(store.log, contains('buy talk_3000 as user-1'));
    }, variant: _phone);

    testWidgets('a length that costs more than a longer one moves on too', (
      tester,
    ) async {
      store.offerList = [
        for (final offer in talkOffers())
          if (offer.sku == Sku.talk900)
            unevenTalkOffer(Sku.talk900, 3000)
          else
            offer,
      ];
      cache.put('billing.talk.v1', {'minutes': 900});
      await pumpPage(tester);
      expect(length(tester), '20 h');
      expect(mainLabel(tester), r'Buy for $39.99');
    }, variant: _phone);

    testWidgets('a step or a drag goes past them', (tester) async {
      final semantics = tester.ensureSemantics();
      store.offerList = unevenTalkOffers();
      cache.put('billing.talk.v1', {'minutes': 900});
      await pumpPage(tester);
      expect(length(tester), '15 h');

      expect(
        tester.getSemantics(find.byType(TalkTimeRuler)),
        matchesSemantics(
          label: 'Talk time',
          value: '15 hours, £23.99',
          increasedValue: '25 hours, £39.99',
          decreasedValue: '10 hours, £15.99',
          isSlider: true,
          isEnabled: true,
          hasEnabledState: true,
          hasIncreaseAction: true,
          hasDecreaseAction: true,
        ),
      );
      final node = tester.getSemantics(find.byType(TalkTimeRuler));
      node.owner!.performAction(node.id, SemanticsAction.increase);
      await tester.pumpAndSettle();
      expect(length(tester), '25 h');

      // One length back lands on 20 h, which goes on to 25 h.
      await tester.drag(find.byType(TalkTimeRuler), const Offset(56, 0));
      await tester.pumpAndSettle();
      expect(length(tester), '25 h');
      await tester.drag(find.byType(TalkTimeRuler), const Offset(112, 0));
      await tester.pumpAndSettle();
      expect(length(tester), '15 h');
      semantics.dispose();
    }, variant: _phone);

    testWidgets('a step back goes past them too', (tester) async {
      final semantics = tester.ensureSemantics();
      store.offerList = unevenTalkOffers();
      cache.put('billing.talk.v1', {'minutes': 1500});
      await pumpPage(tester);
      expect(length(tester), '25 h');

      final node = tester.getSemantics(find.byType(TalkTimeRuler));
      expect(node.decreasedValue, '15 hours, £23.99');
      node.owner!.performAction(node.id, SemanticsAction.decrease);
      await tester.pumpAndSettle();
      expect(length(tester), '15 h');
      semantics.dispose();
    }, variant: _phone);
  });

  group('the waiting mark', () {
    double turns(WidgetTester tester) => tester
        .widget<RotationTransition>(
          find.descendant(
            of: main(),
            matching: find.byType(RotationTransition),
          ),
        )
        .turns
        .value;

    Future<void> openWaiting(WidgetTester tester, {required bool still}) async {
      store.offersGate = Completer<void>();
      await pumpPage(tester, open: false, reduceMotion: still);
      await tester.tap(find.text('Open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(mainLabel(tester), 'Getting the price');
    }

    testWidgets('turns slowly while the price is on its way', (tester) async {
      await openWaiting(tester, still: false);
      final before = turns(tester);
      await tester.pump(const Duration(milliseconds: 600));
      final after = turns(tester);
      expect(after, isNot(before));
      // Slowly: a quarter of a turn takes 600 ms.
      expect((after - before) % 1, closeTo(0.25, 0.01));

      store.offersGate!.complete();
      await tester.pumpAndSettle();
      expect(mainLabel(tester), r'Buy for $9.99');
      expect(find.byType(TurningWhileWaiting), findsNothing);
    }, variant: _phone);

    testWidgets('holds still when the platform asks for less motion', (
      tester,
    ) async {
      await openWaiting(tester, still: true);
      await tester.pump(const Duration(milliseconds: 600));
      expect(turns(tester), 0);
      // Nothing repeats, so the sheet settles while it waits.
      await tester.pumpAndSettle();
      expect(mainLabel(tester), 'Getting the price');
      store.offersGate!.complete();
      await tester.pumpAndSettle();
    }, variant: _phone);
  });

  group('the number', () {
    double unitSize(WidgetTester tester) {
      final span =
          tester
                  .widget<Text>(find.byKey(const ValueKey('talk-length')))
                  .textSpan!
              as TextSpan;
      final unit = span.children!.cast<TextSpan>().firstWhere(
        (part) => part.text!.trim() == 'h',
      );
      return unit.style!.fontSize!;
    }

    double numberSize(WidgetTester tester) {
      final span =
          tester
                  .widget<Text>(find.byKey(const ValueKey('talk-length')))
                  .textSpan!
              as TextSpan;
      return (span.children!.first as TextSpan).style!.fontSize!;
    }

    testWidgets('its units are a quarter of it at the usual size', (
      tester,
    ) async {
      await pumpPage(tester);
      expect(numberSize(tester), 96);
      expect(unitSize(tester), 26);
    }, variant: _phone);

    testWidgets('at the largest text its units grow and it keeps its size', (
      tester,
    ) async {
      await pumpPage(tester, textScale: 3.1);
      expect(numberSize(tester), 96);
      expect(unitSize(tester), 40);
      expect(tester.takeException(), isNull);
    }, variant: _phone);

    testWidgets('a little larger text, a little larger units', (tester) async {
      await pumpPage(tester, textScale: 1.3);
      expect(unitSize(tester), closeTo(26 * 1.3, 0.01));
    }, variant: _phone);
  });

  group('largest text', () {
    testWidgets('a phone’s sheet is full height, scrolls, and keeps its '
        'button', (tester) async {
      await pumpPage(tester, textScale: 3.1);

      expect(tester.takeException(), isNull);
      final sheet = tester.getRect(find.byType(TalkTimeSheet));
      expect(sheet.height, closeTo(812, 1));
      final button = tester.getRect(main());
      expect(button.bottom, lessThanOrEqualTo(812));
      // The number keeps its size; the ruler's ticks spread out.
      final hero = tester.widget<Text>(
        find.byKey(const ValueKey('talk-length')),
      );
      expect(hero.textScaler, TextScaler.noScaling);
      expect(
        tester.getSize(find.byType(TalkTimeRuler)).height,
        TalkTimeRuler.heightAt(2),
      );

      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -600),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.getRect(main()), button);
    }, variant: _phone);

    testWidgets('the failure line is the last thing in the scroll, scrolled '
        'to and said', (tester) async {
      final said = <String>[];
      tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(SystemChannels.accessibility, (
            message,
          ) async {
            final data = (message as Map?)?['data'];
            if (data is Map && data['message'] is String) {
              said.add(data['message'] as String);
            }
            return null;
          });
      store.next = const PurchaseFailed('no');
      await pumpPage(tester, textScale: 3.1);
      await tester.tap(main());
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      final scroll = find.byType(SingleChildScrollView);
      expect(
        find.descendant(of: scroll, matching: line()),
        findsOneWidget,
        reason: 'at accessibility sizes it scrolls with the rest',
      );
      final shown = tester.getRect(line());
      expect(shown.top, greaterThanOrEqualTo(0));
      expect(shown.top, lessThan(tester.getRect(main()).top));
      expect(said, contains(TalkTimeSheet.didntGoThrough));
    }, variant: _phone);

    testWidgets('at standard sizes the failure line sits above the button', (
      tester,
    ) async {
      store.next = const PurchaseFailed('no');
      await pumpPage(tester);
      await tester.tap(main());
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(SingleChildScrollView),
          matching: line(),
        ),
        findsNothing,
      );
      expect(
        tester.getRect(line()).bottom,
        lessThanOrEqualTo(tester.getRect(main()).top),
      );
    }, variant: _phone);

    testWidgets('bought, at the largest text', (tester) async {
      store.onBuy = () =>
          api.answer = () => proWithTalk(balance: const Duration(hours: 5));
      await pumpPage(tester, textScale: 3.1, from: TalkTimeFrom.usedUp);
      await tester.tap(main());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(mainLabel(tester), 'Start talking');
    }, variant: _phone);

    testWidgets('on the trial, at the largest text', (tester) async {
      api.answer = () => entitlementsFor(
        talkTime: talkTimeFor(quota: Duration.zero, canBuy: false),
      );
      await pumpPage(tester, textScale: 3.1);
      expect(tester.takeException(), isNull);
    }, variant: _phone);

    testWidgets('a computer’s dialog, at the largest text', (tester) async {
      await pumpPage(tester, size: const Size(1280, 800), textScale: 3.1);
      expect(tester.takeException(), isNull);
      expect(tester.getRect(main()).bottom, lessThanOrEqualTo(800));

      await tester.tap(main());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Finish in your browser'), findsOneWidget);
    }, variant: _computer);
  });

  group('dark', () {
    testWidgets('the button is ink in the dark too', (tester) async {
      await pumpPage(tester, brightness: Brightness.dark);
      expect(tester.takeException(), isNull);
      final palette = tester.element(main()).palette;
      expect(
        mainButton(tester).style!.backgroundColor!.resolve({}),
        palette.textPrimary,
      );
    }, variant: _phone);
  });

  group('the Pro page', () {
    testWidgets('“Add to Pro” has talk time, and Choose opens its sheet', (
      tester,
    ) async {
      await pumpPage(tester, open: false);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Scaffold(body: ProSheet(billing: billing)),
        ),
      );
      await tester.pumpAndSettle();

      final choose = find.byKey(const ValueKey('pro-pack-talk'));
      await tester.ensureVisible(choose);
      expect(find.text('Talk time'), findsOneWidget);
      await tester.tap(choose);
      await tester.pumpAndSettle();
      expect(find.byType(TalkTimeSheet), findsOneWidget);
    }, variant: _phone);

    testWidgets('not on sale, it isn’t there', (tester) async {
      api.answer = () => entitlementsFor(pro: true);
      await pumpPage(tester, open: false);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Scaffold(body: ProSheet(billing: billing)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pro-pack-talk')), findsNothing);
      expect(find.byKey(const ValueKey('pro-pack-voice_1000')), findsOneWidget);
    }, variant: _phone);

    testWidgets('on Windows, talk time follows whether this device can talk', (
      tester,
    ) async {
      await pumpPage(tester, size: const Size(1200, 1000), open: false);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Scaffold(body: ProSheet(billing: billing)),
        ),
      );
      await tester.pumpAndSettle();
      if (platformTalks) {
        expect(find.byKey(const ValueKey('pro-pack-talk')), findsOneWidget);
        expect(find.text('Talk time'), findsOneWidget);
        expect(find.text(talkTimeAddOnDetail), findsOneWidget);
        expect(
          find.byKey(const ValueKey('pro-pack-storage_5gb')),
          findsNothing,
        );
      } else {
        expect(find.byKey(const ValueKey('pro-pack-talk')), findsNothing);
        expect(find.text('Talk time'), findsNothing);
        expect(find.text(talkTimeAddOnDetail), findsNothing);
      }
    }, variant: _windows);

    testWidgets('on a computer, talk time alone, bought in the browser', (
      tester,
    ) async {
      await pumpPage(tester, size: const Size(1200, 1000), open: false);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.light(),
          home: Scaffold(body: ProSheet(billing: billing)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pro-pack-talk')), findsOneWidget);
      expect(find.byKey(const ValueKey('pro-pack-storage_5gb')), findsNothing);
    }, variant: _computer);
  });
}
