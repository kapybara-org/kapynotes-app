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

/// Onboarding's "I already have an account": the choice, today's email form
/// behind one side of it, linking behind the other, and what follows a link.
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

  final haveAccount = find.byKey(const ValueKey('onboarding-have-account'));
  final withDevice = find.byKey(const ValueKey('sign-in-with-device'));
  final withEmail = find.byKey(const ValueKey('sign-in-with-email'));

  testWidgets('step 1 stays as it ships, with a quiet "I already have an '
      'account" under Get started', (tester) async {
    await pumpFlow(tester);
    expect(find.text('Welcome to Kapy Notes'), findsWidgets);
    expect(find.text('Get started'), findsOneWidget);
    expect(find.text('I already have an account'), findsOneWidget);
    expect(
      tester.getTopLeft(haveAccount).dy,
      greaterThan(tester.getTopLeft(find.text('Get started')).dy),
    );
    expect(tester.widget(haveAccount), isA<TextButton>());
  });

  testWidgets('it asks how, with two equal choices side by side on a '
      'computer, and Back returns to step 1', (tester) async {
    await pumpFlow(tester);
    await tap(tester, haveAccount);
    expect(find.text('How do you want to sign in?'), findsOneWidget);
    expect(find.text('With your other device'), findsOneWidget);
    expect(
      find.text('The computer or phone you use Kapy Notes on'),
      findsOneWidget,
    );
    expect(find.text('With your email'), findsOneWidget);
    expect(find.text('We’ll email you a code'), findsOneWidget);
    expect(tester.getSize(withDevice), tester.getSize(withEmail));
    expect(tester.getTopLeft(withDevice).dy, tester.getTopLeft(withEmail).dy);
    await tap(tester, find.byKey(const ValueKey('link-back')));
    expect(find.text('Get started'), findsOneWidget);
  });

  testWidgets('on a phone the two choices are stacked', (tester) async {
    await pumpFlow(tester, phone: true);
    await tap(tester, haveAccount);
    expect(tester.getSize(withDevice).width, tester.getSize(withEmail).width);
    expect(
      tester.getTopLeft(withEmail).dy,
      greaterThan(tester.getBottomLeft(withDevice).dy),
    );
  });

  testWidgets('With your email opens today\'s form, and Back returns to the '
      'choice', (tester) async {
    await pumpFlow(tester);
    await tap(tester, haveAccount);
    await tap(tester, withEmail);
    expect(find.byKey(const ValueKey('onboarding-email')), findsOneWidget);
    expect(find.byKey(const ValueKey('onboarding-password')), findsOneWidget);
    expect(find.text('Continue without an account'), findsOneWidget);
    await tap(tester, find.byKey(const ValueKey('onboarding-back')));
    expect(find.text('How do you want to sign in?'), findsOneWidget);
  });

  testWidgets('a build that can\'t link goes straight to the email form', (
    tester,
  ) async {
    await pumpFlow(tester, links: false);
    await tap(tester, haveAccount);
    expect(find.byKey(const ValueKey('onboarding-email')), findsOneWidget);
  });

  testWidgets('With your other device shows this computer\'s code; Back '
      'calls the link off and returns to the choice', (tester) async {
    await pumpFlow(tester);
    await tap(tester, haveAccount);
    await tap(tester, withDevice);
    expect(find.byType(JoinLinkScreen), findsOneWidget);
    expect(flows.join.calls, ['show']);
    await tap(tester, find.byKey(const ValueKey('link-back')));
    expect(flows.join.calls, contains('cancel'));
    expect(find.text('How do you want to sign in?'), findsOneWidget);
    // Each visit is a link of its own.
    await tap(tester, withDevice);
    expect(flows.joins, hasLength(2));
  });

  Future<void> linkThrough(WidgetTester tester, List<LinkStep> steps) async {
    await tap(tester, haveAccount);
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
