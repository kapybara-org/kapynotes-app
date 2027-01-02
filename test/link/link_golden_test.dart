import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/sync/link_flow.dart';
import 'package:kapy_notes/ui/link/link_approve.dart';
import 'package:kapy_notes/ui/link/link_join.dart';
import 'package:kapy_notes/ui/link/link_scanner.dart';
import 'package:kapy_notes/ui/onboarding/onboarding_flow.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/ai_fakes.dart' show MemoryStore;
import '../support/onboarding_account.dart';
import '../sync/encryption_pane_test.dart' show unlocked;
import '../sync/fake_server.dart';
import '../sync/settings_sections_test.dart' show pumpSettings;
import '../test_fonts.dart';
import 'fake_link_flows.dart';
import 'link_harness.dart';

/// Every Link a device screen as the KAPY-201 boards draw it, on an iPhone
/// and in the computer's window, dark and light. Rendered by the Goldens
/// workflow on its macOS runner, never on Linux.
void main() {
  setUpAll(loadTestFonts);

  setUp(() {
    // The camera's picture is the phone's own; a dark field stands in.
    LinkScanner.debugCamera = (_, _) =>
        const ColoredBox(color: Color(0xFF262626));
  });
  tearDown(() => LinkScanner.debugCamera = null);

  final steps = const [
    LinkStep.signingIn,
    LinkStep.unlocking,
    LinkStep.notes,
    LinkStep.settings,
  ];

  /// The new device's screens, each reached through the fake.
  final joining =
      <
        String,
        Future<void> Function(
          WidgetTester,
          FakeJoiningLink, {
          required bool phone,
        })
      >{
        'code': (tester, link, {required phone}) async {
          if (phone) {
            await tester.tap(find.text('Show a code'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Show the square code'));
          }
        },
        'typed_code': (tester, link, {required phone}) async {
          await tester.tap(
            find.text(phone ? 'Show a code' : 'Show a code to type'),
          );
        },
        'scanner': (tester, link, {required phone}) async {},
        'code_ran_out': (tester, link, {required phone}) async {
          if (phone) {
            await tester.tap(find.text('Show a code'));
            await tester.pumpAndSettle();
          }
          link.value = LinkView(
            phase: LinkPhase.failed,
            failure: LinkFailure.ranOut,
            code: link.value.code,
          );
        },
        'waiting_unreachable': (tester, link, {required phone}) async {
          link.value = LinkView(
            phase: LinkPhase.claimed,
            peer: phone ? samsMac : samsIphone,
            code: phone ? null : link.value.code,
            unreachable: true,
          );
        },
        'progress': (tester, link, {required phone}) async {
          link.value = LinkView(
            phase: LinkPhase.progressing,
            peer: phone ? samsMac : samsIphone,
            steps: steps,
            step: LinkStep.unlocking,
          );
          await pace(tester);
        },
        'all_set': (tester, link, {required phone}) async {
          link.value = LinkView(
            phase: LinkPhase.done,
            peer: phone ? samsMac : samsIphone,
            steps: steps,
          );
          await pace(tester, 16);
        },
        'declined': (tester, link, {required phone}) async {
          link.value = LinkView(
            phase: LinkPhase.failed,
            failure: LinkFailure.declined,
            peer: phone ? samsMac : samsIphone,
          );
        },
        'two_devices': (tester, link, {required phone}) async {
          link.value = const LinkView(
            phase: LinkPhase.failed,
            failure: LinkFailure.twoDevices,
          );
        },
        'camera_off': (tester, link, {required phone}) async {
          LinkScanner.debugCamera = (_, onProblem) {
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => onProblem(LinkCameraProblem.off),
            );
            return const SizedBox.shrink();
          };
        },
      };

  for (final phone in [true, false]) {
    final device = phone ? 'phone' : 'desktop';
    final shot = phone
        ? find.byType(MaterialApp)
        : find.byKey(const ValueKey('onboarding-window'));
    for (final brightness in Brightness.values) {
      final look = brightness.name;

      testWidgets('$device $look, the sign-in page', (tester) async {
        final store = MemoryStore();
        final account = signedOutAccount(store, NotesStore(store));
        await tester.runAsync(account.restore);
        account.links = FakeLinkFlows();
        await pumpLinkScreen(
          tester,
          OnboardingFlow(
            prefs: LayoutPrefs(store)..load(),
            account: account,
            onImport: (_) async => false,
            onFinish: () {},
          ),
          platform: phone ? TargetPlatform.iOS : TargetPlatform.macOS,
          brightness: brightness,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('onboarding-sign-in')));
        await tester.pumpAndSettle();
        await expectLater(
          shot,
          matchesGoldenFile('goldens/link_${device}_${look}_sign_in.png'),
        );
      });

      for (final MapEntry(key: name, value: reach) in joining.entries) {
        if (!phone && (name == 'scanner' || name == 'camera_off')) continue;
        testWidgets('$device $look, new device: $name', (tester) async {
          final link = FakeJoiningLink();
          if (name == 'camera_off') await reach(tester, link, phone: phone);
          await pumpLinkScreen(
            tester,
            JoinLinkScreen(link: link, onBack: () {}, onFinished: (_) {}),
            platform: phone ? TargetPlatform.iOS : TargetPlatform.macOS,
            brightness: brightness,
          );
          await tester.pumpAndSettle();
          if (name != 'camera_off') await reach(tester, link, phone: phone);
          await tester.pumpAndSettle();
          await expectLater(
            shot,
            matchesGoldenFile('goldens/link_${device}_${look}_$name.png'),
          );
        });
      }
    }
  }

  // ------------------------------------------------------- signed-in device

  Future<(FakeLinkFlows, Account)> ready(WidgetTester tester) async {
    final account = await unlocked(tester, FakeServer());
    addTearDown(account.dispose);
    final flows = FakeLinkFlows();
    account.links = flows;
    return (flows, account);
  }

  final approving =
      <String, Future<void> Function(WidgetTester, FakeApprovingLink)>{
        'settings_code': (tester, link) async {},
        'settings_typed_wrong': (tester, link) async {
          await tester.tap(find.text('Type a code'));
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const ValueKey('link-code-field')),
            'K7QM2XD9',
          );
          await tester.tap(find.byKey(const ValueKey('link-typed-submit')));
          await tester.pump();
          link.value = LinkView(
            phase: LinkPhase.failed,
            failure: LinkFailure.wrongCode,
            code: link.value.code,
          );
        },
        'settings_prompt': (tester, link) async {
          link.value = LinkView(
            phase: LinkPhase.asking,
            peer: samsIphone,
            via: LinkVia.theyScanned,
            code: link.value.code,
          );
        },
        'settings_sent': (tester, link) async {
          link.value = const LinkView(phase: LinkPhase.done, peer: samsIphone);
        },
        'settings_not_finished': (tester, link) async {
          link.value = const LinkView(
            phase: LinkPhase.failed,
            failure: LinkFailure.notCollected,
            peer: samsIphone,
          );
        },
      };

  for (final brightness in Brightness.values) {
    final look = brightness.name;
    for (final MapEntry(key: name, value: reach) in approving.entries) {
      testWidgets('desktop $look, signed-in computer: $name', (tester) async {
        final (flows, account) = await ready(tester);
        await pumpLinkScreen(
          tester,
          Material(
            type: MaterialType.transparency,
            child: Center(
              child: SizedBox(
                key: const ValueKey('pane'),
                width: 680,
                height: 480,
                // Settings lists a pane's parts, so each takes its own height.
                child: ListView(
                  padding: const EdgeInsets.all(24),
                  children: [
                    LinkDevicePane(
                      account: account,
                      onUnlock: () {},
                      authenticator: FakeUnlock(),
                    ),
                  ],
                ),
              ),
            ),
          ),
          platform: TargetPlatform.macOS,
          brightness: brightness,
          size: const Size(800, 600),
        );
        await tester.pumpAndSettle();
        await reach(tester, flows.approval);
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/link_desktop_${look}_$name.png'),
        );
      });
    }

    testWidgets('desktop $look, signed-in computer: not unlocked', (
      tester,
    ) async {
      final store = MemoryStore();
      final account = signedOutAccount(store, NotesStore(store))
        ..links = FakeLinkFlows();
      await pumpLinkScreen(
        tester,
        Material(
          type: MaterialType.transparency,
          child: Center(
            child: SizedBox(
              width: 680,
              child: ListView(
                padding: const EdgeInsets.all(24),
                children: [LinkDevicePane(account: account, onUnlock: () {})],
              ),
            ),
          ),
        ),
        platform: TargetPlatform.macOS,
        brightness: brightness,
        size: const Size(800, 300),
      );
      await tester.pumpAndSettle();
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/link_desktop_${look}_not_unlocked.png'),
      );
    });

    final phonePages =
        <String, Future<void> Function(WidgetTester, FakeApprovingLink)>{
          'square': (tester, link) async {},
          'scanner': (tester, link) async {
            await tester.tap(find.text('Scan a code'));
          },
          'typed': (tester, link) async {
            await tester.tap(find.text('Type a code'));
          },
          'prompt': (tester, link) async {
            link.value = const LinkView(
              phase: LinkPhase.asking,
              peer: samsMac,
              via: LinkVia.scanned,
            );
          },
          'sent': (tester, link) async {
            link.value = const LinkView(phase: LinkPhase.done, peer: samsMac);
          },
          'ran_out': (tester, link) async {
            link.value = const LinkView(
              phase: LinkPhase.failed,
              failure: LinkFailure.ranOut,
            );
          },
        };
    for (final MapEntry(key: name, value: reach) in phonePages.entries) {
      testWidgets('phone $look, signed-in phone: $name', (tester) async {
        final (flows, account) = await ready(tester);
        await pumpLinkScreen(
          tester,
          Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => openLinkOnPhone(
                  context,
                  account: account,
                  onUnlock: () {},
                  authenticator: FakeUnlock(),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
          platform: TargetPlatform.iOS,
          brightness: brightness,
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        await reach(tester, flows.approval);
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/link_phone_${look}_approve_$name.png'),
        );
      });
    }
  }

  // Settings' first screen on a signed-in phone: Link a device sits straight
  // under the account, where it can be seen as Settings opens.
  for (final (phone, platform, size) in const [
    ('iphone', TargetPlatform.iOS, Size(393, 852)),
    ('android', TargetPlatform.android, Size(412, 915)),
  ]) {
    for (final (look, brightness) in const [
      ('dark', Brightness.dark),
      ('light', Brightness.light),
    ]) {
      testWidgets('$phone $look, Settings lists Link a device under the '
          'account', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        await pumpSettings(
          tester,
          size: size,
          asSheet: true,
          links: FakeLinkFlows(),
          brightness: brightness,
        );
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/link_settings_${phone}_$look.png'),
        );
      });
    }
  }
}
