import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/sync/link_flow.dart';
import 'package:kapy_notes/ui/link/link_approve.dart';
import 'package:kapy_notes/ui/link/link_parts.dart';
import 'package:kapy_notes/ui/onboarding/onboarding_flow.dart';
import 'package:kapy_notes/ui/settings/settings_sections.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/ai_fakes.dart' show MemoryStore;
import '../support/onboarding_account.dart';
import '../sync/settings_sections_test.dart' show pumpSettings;
import '../test_fonts.dart';
import 'fake_link_flows.dart';
import 'link_harness.dart';

/// The computer's link screens in a narrow, a mid and a wide window, the
/// widths the two-computer run found clipping and overflow at.
void main() {
  setUpAll(loadTestFonts);

  late FakeLinkFlows flows;
  setUp(() => flows = FakeLinkFlows());

  const widths = [600.0, 720.0, 1000.0];

  /// A quiet button's words sit whole inside the button and on screen.
  void expectWhole(WidgetTester tester, String label) {
    // A box shorter than its line clips the words to the top of it.
    final paragraph = tester.renderObject<RenderParagraph>(find.text(label));
    expect(
      paragraph.size.height,
      greaterThanOrEqualTo(
        paragraph.getMinIntrinsicHeight(paragraph.size.width),
      ),
      reason: label,
    );
    final text = tester.getRect(find.text(label));
    final button = tester.getRect(
      find.ancestor(of: find.text(label), matching: find.byType(TextButton)),
    );
    expect(button.top, lessThanOrEqualTo(text.top), reason: label);
    expect(button.bottom, greaterThanOrEqualTo(text.bottom), reason: label);
    expect(
      text.bottom,
      lessThanOrEqualTo(tester.view.physicalSize.height),
      reason: label,
    );
    final window = find.byKey(const ValueKey('onboarding-window'));
    if (window.evaluate().isNotEmpty) {
      expect(
        tester.getRect(window).bottom,
        greaterThanOrEqualTo(text.bottom),
        reason: label,
      );
    }
  }

  TextEditingController field(WidgetTester tester) => tester
      .widget<TextField>(find.byKey(const ValueKey('link-code-field')))
      .controller!;

  for (final width in widths) {
    final size = Size(width, 720);
    final w = width.toInt();

    testWidgets('$w px: the new computer’s screens and the steps after them '
        'fit, with nothing cut off', (tester) async {
      final store = MemoryStore();
      final account = signedOutAccount(store, NotesStore(store));
      await tester.runAsync(account.restore);
      account.links = flows;
      await pumpLinkScreen(
        tester,
        OnboardingFlow(
          prefs: LayoutPrefs(store)..load(),
          account: account,
          onImport: (_) async => false,
          onFinish: () {},
        ),
        platform: TargetPlatform.linux,
        size: size,
      );
      await tester.pumpAndSettle();
      Future<void> tap(Finder finder) async {
        await tester.tap(finder);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      await tap(find.byKey(const ValueKey('onboarding-have-account')));
      await tap(find.byKey(const ValueKey('sign-in-with-device')));
      expectWhole(tester, 'Linking from a computer?');
      await tap(find.text('Linking from a computer?'));
      expectWhole(tester, 'Show the square code');

      flows.join.value = LinkView(
        phase: LinkPhase.claimed,
        peer: samsMac,
        code: flows.join.value.code,
        unreachable: true,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      const steps = [
        LinkStep.signingIn,
        LinkStep.unlocking,
        LinkStep.notes,
        LinkStep.settings,
      ];
      flows.join.value = const LinkView(
        phase: LinkPhase.progressing,
        peer: samsMac,
        steps: steps,
        step: LinkStep.notes,
      );
      await pace(tester);
      expect(tester.takeException(), isNull);
      flows.join.value = const LinkView(
        phase: LinkPhase.done,
        peer: samsMac,
        steps: steps,
      );
      await pace(tester, 16);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tap(find.byKey(const ValueKey('link-continue')));
      expect(find.text('Write without limits'), findsOneWidget);
    });

    testWidgets('$w px: Settings’ Link a device keeps its words whole', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpSettings(tester, size: size, asSheet: false, links: flows);
      final row = find.byKey(
        ValueKey('settings-section-${SettingsSection.linkDevice.name}'),
      );
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(LinkDevicePane), findsOneWidget);

      const line =
          'On your new phone, tap “I already have an account”, then “With '
          'your other device”';
      // A thin column would break words apart; the line keeps a reading
      // width, beside the code or under it.
      expect(tester.getSize(find.text(line)).width, greaterThan(200));
      expectWhole(tester, 'Type a code instead');
    });

    testWidgets('$w px: a wrong typed code leaves a fresh code of this '
        'computer’s own, and the field cleared', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpSettings(tester, size: size, asSheet: false, links: flows);
      final row = find.byKey(
        ValueKey('settings-section-${SettingsSection.linkDevice.name}'),
      );
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      final link = flows.approval;

      await tester.tap(find.text('Type a code instead'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('link-code-field')),
        'ZZZZ00000000',
      );
      await tester.tap(find.byKey(const ValueKey('link-typed-submit')));
      await tester.pump();
      expect(link.value.code, isNull);
      link.value = const LinkView(
        phase: LinkPhase.failed,
        failure: LinkFailure.wrongCode,
      );
      await tester.pumpAndSettle();
      expect(find.text('That code didn’t work'), findsOneWidget);
      expect(link.calls, ['offer', 'typed ZZZZ 0000 0000', 'offer']);
      expect(
        tester.widget<LinkCodeTile>(find.byType(LinkCodeTile)).code,
        link.value.code,
      );
      expect(link.value.code, isNotNull);
      expect(find.byType(LinkTimePie), findsOneWidget);
      expect(field(tester).text, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('$w px: the typed field clears after Sent and after a no', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpSettings(tester, size: size, asSheet: false, links: flows);
      final row = find.byKey(
        ValueKey('settings-section-${SettingsSection.linkDevice.name}'),
      );
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      final link = flows.approval;
      await tester.tap(find.text('Type a code instead'));
      await tester.pumpAndSettle();

      Future<void> typeAndAsk() async {
        await tester.enterText(
          find.byKey(const ValueKey('link-code-field')),
          'K7QM2XD9T4RB',
        );
        await tester.tap(find.byKey(const ValueKey('link-typed-submit')));
        await tester.pump();
        link.value = const LinkView(
          phase: LinkPhase.asking,
          peer: samsIphone,
          via: LinkVia.typed,
        );
        await tester.pumpAndSettle();
      }

      await typeAndAsk();
      await tester.tap(find.byKey(const ValueKey('link-decline')));
      await tester.pumpAndSettle();
      link.value = const LinkView(
        phase: LinkPhase.failed,
        failure: LinkFailure.declined,
        peer: samsIphone,
      );
      await tester.pumpAndSettle();
      expect(field(tester).text, isEmpty);

      await typeAndAsk();
      await tester.tap(find.byKey(const ValueKey('link-approve')));
      await tester.pumpAndSettle();
      link.value = const LinkView(phase: LinkPhase.done, peer: samsIphone);
      await tester.pumpAndSettle();
      expect(find.text('Sent. Finish on $samsIphoneShown'), findsOneWidget);
      expect(field(tester).text, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('$w px: typing over a selection keeps every character', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpSettings(tester, size: size, asSheet: false, links: flows);
      final row = find.byKey(
        ValueKey('settings-section-${SettingsSection.linkDevice.name}'),
      );
      await tester.ensureVisible(row);
      await tester.tap(row);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Type a code instead'));
      await tester.pumpAndSettle();
      final input = find.byKey(const ValueKey('link-code-field'));
      await tester.enterText(input, '8ZTSW8SECFTX');
      expect(field(tester).text, '8ZTS W8SE CFTX');

      // Select All, then each key replaces the selection or follows the
      // caret, as the engine sends it.
      field(tester).selection = TextSelection(
        baseOffset: 0,
        extentOffset: field(tester).text.length,
      );
      await tester.pump();
      for (final key in 'ZZZZ00000000'.split('')) {
        final now = field(tester).value;
        await tester.showKeyboard(input);
        tester.testTextInput.updateEditingValue(
          now.replaced(now.selection, key),
        );
        await tester.pump();
      }
      expect(field(tester).text, 'ZZZZ 0000 0000');

      // A full code refuses a thirteenth, and keeps its caret.
      field(tester).selection = const TextSelection.collapsed(offset: 4);
      final full = field(tester).value;
      tester.testTextInput.updateEditingValue(
        full.replaced(full.selection, 'Q'),
      );
      await tester.pump();
      expect(field(tester).text, 'ZZZZ 0000 0000');

      // A letter typed mid-code stays where it was typed.
      await tester.enterText(input, 'ABCDEFG');
      field(tester).selection = const TextSelection.collapsed(offset: 2);
      final part = field(tester).value;
      tester.testTextInput.updateEditingValue(
        part.replaced(part.selection, 'x'),
      );
      await tester.pump();
      expect(field(tester).text, 'ABXC DEFG');
      expect(field(tester).selection, const TextSelection.collapsed(offset: 3));
    });
  }
}
