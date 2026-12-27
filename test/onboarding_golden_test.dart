import 'dart:async';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/billing/plan_terms.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/ui/app_logo.dart';
import 'package:material_ui/material_ui.dart';

import 'billing/billing_fakes.dart';
import 'fake_kapy_ai.dart';
import 'golden_test.dart' show pumpForGolden;
import 'support/onboarding_account.dart';
import 'test_fonts.dart';

/// A server that never answers: the price already kept is the one shown.
class _NoAnswer implements PlanTermsApi {
  @override
  Future<PlanTermsAnswer> fetch() => Completer<PlanTermsAnswer>().future;
}

/// The first-run steps as the KAPY-137 boards draw them: the desktop window
/// at 960 x 600 and an iPhone's whole screen, dark and light, each step at
/// rest once its motion has played, plus the short version's last step.
void main() {
  setUpAll(loadTestFonts);

  const steps = [
    'welcome',
    'sign_in',
    'appearance',
    'import',
    'kapy_ai',
    'check_in',
    'pro',
    'done',
  ];

  Future<void> forward(WidgetTester tester) async {
    final quiet = find.byKey(const ValueKey('onboarding-not-now'));
    await tester.tap(
      quiet.evaluate().isEmpty
          ? find.byKey(const ValueKey('onboarding-primary'))
          : quiet,
    );
    await tester.pumpAndSettle();
  }

  /// The mark is decoded at the size it is drawn, a cache entry of its own.
  Future<void> warmMarks(WidgetTester tester) async {
    await tester.runAsync(
      () => Future.wait([
        for (final image in tester.widgetList<Image>(find.byType(Image)))
          if (image.image case ResizeImage(
            imageProvider: AssetImage(assetName: AppLogo.assetPath),
          ))
            precacheImage(image.image, tester.element(find.byWidget(image))),
      ]),
    );
    await tester.pumpAndSettle();
  }

  for (final (device, size, platform) in const [
    ('desktop', Size(1100, 700), null),
    ('phone', Size(390, 844), TargetPlatform.iOS),
  ]) {
    final shot = device == 'desktop'
        ? find.byKey(const ValueKey('onboarding-window'))
        : find.byType(KapyNotesApp);
    for (final brightness in Brightness.values) {
      final look = brightness.name;
      for (final (index, step) in steps.indexed) {
        testWidgets('$device $look, step ${index + 1}: $step', (tester) async {
          // A computer's Pro step says the web price the server last gave.
          PlanTerms? terms;
          await pumpForGolden(
            tester,
            size: size,
            brightness: brightness,
            platform: platform,
            withNote: false,
            firstRun: true,
            onboarding: true,
            sidebarVisible: false,
            accountFor: (store, notes) {
              if (platform == null && step == 'pro') {
                store.data['plans.v1'] = {
                  'enforced': true,
                  'checkedAt': DateTime.now().millisecondsSinceEpoch,
                  'trialDays': 14,
                  'freeNoteLimit': 20,
                  'proWebPrice': {'amount': 2400, 'currency': 'USD'},
                };
                terms = PlanTerms(store: store, api: _NoAnswer())..loadCache();
                addTearDown(terms!.dispose);
              }
              return signedOutAccount(
                store,
                notes,
                purchases: FakePurchaseStore(supported: platform != null),
                terms: terms,
              );
            },
            kapyAi: FakeKapyAi(),
          );
          // Sign in leads to the sign-in page; Get started goes on past it.
          if (step == 'sign_in') {
            await tester.tap(find.byKey(const ValueKey('onboarding-sign-in')));
            await tester.pumpAndSettle();
          }
          for (var at = 0; at < (index > 1 ? index - 1 : 0); at++) {
            await forward(tester);
          }
          await warmMarks(tester);
          if (terms != null) {
            expect(find.text(r'US$24 once'), findsOneWidget);
            expect(find.text(r'US$0'), findsOneWidget);
          } else if (step == 'pro') {
            expect(find.text(r'$0'), findsOneWidget);
          }
          if (step == 'kapy_ai') {
            // "Hidden Notes" stays on one line.
            const name = 'Hidden\u00A0Notes';
            final body = tester.renderObject<RenderParagraph>(
              find.descendant(
                of: find.textContaining(name),
                matching: find.byType(RichText),
              ),
            );
            final start = body.text.toPlainText().indexOf(name);
            final lines = {
              for (final box in body.getBoxesForSelection(
                TextSelection(
                  baseOffset: start,
                  extentOffset: start + name.length,
                ),
              ))
                box.top,
            };
            expect(lines, hasLength(1), reason: '"Hidden Notes" breaks');
          }
          await expectLater(
            shot,
            matchesGoldenFile(
              'goldens/onboarding_${device}_${look}_${index + 1}_$step.png',
            ),
          );
        });
      }

      // KAP-988: Pro signed out with plans enforced, then Pro once its Sign in
      // has started a new account's trial.
      if (brightness == Brightness.light) {
        // The desktop's step 7 already draws Pro signed out with the days.
        for (final signIn in [if (platform != null) false, true]) {
          final name =
              '${signIn ? 'pro_is_on' : 'pro_trial_offer'}${platform == null ? '' : '_android'}';
          testWidgets('$device $look, $name', (tester) async {
            final now = DateTime.now();
            var ends = DateTime(now.year, 1, 8, 12);
            if (!ends.isAfter(now)) ends = DateTime(now.year + 1, 1, 8, 12);
            final api = FakeBillingApi()
              ..answer = () => entitlementsFor(trialEndsAt: ends);
            late Account account;
            // The days and their Sign in are never offered on an iPhone
            // (App Review 3.1.1), so the phone here is an Android one.
            final shown = platform == null ? null : TargetPlatform.android;
            await pumpForGolden(
              tester,
              size: size,
              brightness: brightness,
              platform: shown,
              withNote: false,
              firstRun: true,
              onboarding: true,
              sidebarVisible: false,
              accountFor: (store, notes) {
                store.data['plans.v1'] = {
                  'enforced': true,
                  'checkedAt': DateTime.now().millisecondsSinceEpoch,
                  'trialDays': 14,
                  'freeNoteLimit': 20,
                  'proWebPrice': {'amount': 2400, 'currency': 'USD'},
                };
                final terms = PlanTerms(store: store, api: _NoAnswer())
                  ..loadCache();
                addTearDown(terms.dispose);
                return account = signedOutAccount(
                  store,
                  notes,
                  purchases: FakePurchaseStore(supported: platform != null),
                  terms: terms,
                  billingApi: api,
                );
              },
              kapyAi: FakeKapyAi(),
            );
            while (find.text('Write without limits').evaluate().isEmpty) {
              await forward(tester);
            }
            if (signIn) {
              await tester.tap(
                find.byKey(const ValueKey('onboarding-pro-sign-in')),
              );
              await tester.pumpAndSettle();
              await tester.runAsync(() async {
                await account.signIn(
                  email: 'someone@example.com',
                  password: 'x',
                );
                await account.billing!.refresh();
              });
              await tester.pumpAndSettle();
              await tester.tap(find.byKey(const ValueKey('sign-in-later')));
              await tester.pumpAndSettle();
              expect(find.text('Pro is on'), findsOneWidget);
            } else {
              expect(
                find.byKey(const ValueKey('onboarding-trial-offer')),
                findsOneWidget,
              );
            }
            await warmMarks(tester);
            await expectLater(
              shot,
              matchesGoldenFile(
                'goldens/onboarding_${device}_${look}_$name.png',
              ),
            );
          });
        }
      }

      testWidgets('$device $look, the short version ends with Welcome back', (
        tester,
      ) async {
        await pumpForGolden(
          tester,
          size: size,
          brightness: brightness,
          platform: platform,
          withNote: false,
          firstRun: true,
          onboarding: true,
          sidebarVisible: false,
          signedIn: true,
          kapyAi: FakeKapyAi(),
        );
        while (find.text('Welcome back').evaluate().isEmpty) {
          await forward(tester);
        }
        await warmMarks(tester);
        await expectLater(
          shot,
          matchesGoldenFile(
            'goldens/onboarding_${device}_${look}_welcome_back.png',
          ),
        );
      });
    }
  }
}
