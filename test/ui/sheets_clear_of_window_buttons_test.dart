import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/core/window_chrome.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/sync/spaces.dart';
import 'package:kapy_notes/ui/billing/pro_sheet.dart';
import 'package:kapy_notes/ui/import/import_notes.dart';
import 'package:kapy_notes/ui/join/joining_ui.dart';
import 'package:kapy_notes/ui/recaps/recap_drawer.dart';
import 'package:kapy_notes/ui/recaps/recap_story_view.dart';
import 'package:material_ui/material_ui.dart';

import '../billing/billing_fakes.dart';
import '../golden_test.dart' show goldenNotes, pumpForGolden, tapSettings;
import '../recaps/recap_fixtures.dart';
import '../recaps/recap_maker_fixtures.dart';
import '../recaps/recap_story_samples.dart';
import '../support/sharing_devices.dart'
    show Device, FakeSend, joiningOver, opener;
import '../support/window_buttons.dart';
import '../sync/fake_server.dart';
import '../test_fonts.dart';

class _Session extends ChangeNotifier {
  String? userId;
}

/// What a sheet, dialog or popover does under a Mac's close, minimise and
/// zoom buttons (KAP-1044): where its card would come within 8 of them, it
/// starts under the window's row they sit on, keeping its foot where it
/// was; in full screen,
/// where the buttons are gone, and wherever it stays clear of them, it lies
/// where it always has.
void main() {
  setUpAll(loadTestFonts);

  final settings = find.byKey(const ValueKey('settings-dialog-content'));

  /// Under the window's row, whose middle line the buttons sit on, on a
  /// whole point.
  double rowBottom() => (2 * WindowChrome.rowMiddle.value).ceilToDouble();

  Future<void> setText(WidgetTester tester, double text) async {
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  Future<void> fullScreen(WidgetTester tester, bool on) async {
    WindowChrome.fullScreen.value = on;
    await tester.pumpAndSettle();
  }

  /// Checks [card] out of full screen and in it, and gives where it lies
  /// in full screen.
  Future<Rect> expectClearOutOfFullScreen(
    WidgetTester tester,
    Finder card,
    String where,
  ) async {
    addTearDown(() => WindowChrome.fullScreen.value = false);
    await fullScreen(tester, true);
    final free = tester.getRect(card);
    expect(
      free.overlaps(windowButtonsKeepClear()),
      isTrue,
      reason: 'in full screen $where reaches the corner, at $free',
    );
    await fullScreen(tester, false);
    final clear = tester.getRect(card);
    expect(
      clear.top,
      rowBottom(),
      reason: '$where starts under the row the buttons sit on, at $clear',
    );
    expect(clear.left, free.left, reason: where);
    expect(clear.right, free.right, reason: where);
    expect(
      clear.bottom,
      greaterThanOrEqualTo(free.bottom),
      reason: '$where keeps its foot, at $clear rather than $free',
    );
    expect(
      tester.view.physicalSize.height - clear.bottom,
      greaterThanOrEqualTo(free.top),
      reason: '$where keeps as much room under it as it had over it',
    );
    expectClearOfWindowButtons(tester, where, within: card, atLeast: 3);
    // Back in full screen it keeps no strip for buttons that are gone.
    await fullScreen(tester, true);
    expect(tester.getRect(card), free, reason: where);
    return free;
  }

  /// Checks that out of full screen the words that run past [where]'s
  /// scrolling edge fade there (KAP-1055), so no line reads as cut in half:
  /// at its foot when it opens, and at its head once scrolled to its end.
  Future<void> expectFadeWhereCut(
    WidgetTester tester,
    Key fade,
    String where,
  ) async {
    await fullScreen(tester, false);
    expect(
      find.byKey(fade),
      findsOneWidget,
      reason: '$where fades at its foot',
    );
    final position = tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byKey(fade),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    expect(
      position.maxScrollExtent,
      greaterThan(0),
      reason: "$where's words run past its edge",
    );
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    expect(
      find.byKey(fade),
      findsOneWidget,
      reason: '$where fades at its head',
    );
    position.jumpTo(0);
    await tester.pump();
  }

  for (final (name, window) in const [
    ('the smallest window', Size(400, 520)),
    ('a 760 by 520 window', Size(760, 520)),
    ('a 1000 by 800 window', Size(1000, 800)),
  ]) {
    for (final text in const [1.0, 1.3, 2.0]) {
      testWidgets('on a Mac in $name at ${text}x text, Settings starts under '
          "the window's buttons and keeps its foot, and in full screen keeps "
          'no room for them', (tester) async {
        await setText(tester, text);
        await pumpForGolden(
          tester,
          size: window,
          brightness: Brightness.dark,
          platform: TargetPlatform.macOS,
          withUpdates: true,
        );
        await tapSettings(tester);
        await tester.pumpAndSettle();
        final free = await expectClearOutOfFullScreen(
          tester,
          settings,
          'Settings',
        );
        // In full screen it keeps its own margin all round.
        expect(free.top, window.height - free.bottom);
      });
    }
  }

  testWidgets('on a Mac in the smallest window at 2x text, Settings’ '
      'shortcuts list stays clear of the window buttons', (tester) async {
    await setText(tester, 2);
    await pumpForGolden(
      tester,
      size: const Size(400, 520),
      brightness: Brightness.dark,
      platform: TargetPlatform.macOS,
    );
    await tapSettings(tester);
    await tester.pumpAndSettle();
    final shortcuts = find.byKey(const ValueKey('settings-section-shortcuts'));
    await tester.ensureVisible(shortcuts);
    await tester.pumpAndSettle();
    await tester.tap(shortcuts);
    await tester.pumpAndSettle();
    expect(settings, findsOneWidget);
    expectClearOfWindowButtons(tester, 'Shortcuts', within: settings);
  });

  for (final (platform, window) in const [
    (TargetPlatform.macOS, Size(1440, 900)),
    (TargetPlatform.windows, Size(760, 520)),
    (TargetPlatform.linux, Size(760, 520)),
  ]) {
    testWidgets('on ${platform.name} in a ${window.width.round()} by '
        '${window.height.round()} window, where nothing is drawn over '
        'Settings, it keeps its own margin all round', (tester) async {
      await pumpForGolden(
        tester,
        size: window,
        brightness: Brightness.dark,
        platform: platform,
      );
      await tapSettings(tester);
      await tester.pumpAndSettle();
      final at = tester.getRect(settings);
      expect(at.top, window.height - at.bottom, reason: '$at');
    });
  }

  Future<BuildContext> pumpMac(
    WidgetTester tester,
    Size window,
    double text,
  ) async {
    await setText(tester, text);
    await pumpForGolden(
      tester,
      size: window,
      brightness: Brightness.dark,
      platform: TargetPlatform.macOS,
      withTasks: true,
    );
    return tester.element(find.byKey(const ValueKey('kapy-page-bar')));
  }

  testWidgets('on a Mac in the smallest window, the Pro sheet starts under '
      "the window's buttons", (tester) async {
    final context = await pumpMac(tester, const Size(400, 520), 1);
    final session = _Session();
    final billing = Billing(
      session: session,
      userId: () => session.userId,
      token: () => null,
      api: (_) => FakeBillingApi(),
      store: FakePurchaseStore(),
      launchWebCheckout: (_) async => true,
    );
    addTearDown(billing.dispose);
    showProSheet(context, billing: billing);
    await tester.pumpAndSettle();
    await expectClearOutOfFullScreen(
      tester,
      find
          .descendant(
            of: find.byType(ProSheet),
            matching: find.byType(Material),
          )
          .first,
      'the Pro sheet',
    );
  });

  testWidgets('on a Mac in a 760 by 520 window at 1.3x text, Import starts '
      "under the window's buttons", (tester) async {
    final context = await pumpMac(tester, const Size(760, 520), 1.3);
    showImportNotes(context, notes: goldenNotes);
    await tester.pumpAndSettle();
    await expectClearOutOfFullScreen(
      tester,
      find.byKey(const ValueKey('import-dialog')),
      'Import',
    );
  });

  testWidgets('on a Mac in a 600 by 520 window at 2x text, Import starts '
      "under the window's buttons with all of it in view", (tester) async {
    final context = await pumpMac(tester, const Size(600, 520), 2);
    showImportNotes(context, notes: goldenNotes);
    await tester.pumpAndSettle();
    await expectClearOutOfFullScreen(
      tester,
      find.byKey(const ValueKey('import-dialog')),
      'Import',
    );
    // Too narrow for the apps beside their steps, the apps come first and
    // an app's steps take their place (KAP-1055).
    await expectFadeWhereCut(
      tester,
      const ValueKey('import-list-fade'),
      "Import's list of apps",
    );
    final evernote = find.byKey(const ValueKey('import-app-evernote'));
    await tester.ensureVisible(evernote);
    await tester.pumpAndSettle();
    await tester.tap(evernote);
    await tester.pumpAndSettle();
    await expectClearOutOfFullScreen(
      tester,
      find.byKey(const ValueKey('import-dialog')),
      'Import',
    );
    await expectFadeWhereCut(
      tester,
      const ValueKey('import-body-fade'),
      "Import's steps",
    );
  });

  testWidgets('on a Mac in a 560 by 520 window at 2x text, Quick find stays '
      "8 from the window's buttons", (tester) async {
    await pumpMac(tester, const Size(560, 520), 2);
    await tester.tap(find.byKey(const ValueKey('kapy-page-bar')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('command-menu-field')),
      'e',
    );
    await tester.pumpAndSettle();
    final card = find.byKey(const ValueKey('command-menu'));
    addTearDown(() => WindowChrome.fullScreen.value = false);
    await fullScreen(tester, true);
    final free = tester.getRect(card);
    await fullScreen(tester, false);
    final clear = tester.getRect(card);
    // It grows up from the bar at the page's foot, so it gives up its top.
    expect(clear.bottom, free.bottom);
    expect(clear.top, rowBottom());
    expectClearOfWindowButtons(tester, 'Quick find', within: card);
  });

  /// The buttons' row as a window with [text] puts them, for a test of a
  /// surface on its own.
  void macWindow(WidgetTester tester, Size window, double text) {
    tester.view
      ..physicalSize = window
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = text;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    WindowChrome.placeButtons(WindowChrome.buttonsMiddle * text.clamp(1, 1.4));
  }

  group('Share', () {
    late FakeServer server;
    late Device sanjay;
    late Device priya;

    setUp(() {
      server = FakeServer();
      sanjay = Device(server, userId: 'user-1', device: 'a');
      priya = Device(server, userId: 'user-2', device: 'b');
    });

    tearDown(() {
      sanjay.dispose();
      priya.dispose();
    });

    testWidgets('on a Mac in the smallest window at 1.3x text, Share starts '
        "under the window's buttons", (tester) async {
      late Note note;
      await tester.runAsync(() async {
        await sanjay.boot();
        await priya.boot();
        note = sanjay.notes.create(body: 'Call with Arjun\nAgenda');
        await sanjay.sync.syncNow();
        await sanjay.sharing.shareNoteWithPeople(note.id, {
          priya.email: SpaceRole.member,
        });
        await priya.sharing.acceptInvite(server.outbox.single.token);
        await sanjay.sync.syncNow();
      });
      macWindow(tester, const Size(400, 520), 1.3);
      await tester.pumpWidget(
        JoiningScope.value(
          joining: joiningOver(FakeSend()),
          child: opener(
            sanjay.notes.byId(note.id)!,
            sanjay.sharing,
            pages: sanjay.pages,
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      await expectClearOutOfFullScreen(
        tester,
        find.byKey(const ValueKey('share-dialog')),
        'Share',
      );
      await expectFadeWhereCut(tester, const ValueKey('share-fade'), 'Share');
    });
  });

  group('recaps', () {
    late MakerWorld world;

    setUp(() => world = MakerWorld());
    tearDown(() => world.maker.dispose());

    testWidgets('on a Mac in the smallest window, a recap that opens beside '
        "its row starts under the window's buttons", (tester) async {
      await tester.runAsync(
        () => world.start(engine: ScriptedEngine([monthDigest, monthAnswer])),
      );
      macWindow(tester, const Size(400, 520), 1);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Builder(
            builder: (context) => Material(
              child: GestureDetector(
                onTap: () => showRecapDrawer(
                  context,
                  world.month,
                  maker: world.maker,
                  hooks: RecapDrawerHooks(
                    onAsk: (_) {},
                    saveAsNote: (_) {},
                    shareImage: (_, _, _) async {},
                    onManageAccounts: () {},
                    onSignIn: () {},
                    onUpgrade: () {},
                  ),
                  anchor: const Rect.fromLTWH(16, 64, 180, 28),
                ),
                child: const Text('Recap icon'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Recap icon'));
      await tester.pumpAndSettle();
      await expectClearOutOfFullScreen(
        tester,
        find.byKey(const ValueKey('recap-drawer')),
        'the recap',
      );
      await expectFadeWhereCut(
        tester,
        const ValueKey('recap-drawer-fade'),
        'the recap',
      );
    });
  });

  testWidgets('on a Mac in the smallest window, a recap story stays clear '
      "of the window's buttons", (tester) async {
    macWindow(tester, const Size(400, 520), 1);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Builder(
          builder: (context) => Center(
            child: GestureDetector(
              onTap: () => showRecapStory(
                context,
                story: sampleMonth(),
                actions: RecapStoryActions(
                  saveAsNote: (_) {},
                  shareImage: (_, _, _) async {},
                  onRemake: () {},
                  remakeCredits: 0,
                  onPruned: (_) {},
                ),
              ),
              child: const Text('Open recap'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open recap'));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expectClearOfWindowButtons(
      tester,
      'the recap story',
      within: find.byType(RecapStoryView),
      atLeast: 3,
    );
  });
}
