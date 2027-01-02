import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/link/link_approve.dart';
import 'package:kapy_notes/ui/link/link_join.dart';
import 'package:kapy_notes/ui/settings/settings_sections.dart';
import 'package:material_ui/material_ui.dart';

import '../sync/settings_sections_test.dart' show pumpSettings;
import '../test_fonts.dart';
import 'fake_link_flows.dart';
import 'link_harness.dart';

/// Where Link a device lives: Settings' sidebar and phone list, Account &
/// sync's Devices group, and signed-out Account.
void main() {
  setUpAll(loadTestFonts);

  late FakeLinkFlows flows;
  setUp(() => flows = FakeLinkFlows());

  Finder row(SettingsSection section) =>
      find.byKey(ValueKey('settings-section-${section.name}'));

  testWidgets('a new row in People and updates, between Sharing and About, '
      'opens the code', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await pumpSettings(
      tester,
      size: const Size(1000, 800),
      asSheet: false,
      links: flows,
    );
    final link = row(SettingsSection.linkDevice);
    expect(link, findsOneWidget);
    expect(
      tester.getTopLeft(link).dy,
      greaterThan(tester.getTopLeft(row(SettingsSection.sharing)).dy),
    );
    // About shows where updates do, which this harness leaves out.
    expect(
      settingsGroups
          .singleWhere((group) => group.label == 'People and updates')
          .sections,
      [
        SettingsSection.sharing,
        SettingsSection.linkDevice,
        SettingsSection.about,
      ],
    );
    final icon = tester.widget<KapyIcon>(
      find.descendant(of: link, matching: find.byType(KapyIcon)),
    );
    expect(icon.icon, KapyIcons.linkDeviceOutlined);

    await tester.tap(link);
    await tester.pumpAndSettle();
    expect(find.byType(LinkDevicePane), findsOneWidget);
    expect(flows.approval.calls, ['offer']);
    expect(find.text('Type a code'), findsOneWidget);
  });

  testWidgets('Account & sync\'s Devices group starts with Link a device', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await pumpSettings(
      tester,
      size: const Size(1000, 800),
      asSheet: false,
      section: SettingsSection.account,
      links: flows,
    );
    final first = find.byKey(const ValueKey('devices-link'));
    await tester.ensureVisible(first);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: first, matching: find.text('Link a device')),
      findsOneWidget,
    );
    await tester.tap(first);
    await tester.pumpAndSettle();
    expect(find.byType(LinkDevicePane), findsOneWidget);
  });

  testWidgets('a build that can\'t link has no row', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await pumpSettings(tester, size: const Size(1000, 800), asSheet: false);
    expect(row(SettingsSection.linkDevice), findsNothing);
    expect(find.byKey(const ValueKey('devices-link')), findsNothing);
  });

  testWidgets('signed out, there is no row, and Account offers "Sign in with '
      'another device"', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await pumpSettings(
      tester,
      size: const Size(1000, 800),
      asSheet: false,
      section: SettingsSection.account,
      links: flows,
      signIn: false,
    );
    expect(row(SettingsSection.linkDevice), findsNothing);
    final other = find.byKey(const ValueKey('sign-in-with-device'));
    await tester.ensureVisible(other);
    await tester.pumpAndSettle();
    expect(find.text('Sign in with another device'), findsOneWidget);
    await tester.tap(other);
    await tester.pumpAndSettle();
    expect(find.byType(JoinLinkScreen), findsOneWidget);
    expect(flows.join.calls, ['show']);
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('a phone lists Link a device straight under the account, in '
        'view without scrolling, once, and it opens straight to the code '
        '(${platform.name})', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      fakeCamera(fakeLinkUrl);
      await pumpSettings(
        tester,
        size: const Size(390, 844),
        asSheet: true,
        links: flows,
      );
      final link = row(SettingsSection.linkDevice);
      expect(link, findsOneWidget);
      final account = row(SettingsSection.account);
      final linkTop = tester.getTopLeft(link).dy;
      expect(linkTop, greaterThan(tester.getBottomLeft(account).dy));
      // Nothing sits between the account and Link a device, and every other
      // section comes after it.
      for (final other in [
        SettingsSection.general,
        SettingsSection.sharing,
        SettingsSection.about,
      ]) {
        final found = row(other);
        if (found.evaluate().isEmpty) continue;
        expect(tester.getTopLeft(found).dy, greaterThan(linkTop));
      }
      // On screen as Settings opens: no scrolling to find it.
      expect(tester.getBottomLeft(link).dy, lessThan(844));
      expect(
        find.descendant(of: link, matching: find.text('Link a device')),
        findsOneWidget,
      );
      // Not listed a second time in People and updates.
      expect(find.text('Link a device'), findsOneWidget);

      await tester.tap(link);
      await tester.pumpAndSettle();
      expect(find.byType(LinkScanPage), findsOneWidget);
      expect(find.text('Scan a code'), findsOneWidget);
      expect(find.text('Type a code'), findsOneWidget);
      expect(flows.approval.calls, ['offer']);
    });
  }

  testWidgets('a signed-out phone has no Link a device row', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await pumpSettings(
      tester,
      size: const Size(390, 844),
      asSheet: true,
      links: flows,
      signIn: false,
    );
    expect(row(SettingsSection.linkDevice), findsNothing);
  });
}
