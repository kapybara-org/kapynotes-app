import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/link_flow.dart';
import 'package:kapy_notes/ui/link/link_join.dart';
import 'package:kapy_notes/ui/onboarding/onboarding_flow.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/ai_fakes.dart' show MemoryStore;
import '../support/onboarding_account.dart';
import '../test_fonts.dart';
import 'fake_link_flows.dart';
import 'link_harness.dart';

/// Onboarding's Sign in on step 1: the sign-in page, linking from it, and
/// what follows a link.
void main() {
  setUpAll(loadTestFonts);

  late FakeLinkFlows flows;
  late List<String> said;

  setUp(() {
    flows = FakeLinkFlows();
    said = [];
  });

  Future<Account> pumpFlow(
    WidgetTester tester, {
    bool phone = false,
    bool links = true,
  }) async {
    final store = MemoryStore();
    final notes = NotesStore(store);
    final prefs = LayoutPrefs(store)..load();
    final account = signedOutAccount(store, notes);
    await tester.runAsync(account.restore);
    if (links) account.links = flows;
    await pumpLinkScreen(
      tester,
      OnboardingFlow(
        prefs: prefs,
        account: account,
        onImport: (_) async => false,
        onFinish: () => said.add('finished'),
      ),
      platform: phone ? TargetPlatform.iOS : TargetPlatform.macOS,
    );
    await tester.pumpAndSettle();
    return account;
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  final signIn = find.byKey(const ValueKey('onboarding-sign-in'));
  final withDevice = find.byKey(const ValueKey('sign-in-with-device'));
  final withEmail = find.byKey(const ValueKey('sign-in-with-email'));

  testWidgets('step 1 has Sign in under Get started', (tester) async {
    await pumpFlow(tester);
    expect(find.text('Welcome to Kapy Notes'), findsWidgets);
    expect(find.text('Get started'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
    expect(
      tester.getTopLeft(signIn).dy,
      greaterThan(tester.getTopLeft(find.text('Get started')).dy),
    );
    expect(tester.widget(signIn), isA<FilledButton>());
  });

  testWidgets('on a computer Sign in opens the email form with another '
      'device beside it, and Back returns to step 1', (tester) async {
    await pumpFlow(tester);
    await tap(tester, signIn);
    expect(find.text('Your notes, everywhere'), findsOneWidget);
    expect(find.byKey(const ValueKey('sign-in-email')), findsOneWidget);
    expect(find.byKey(const ValueKey('sign-in-password')), findsOneWidget);
    expect(withDevice, findsOneWidget);
    expect(find.text('Continue without an account'), findsNothing);
    await tap(tester, find.byKey(const ValueKey('link-back')));
    expect(find.text('Get started'), findsOneWidget);
  });

  testWidgets('on a phone without Google or Apple, Sign in opens the email '
      'form, with another device under it and no keyboard', (tester) async {
    await pumpFlow(tester, phone: true);
    await tap(tester, signIn);
    expect(withEmail, findsNothing);
    expect(find.byKey(const ValueKey('sign-in-email')), findsOneWidget);
    expect(
      tester.getTopLeft(withDevice).dy,
      greaterThan(
        tester.getBottomLeft(find.byKey(const ValueKey('sign-in-continue'))).dy,
      ),
    );
    expect(tester.testTextInput.isVisible, isFalse);
  });

  testWidgets('a build that can\'t link leaves another device out', (
    tester,
  ) async {
    await pumpFlow(tester, links: false);
    await tap(tester, signIn);
    expect(find.byKey(const ValueKey('sign-in-email')), findsOneWidget);
    expect(withDevice, findsNothing);
  });

  testWidgets('With your other device shows this computer\'s code; Back '
      'calls the link off and returns to the choice', (tester) async {
    await pumpFlow(tester);
    await tap(tester, signIn);
    await tap(tester, withDevice);
    expect(find.byType(JoinLinkScreen), findsOneWidget);
    expect(flows.join.calls, ['show']);
    await tap(tester, find.byKey(const ValueKey('link-back')));
    expect(flows.join.calls, contains('cancel'));
    expect(find.text('Your notes, everywhere'), findsOneWidget);
    // Each visit is a link of its own.
    await tap(tester, withDevice);
    expect(flows.joins, hasLength(2));
  });

  Future<void> linkThrough(WidgetTester tester, List<LinkStep> steps) async {
    await tap(tester, signIn);
    await tap(tester, withDevice);
    flows.join.value = LinkView(
      phase: LinkPhase.done,
      peer: samsIphone,
      steps: steps,
    );
    await pace(tester);
    await tester.pumpAndSettle();
    await tap(tester, find.byKey(const ValueKey('link-continue')));
  }

  testWidgets('after a link with settings, Make it yours and Welcome back '
      'are left out', (tester) async {
    await pumpFlow(tester);
    await linkThrough(tester, const [
      LinkStep.signingIn,
      LinkStep.unlocking,
      LinkStep.notes,
      LinkStep.settings,
    ]);
    expect(find.text('Make it yours'), findsNothing);
    expect(find.text('Welcome back'), findsNothing);
    expect(find.text('Bring your notes'), findsNothing);
    // Only Pro is left, once, for an account without it.
    expect(find.text('Write without limits'), findsOneWidget);
    await tap(tester, find.byKey(const ValueKey('onboarding-not-now')));
    expect(said, ['finished']);
  });

  testWidgets('after a link without settings, Make it yours follows', (
    tester,
  ) async {
    await pumpFlow(tester);
    await linkThrough(tester, const [
      LinkStep.signingIn,
      LinkStep.unlocking,
      LinkStep.notes,
    ]);
    expect(find.text('Make it yours'), findsOneWidget);
  });
}
