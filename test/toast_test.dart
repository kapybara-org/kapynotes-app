import 'dart:async';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart' show RenderParagraph, SemanticsNode;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/ui/context_menu.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';
import 'support/frames.dart';

Widget _harness(ValueChanged<BuildContext> onContext, {ThemeData? theme}) {
  final baseTheme = theme ?? KapyTheme.dark();
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: baseTheme.copyWith(
      textTheme: baseTheme.textTheme.apply(fontFamily: 'Roboto'),
    ),
    home: Scaffold(
      body: Builder(
        builder: (context) {
          onContext(context);
          return const SizedBox.expand();
        },
      ),
    ),
  );
}

void main() {
  setUpAll(loadTestFonts);
  setUp(() => Toast.debugAnimateLifetimeInTests = true);
  tearDown(() => Toast.debugAnimateLifetimeInTests = false);

  testWidgets('a waiting toast changes from progress to completion', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(_harness((value) => context = value));

    final progress = Toast.showProgress(context, 'Adding image…');
    await tester.pump();

    expect(find.text('Adding image…'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('toast-progress-indicator')),
      findsOneWidget,
    );

    progress.success('Image added');
    await tester.pump();

    expect(find.text('Adding image…'), findsNothing);
    expect(find.text('Image added'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('toast-progress-indicator')),
      findsNothing,
    );

    await tester.pump(const Duration(milliseconds: 2900));
    expect(find.text('Image added'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Image added'), findsNothing);
  });

  for (final platform in [TargetPlatform.macOS, TargetPlatform.iOS]) {
    testWidgets('on ${platform.name}, a waiting toast\'s spinner turns in '
        'steps, a frame a step, not one every refresh', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      late BuildContext context;
      await tester.pumpWidget(_harness((value) => context = value));
      final progress = Toast.showProgress(context, 'Exporting…');
      await tester.pump(const Duration(seconds: 1));

      final spinner = find.descendant(
        of: find.byKey(const ValueKey('toast-progress-indicator')),
        matching: find.byType(CircularProgressIndicator),
      );
      AnimationController turn() =>
          tester.widget<CircularProgressIndicator>(spinner).controller!;
      final at = turn().value;
      await tester.pump(const Duration(milliseconds: 200));
      expect(turn().value, isNot(at), reason: 'it still turns');
      expect(await framesAskedForInASecond(tester), lessThanOrEqualTo(6));

      progress.dismiss();
      await tester.pump(const Duration(seconds: 1));
    });
  }

  testWidgets('a toast closes by itself after three seconds', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(_harness((value) => context = value));

    Toast.show(context, 'Copied');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 2900));
    expect(find.text('Copied'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Copied'), findsNothing);
  });

  testWidgets('a second action follows the first, and either ends the toast '
      'as its own and runs, without what its going would do', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(_harness((value) => context = value));
    final ran = <String>[];

    for (final pick in ['Undo', 'View']) {
      Toast.show(
        context,
        'Moved to Archive',
        action: 'Undo',
        onAction: () => ran.add('Undo'),
        secondAction: 'View',
        onSecondAction: () => ran.add('View'),
        onGone: () => ran.add('gone'),
      );
      await tester.pump();
      expect(
        tester.getRect(find.text('Undo')).right,
        lessThan(tester.getRect(find.text('View')).left),
      );
      expect(
        tester.getRect(find.text('View')).right,
        lessThan(
          tester.getRect(find.byKey(const ValueKey('toast-close'))).left,
        ),
      );
      await tester.tap(find.text(pick));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Moved to Archive'), findsNothing);
    }
    expect(ran, ['Undo', 'View']);
  });

  testWidgets('a toast with an action closes after eight seconds', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(_harness((value) => context = value));

    Toast.show(
      context,
      'Closed "Groceries"',
      action: 'Reopen',
      onAction: () {},
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 7900));
    expect(find.text('Reopen'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Reopen'), findsNothing);
  });

  group("a toast's countdown bar, part drained", () {
    for (final (platform, name, size) in [
      (TargetPlatform.macOS, 'desktop', const Size(480, 140)),
      (TargetPlatform.iOS, 'phone', const Size(393, 140)),
    ]) {
      for (final dark in [false, true]) {
        for (final undo in [false, true]) {
          final look =
              '${name}_${undo ? 'undo' : 'plain'}_'
              '${dark ? 'dark' : 'light'}';
          testWidgets('looks right as $look', (tester) async {
            AppPlatform.debugTargetPlatformOverride = platform;
            addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
            tester.view.devicePixelRatio = 1;
            tester.view.physicalSize = size;
            addTearDown(tester.view.reset);
            late BuildContext context;
            await tester.pumpWidget(
              _harness(
                (value) => context = value,
                theme: dark ? KapyTheme.dark() : KapyTheme.light(),
              ),
            );

            if (undo) {
              Toast.show(
                context,
                'Note deleted',
                action: 'Undo',
                onAction: () {},
              );
            } else {
              Toast.show(context, 'Copied 1,234');
            }
            await tester.pump();
            await tester.pump(Duration(milliseconds: undo ? 3200 : 1200));

            expect(
              tester
                  .widget<FractionallySizedBox>(
                    find.byKey(const ValueKey('toast-countdown')),
                  )
                  .widthFactor,
              closeTo(0.6, 0.02),
            );
            await expectLater(
              find.byKey(const ValueKey('toast-repaint-boundary')),
              matchesGoldenFile('goldens/toast_countdown_$look.png'),
            );
          });
        }
      }
    }
  });

  group("a toast's countdown and close button", () {
    final bar = find.byKey(const ValueKey('toast-countdown'));
    final close = find.byKey(const ValueKey('toast-close'));

    double left(WidgetTester tester) =>
        tester.widget<FractionallySizedBox>(bar).widthFactor!;

    testWidgets('a bar drains over the toast\'s time', (tester) async {
      late BuildContext context;
      await tester.pumpWidget(_harness((value) => context = value));

      Toast.show(context, 'Copied');
      await tester.pump();
      expect(left(tester), 1);

      await tester.pump(const Duration(milliseconds: 1500));
      expect(left(tester), closeTo(0.5, 0.02));

      await tester.pump(const Duration(milliseconds: 1000));
      expect(left(tester), closeTo(1 / 6, 0.02));
    });

    testWidgets('a waiting toast has no bar, and a close button', (
      tester,
    ) async {
      late BuildContext context;
      await tester.pumpWidget(_harness((value) => context = value));

      final progress = Toast.showProgress(context, 'Adding image…');
      await tester.pump();
      await tester.pump(const Duration(seconds: 30));

      expect(bar, findsNothing);
      expect(find.text('Adding image…'), findsOneWidget);
      await tester.tap(close);
      await tester.pump();
      expect(find.text('Adding image…'), findsNothing);

      progress.success('Image added');
      await tester.pump();
      expect(find.text('Image added'), findsOneWidget);
      await tester.pump(Toast.plainLifetime);
    });

    testWidgets('the × closes it at once', (tester) async {
      late BuildContext context;
      await tester.pumpWidget(_harness((value) => context = value));

      Toast.show(context, 'Copied');
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(close);
      await tester.pump();

      expect(find.text('Copied'), findsNothing);
    });

    testWidgets('the × is named for a screen reader and has a tooltip', (
      tester,
    ) async {
      late BuildContext context;
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(_harness((value) => context = value));

      Toast.show(context, 'Copied');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final named = <SemanticsNode>[];
      bool collect(SemanticsNode node) {
        if (node.label == 'Close' && node.flagsCollection.isButton) {
          named.add(node);
        }
        node.visitChildren(collect);
        return true;
      }

      collect(
        tester
            .binding
            .renderViews
            .first
            .owner!
            .semanticsOwner!
            .rootSemanticsNode!,
      );
      expect(named, hasLength(1));
      expect(
        tester
            .widget<Tooltip>(
              find.descendant(of: close, matching: find.byType(Tooltip)),
            )
            .message,
        'Close',
      );
      handle.dispose();
    });

    testWidgets('the × closes a toast with an action as its time up does', (
      tester,
    ) async {
      late BuildContext context;
      await tester.pumpWidget(_harness((value) => context = value));
      var gone = 0;
      var undone = 0;

      Toast.show(
        context,
        'Note deleted',
        action: 'Undo',
        onAction: () => undone++,
        onGone: () => gone++,
      );
      await tester.pump();
      await tester.tap(close);
      await tester.pump();

      expect(find.text('Note deleted'), findsNothing);
      expect((gone, undone), (1, 0));
    });

    testWidgets('Undo still works up to the close', (tester) async {
      late BuildContext context;
      await tester.pumpWidget(_harness((value) => context = value));
      var gone = 0;
      var undone = 0;

      Toast.show(
        context,
        'Note deleted',
        action: 'Undo',
        onAction: () => undone++,
        onGone: () => gone++,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 4900));
      await tester.tap(find.text('Undo'));
      await tester.pump();

      expect(find.text('Note deleted'), findsNothing);
      expect((undone, gone), (1, 0));
    });

    testWidgets('the pointer on it holds the bar, and it goes on after', (
      tester,
    ) async {
      late BuildContext context;
      await tester.pumpWidget(_harness((value) => context = value));

      Toast.show(context, 'Copied');
      await tester.pump();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await tester.pump(const Duration(milliseconds: 1500));
      await mouse.moveTo(tester.getCenter(find.text('Copied')));
      await tester.pump();
      final held = left(tester);

      await tester.pump(const Duration(seconds: 30));
      expect(find.text('Copied'), findsOneWidget);
      expect(left(tester), held);

      await mouse.moveTo(Offset.zero);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1400));
      expect(find.text('Copied'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Copied'), findsNothing);
    });

    testWidgets('focus on the × holds the bar, and it goes on after', (
      tester,
    ) async {
      late BuildContext context;
      await tester.pumpWidget(_harness((value) => context = value));

      Toast.show(context, 'Copied');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1500));
      Focus.of(
        tester.element(
          find.descendant(of: close, matching: find.byType(KapyIcon)),
        ),
      ).requestFocus();
      await tester.pump();
      expect(FocusManager.instance.primaryFocus!.hasPrimaryFocus, isTrue);
      final held = left(tester);

      await tester.pump(const Duration(seconds: 30));
      expect(find.text('Copied'), findsOneWidget);
      expect(left(tester), held);

      FocusManager.instance.primaryFocus!.unfocus();
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1400));
      expect(find.text('Copied'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Copied'), findsNothing);
    });

    testWidgets('with motion turned down there is no bar, and the toast '
        'still closes on time', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      late BuildContext context;
      await tester.pumpWidget(_harness((value) => context = value));

      Toast.show(context, 'Copied');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1500));
      expect(bar, findsNothing);

      await tester.pump(const Duration(milliseconds: 1400));
      expect(find.text('Copied'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Copied'), findsNothing);
    });

    testWidgets('a long result stays five seconds, less than an action', (
      tester,
    ) async {
      late BuildContext context;
      await tester.pumpWidget(_harness((value) => context = value));

      Toast.showProgress(context, 'Adding video…').error(
        'big.mp4 (300 MB) is too big to add. Videos can be up to 25 MB. Try a '
        'shorter clip.',
        long: true,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 4900));
      expect(find.textContaining('is too big to add'), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 200));
      expect(find.textContaining('is too big to add'), findsNothing);
    });

    testWidgets('with a screen reader on, a toast with an action stays until '
        'its action or × is used, and a plain one keeps its time', (
      tester,
    ) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      late BuildContext context;
      await tester.pumpWidget(_harness((value) => context = value));
      var gone = 0;

      Toast.show(
        context,
        'Note deleted',
        action: 'Undo',
        onAction: () {},
        onGone: () => gone++,
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 60));
      expect(find.text('Note deleted'), findsOneWidget);
      expect(bar, findsNothing);
      expect(gone, 0);

      await tester.tap(close);
      await tester.pump();
      expect(find.text('Note deleted'), findsNothing);
      expect(gone, 1);

      Toast.show(context, 'Copied');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 3100));
      expect(find.text('Copied'), findsNothing);
    });
  });

  testWidgets('with the pointer on it a notice waits, and goes its time '
      'after the pointer leaves', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(_harness((value) => context = value));

    Toast.show(
      context,
      'Closed "Groceries"',
      action: 'Reopen',
      onAction: () {},
    );
    await tester.pump();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await tester.pump(const Duration(seconds: 2));
    await mouse.moveTo(tester.getCenter(find.text('Reopen')));
    await tester.pump();

    await tester.pump(const Duration(seconds: 30));
    expect(find.text('Reopen'), findsOneWidget);

    await mouse.moveTo(Offset.zero);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 5900));
    expect(find.text('Reopen'), findsOneWidget, reason: '6 of 8 s left');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Reopen'), findsNothing);
  });

  testWidgets('with focus on Reopen a notice waits, and goes its time after '
      'focus leaves', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(_harness((value) => context = value));

    Toast.show(
      context,
      'Closed "Groceries"',
      action: 'Reopen',
      onAction: () {},
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    Focus.of(tester.element(find.text('Reopen'))).requestFocus();
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, isNotNull);

    await tester.pump(const Duration(seconds: 30));
    expect(find.text('Reopen'), findsOneWidget);

    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 5900));
    expect(find.text('Reopen'), findsOneWidget, reason: '6 of 8 s left');
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Reopen'), findsNothing);
  });

  testWidgets('an Undo toast stays its full time with animations turned off', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    late BuildContext context;
    await tester.pumpWidget(_harness((value) => context = value));

    Toast.show(context, 'Removed Priya', action: 'Undo', onAction: () {});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 7900));
    expect(find.text('Undo'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Removed Priya'), findsNothing);
  });

  testWidgets('withdraw takes down only the toast that offers that action', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(_harness((value) => context = value));
    void reopen() {}
    void undo() {}

    Toast.show(context, 'Removed Priya', action: 'Undo', onAction: undo);
    await tester.pump();
    Toast.withdraw(reopen);
    await tester.pump();
    expect(find.text('Removed Priya'), findsOneWidget);

    Toast.withdraw(undo);
    await tester.pump();
    expect(find.text('Removed Priya'), findsNothing);
  });

  testWidgets('a waiting toast can complete before its first frame', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(_harness((value) => context = value));

    final progress = Toast.showProgress(context, 'Exporting notes…');
    progress.success('Export ready');
    await tester.pump();

    expect(find.text('Exporting notes…'), findsNothing);
    expect(find.text('Export ready'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('toast-progress-indicator')),
      findsNothing,
    );

    await tester.pump(Toast.plainLifetime + const Duration(milliseconds: 100));
    expect(find.text('Export ready'), findsNothing);
  });

  testWidgets('a progress toast stays above the mobile keyboard', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.reset);
    late BuildContext context;
    await tester.pumpWidget(_harness((value) => context = value));

    final progress = Toast.showProgress(context, 'Uploading…');
    await tester.pump();

    final positioned = tester.widget<Positioned>(
      find.ancestor(
        of: find.text('Uploading…'),
        matching: find.byType(Positioned),
      ),
    );
    expect(positioned.bottom, 296);

    progress.dismiss();
    await tester.pump();
  });

  testWidgets('uses a compact neutral pill with a clear status icon', (
    tester,
  ) async {
    Toast.debugAnimateLifetimeInTests = false;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(480, 140);
    addTearDown(tester.view.reset);
    late BuildContext context;
    await tester.pumpWidget(_harness((value) => context = value));

    Toast.show(context, 'Copied 1,234', icon: KapyIcons.copyRounded);
    await tester.pumpAndSettle();

    final surface = find.byKey(const ValueKey('toast-surface'));
    expect(tester.getSize(surface).height, 40);
    final decoration = tester.widget<Container>(surface).decoration;
    expect(decoration, isA<BoxDecoration>());
    final boxDecoration = decoration! as BoxDecoration;
    expect(boxDecoration.borderRadius, BorderRadius.circular(999));
    expect(boxDecoration.boxShadow, anyOf(isNull, isEmpty));
    expect(
      tester.widget<Text>(find.text('Copied 1,234')).style!.fontWeight,
      FontWeight.w400,
    );
    final icon = tester.widget<KapyIcon>(
      find.byKey(const ValueKey('toast-status-icon')),
    );
    expect(icon.size, 14);
    expect(icon.color, Theme.of(tester.element(surface)).colorScheme.primary);
    expect(icon.color, isNot(KapyTheme.darkPalette.chipCurrency));

    await expectLater(
      find.byKey(const ValueKey('toast-repaint-boundary')),
      matchesGoldenFile('goldens/toast_success_dark.png'),
    );
  });

  testWidgets('uses the error treatment cleanly on a light surface', (
    tester,
  ) async {
    Toast.debugAnimateLifetimeInTests = false;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(480, 140);
    addTearDown(tester.view.reset);
    late BuildContext context;
    await tester.pumpWidget(
      _harness((value) => context = value, theme: KapyTheme.light()),
    );

    Toast.show(context, 'Could not save', isError: true);
    await tester.pumpAndSettle();

    final icon = tester.widget<KapyIcon>(
      find.byKey(const ValueKey('toast-status-icon')),
    );
    expect(icon.icon, KapyIcons.errorOutlined);
    expect(icon.color, Theme.of(context).colorScheme.error);
    await expectLater(
      find.byKey(const ValueKey('toast-repaint-boundary')),
      matchesGoldenFile('goldens/toast_error_light.png'),
    );
  });
  group("a phone's notice", () {
    setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS);
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    Future<BuildContext> phone(
      WidgetTester tester, {
      Size size = const Size(393, 852),
    }) async {
      Toast.debugAnimateLifetimeInTests = false;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      late BuildContext context;
      await tester.pumpWidget(_harness((value) => context = value));
      return context;
    }

    final surface = find.byKey(const ValueKey('toast-surface'));
    final icon = find.byKey(const ValueKey('toast-status-icon'));
    final action = find.byKey(const ValueKey('toast-action'));

    testWidgets('is a card across the screen inside its 16 pt margins, with '
        '12 pt corners, the icon at its start and the action at its end', (
      tester,
    ) async {
      final context = await phone(tester);
      Toast.show(
        context,
        'Archived “Morning pages”',
        icon: KapyIcons.archiveOutlined,
        action: 'Undo',
        onAction: () {},
      );
      await tester.pumpAndSettle();

      final card = tester.getRect(surface);
      expect(card.left, 16);
      expect(card.width, 393 - 32);
      expect(card.height, 52 + 1.5, reason: '52 inside its hairline');
      final box = tester.widget<Container>(surface);
      expect(
        (box.decoration! as BoxDecoration).borderRadius,
        BorderRadius.circular(12),
      );
      expect(box.padding, const EdgeInsets.fromLTRB(16, 4, 4, 4));
      expect(tester.widget<KapyIcon>(icon).icon, KapyIcons.archiveOutlined);
      expect(tester.getTopLeft(icon).dx, card.left + 0.75 + 16);
      expect(tester.getTopRight(action).dx, card.right - 0.75 - 4 - 44);
      expect(
        tester.getCenter(icon).dy,
        moreOrLessEquals(tester.getCenter(action).dy, epsilon: 0.5),
      );
      expect(
        tester.getCenter(find.text('Archived “Morning pages”')).dy,
        moreOrLessEquals(tester.getCenter(action).dy, epsilon: 0.5),
      );
    });

    testWidgets('is 52 pt inside its hairline even with nothing but words, '
        'which sit in its middle', (tester) async {
      final context = await phone(tester);
      Toast.show(context, 'Copied');
      await tester.pumpAndSettle();

      final card = tester.getRect(surface);
      expect(card.height, 52 + 1.5);
      expect(
        tester.getCenter(find.text('Copied')).dy,
        moreOrLessEquals(card.center.dy, epsilon: 0.5),
      );
    });

    testWidgets("keeps the action in the app's accent", (tester) async {
      final context = await phone(tester);
      Toast.show(context, 'Removed Priya', action: 'Undo', onAction: () {});
      await tester.pumpAndSettle();

      expect(
        tester.widget<TextButton>(action).style!.foregroundColor!.resolve({}),
        KapyTheme.darkPalette.accentText,
      );
    });

    for (final (theme, palette) in [
      (KapyTheme.dark(), KapyTheme.darkPalette),
      (KapyTheme.light(), KapyTheme.lightPalette),
    ]) {
      testWidgets('is edged with the hairline the bar has, in '
          '${theme.brightness.name}', (tester) async {
        Toast.debugAnimateLifetimeInTests = false;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(393, 852);
        addTearDown(tester.view.reset);
        late BuildContext context;
        await tester.pumpWidget(
          _harness((value) => context = value, theme: theme),
        );
        Toast.show(context, 'Archived', action: 'Undo', onAction: () {});
        await tester.pumpAndSettle();

        final border =
            (tester.widget<Container>(surface).decoration! as BoxDecoration)
                    .border!
                as Border;
        expect(border.top.color, palette.edge);
        expect(border.top.width, 0.75);
      });
    }

    testWidgets('has no icon unless the notice brings one, so its words '
        'start at the edge', (tester) async {
      final context = await phone(tester);
      Toast.show(context, 'Sign in to open that link.');
      await tester.pumpAndSettle();

      expect(icon, findsNothing);
      expect(
        tester.getTopLeft(find.text('Sign in to open that link.')).dx,
        tester.getTopLeft(surface).dx + 0.75 + 16,
      );
      expect(tester.getSize(surface).width, 393 - 32);
    });

    testWidgets(
      "shows an error's own icon in the card's colours, with no red",
      (tester) async {
        final context = await phone(tester);
        Toast.show(context, 'Could not save', isError: true);
        await tester.pumpAndSettle();

        final glyph = tester.widget<KapyIcon>(icon);
        expect(glyph.icon, KapyIcons.errorOutlined);
        expect(glyph.color, KapyTheme.darkPalette.textSecondary);
        expect(glyph.color, isNot(Theme.of(context).colorScheme.error));
      },
    );

    testWidgets('an error reads in full, up to four lines', (tester) async {
      final context = await phone(tester);
      const message =
          'IMG_0042.MOV (312 MB) is too big to add. Videos can be up to 25 '
          'MB. Try a shorter clip. With Pro, Kapy Notes can make this video '
          'smaller so it fits.';
      Toast.show(context, message, isError: true);
      await tester.pumpAndSettle();

      final words = tester.renderObject<RenderParagraph>(find.text(message));
      expect(words.didExceedMaxLines, isFalse);
      final card = tester.getRect(surface);
      final box = tester.getRect(find.text(message));
      expect(card.contains(box.bottomRight), isTrue);
    });

    testWidgets('wraps long words to two lines inside the card, the action '
        'level with the first', (tester) async {
      final context = await phone(tester);
      const message =
          'Invited Carol again. They can see the note once they accept '
          'the invitation in their email and open the link.';
      Toast.show(
        context,
        message,
        icon: KapyIcons.checkCircleRounded,
        action: 'Undo',
        onAction: () {},
      );
      await tester.pumpAndSettle();

      final card = tester.getRect(surface);
      final words = tester.getRect(find.text(message));
      final line = tester.getSize(find.text('Undo')).height;
      expect(words.height, greaterThan(line * 1.5));
      expect(words.height, lessThan(line * 2.5));
      expect(card.contains(words.topLeft), isTrue);
      expect(card.contains(words.bottomRight), isTrue);
      expect(words.right, lessThanOrEqualTo(tester.getTopLeft(action).dx));
      expect(tester.getTopLeft(action).dy, card.top + 0.75 + 12);
      expect(tester.getTopLeft(icon).dy, lessThan(words.center.dy));
      expect(card.bottom - words.bottom, greaterThanOrEqualTo(12));
    });

    const longest =
        'For all of them, that’s another day in New York, where this event '
        'repeats. You can move only this one, or use your calendar.';
    for (final width in [320.0, 393.0]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('a question reads whole at $width pt and ${scale * 100}% '
            'text, its buttons under it when they can\'t sit beside it', (
          tester,
        ) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final context = await phone(tester, size: Size(width, 852));
          unawaited(
            Toast.ask(
              context,
              longest,
              icon: KapyIcons.calendarOutlined,
              no: 'Cancel',
              yes: 'Move this one',
            ),
          );
          await tester.pumpAndSettle();

          expect(tester.takeException(), isNull);
          final words = tester.renderObject<RenderParagraph>(
            find.text(longest),
          );
          expect(words.didExceedMaxLines, isFalse);
          final card = tester.getRect(surface);
          final box = tester.getRect(find.text(longest));
          final no = tester.getRect(action);
          final yes = tester.getRect(
            find.byKey(const ValueKey('toast-second-action')),
          );
          expect(card.width, width - 32);
          expect(card.contains(box.topLeft), isTrue);
          expect(card.contains(box.bottomRight), isTrue);
          expect(no.top, greaterThanOrEqualTo(box.bottom));
          expect(yes.top, greaterThanOrEqualTo(box.bottom));
          expect(
            no.right <= yes.left || no.bottom <= yes.top,
            isTrue,
            reason: 'Its buttons sit side by side, or one under the other.',
          );
          expect(card.contains(no.topLeft), isTrue);
          expect(card.contains(yes.bottomRight), isTrue);
          expect(card.right - yes.right, lessThan(16));
          final color = tester.widget<Text>(find.text(longest)).style!.color;
          expect(color, KapyTheme.darkPalette.textPrimary);
        });
      }
    }

    testWidgets('a short question keeps its buttons beside it', (tester) async {
      final context = await phone(tester);
      unawaited(
        Toast.ask(
          context,
          'Tell Carol?',
          icon: KapyIcons.groupOutlined,
          no: 'Cancel',
          yes: 'Send',
        ),
      );
      await tester.pumpAndSettle();

      final card = tester.getRect(surface);
      final words = tester.getRect(find.text('Tell Carol?'));
      final yes = tester.getRect(
        find.byKey(const ValueKey('toast-second-action')),
      );
      expect(card.height, 44 + 8 + 1.5);
      expect(yes.center.dy, moreOrLessEquals(words.center.dy, epsilon: 1));
      expect(words.right, lessThanOrEqualTo(tester.getTopLeft(action).dx));
    });

    testWidgets('a line about a change that wasn\'t made reads whole, '
        'without an error\'s colours', (tester) async {
      final context = await phone(tester, size: const Size(320, 852));
      const line =
          'Couldn’t change Weekly review. Your calendar changed it '
          'somewhere else since this device last looked, so nothing was '
          'changed here. Look again at it in your calendar, then try once '
          'more from here.';
      Toast.show(
        context,
        line,
        whole: true,
        action: 'Try again',
        onAction: () {},
      );
      await tester.pumpAndSettle();

      final words = tester.renderObject<RenderParagraph>(find.text(line));
      expect(words.didExceedMaxLines, isFalse);
      final card = tester.getRect(surface);
      final box = tester.getRect(find.text(line));
      expect(card.contains(box.bottomRight), isTrue);
      expect(tester.getTopLeft(action).dy, greaterThanOrEqualTo(box.bottom));
      expect(icon, findsNothing);
      expect(
        tester.widget<Text>(find.text(line)).style!.color,
        KapyTheme.darkPalette.textPrimary,
      );
    });

    for (final width in [320.0, 393.0]) {
      for (final scale in [1.0, 2.0]) {
        testWidgets('the longest line about a change that wasn\'t made reads '
            'whole at $width pt and ${scale * 100}% text', (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final context = await phone(tester, size: Size(width, 852));
          const line =
              "This changed in Google Calendar, so your change wasn't made.";
          Toast.show(
            context,
            line,
            whole: true,
            action: 'Try again',
            onAction: () {},
          );
          await tester.pumpAndSettle();

          final words = tester.renderObject<RenderParagraph>(find.text(line));
          expect(words.didExceedMaxLines, isFalse);
          final card = tester.getRect(surface);
          final box = tester.getRect(find.text(line));
          expect(card.contains(box.topLeft), isTrue);
          expect(card.contains(box.bottomRight), isTrue);
          expect(card.contains(tester.getRect(action).bottomRight), isTrue);
          expect(box.overlaps(tester.getRect(action)), isFalse);
        });
      }
    }

    testWidgets('stays above the keyboard at the same width', (tester) async {
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      final context = await phone(tester);
      Toast.show(context, 'Copied');
      await tester.pumpAndSettle();

      expect(tester.getRect(surface).bottom, 852 - 300 - 16);
      expect(tester.getSize(surface).width, 393 - 32);
    });

    testWidgets('keeps above the highest of what it keeps clear of', (
      tester,
    ) async {
      Toast.debugAnimateLifetimeInTests = false;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(393, 852);
      addTearDown(tester.view.reset);
      for (final order in [true, false]) {
        late BuildContext context;
        const low = ToastClearance(child: SizedBox(height: 60));
        const high = ToastClearance(child: SizedBox(height: 200));
        await tester.pumpWidget(
          MaterialApp(
            key: ValueKey(order),
            theme: KapyTheme.dark(),
            home: Scaffold(
              body: Builder(
                builder: (value) {
                  context = value;
                  return Align(
                    alignment: Alignment.bottomCenter,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: order
                          ? const [Expanded(child: low), Expanded(child: high)]
                          : const [Expanded(child: high), Expanded(child: low)],
                    ),
                  );
                },
              ),
            ),
          ),
        );
        Toast.show(context, 'Copied');
        await tester.pumpAndSettle();
        expect(
          tester.getRect(surface).bottom,
          852 - 200 - 16,
          reason: '$order',
        );
      }
    });

    testWidgets('stops at 480 pt wide on a tablet', (tester) async {
      final context = await phone(tester, size: const Size(1024, 768));
      Toast.show(context, 'Copied');
      await tester.pumpAndSettle();

      expect(tester.getSize(surface).width, 480);
      expect(tester.getCenter(surface).dx, 512);
    });
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.macOS]) {
    testWidgets("the action is in the app's own font on ${platform.name}", (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      Toast.debugAnimateLifetimeInTests = false;
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Builder(
              builder: (value) {
                context = value;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      );

      Toast.show(context, 'Archived', action: 'Undo', onAction: () {});
      await tester.pumpAndSettle();

      final style = tester
          .widget<RichText>(
            find.descendant(
              of: find.byKey(const ValueKey('toast-action')),
              matching: find.byType(RichText),
            ),
          )
          .text
          .style!;
      expect(style.fontFamily, AppFonts.ui);
      expect(style.fontFamilyFallback, AppFonts.uiFallback);
      expect(style.color, KapyTheme.darkPalette.accentText);
    });
  }

  testWidgets("a desktop's notice stays a pill sized to its words", (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    Toast.debugAnimateLifetimeInTests = false;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.reset);
    late BuildContext context;
    await tester.pumpWidget(_harness((value) => context = value));

    Toast.show(context, 'Archived', action: 'Undo', onAction: () {});
    await tester.pumpAndSettle();

    final surface = find.byKey(const ValueKey('toast-surface'));
    final box = tester.widget<Container>(surface);
    expect(
      (box.decoration! as BoxDecoration).borderRadius,
      BorderRadius.circular(999),
    );
    expect(box.padding, const EdgeInsets.fromLTRB(10, 8, 8, 8));
    expect(tester.getSize(surface).height, 45.5);
    expect(tester.getSize(surface).width, lessThan(200));
    final glyph = tester.widget<KapyIcon>(
      find.byKey(const ValueKey('toast-status-icon')),
    );
    expect(glyph.icon, KapyIcons.checkRounded);
    expect(glyph.size, 14);
    expect(glyph.color, Theme.of(context).colorScheme.primary);
    expect(
      tester
          .widget<TextButton>(find.byKey(const ValueKey('toast-action')))
          .style!
          .foregroundColor!
          .resolve({}),
      KapyTheme.darkPalette.accentText,
    );
  });

  testWidgets("a desktop's long question reads whole on a card, its buttons "
      'under it', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    Toast.debugAnimateLifetimeInTests = false;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
    addTearDown(tester.view.reset);
    late BuildContext context;
    await tester.pumpWidget(_harness((value) => context = value));
    const question =
        'For all of them, that’s another day in New York, where this event '
        'repeats. You can move only this one, or use your calendar.';
    unawaited(
      Toast.ask(
        context,
        question,
        icon: KapyIcons.calendarOutlined,
        no: 'Cancel',
        yes: 'Move this one',
      ),
    );
    await tester.pumpAndSettle();

    final surface = find.byKey(const ValueKey('toast-surface'));
    final words = tester.renderObject<RenderParagraph>(find.text(question));
    expect(words.didExceedMaxLines, isFalse);
    final box = tester.getRect(find.text(question));
    final yes = tester.getRect(
      find.byKey(const ValueKey('toast-second-action')),
    );
    expect(yes.top, greaterThanOrEqualTo(box.bottom));
    expect(tester.getRect(surface).contains(yes.bottomRight), isTrue);
    expect(
      (tester.widget<Container>(surface).decoration! as BoxDecoration)
          .borderRadius,
      BorderRadius.circular(AppRadii.surface),
    );
  });

  group("a desktop's notice beside the notes list", () {
    setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS);
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

    final surface = find.byKey(const ValueKey('toast-surface'));

    /// A window [width] wide laid out as Home's: the 76 wide rail, the notes
    /// list as wide as [list] says beside it, the page, and Kapy AI's panel
    /// [panel] wide at the right.
    Future<BuildContext> window(
      WidgetTester tester, {
      double width = 820,
      ValueNotifier<double>? list,
      double foot = 0,
      double panel = 0,
    }) async {
      Toast.debugAnimateLifetimeInTests = false;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 800);
      addTearDown(tester.view.reset);
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey((width, list?.value, foot, panel)),
          theme: KapyTheme.dark(),
          home: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(width: 76),
              if (list != null)
                ToastClearance.beside(
                  child: ValueListenableBuilder(
                    valueListenable: list,
                    builder: (_, value, _) => SizedBox(
                      width: value,
                      child: Column(
                        children: [
                          const Spacer(),
                          if (foot > 0)
                            ToastClearance(child: SizedBox(height: foot)),
                        ],
                      ),
                    ),
                  ),
                ),
              Expanded(
                child: Builder(
                  builder: (value) {
                    context = value;
                    return const SizedBox.expand();
                  },
                ),
              ),
              if (panel > 0)
                ToastClearance.beside(child: SizedBox(width: panel)),
            ],
          ),
        ),
      );
      return context;
    }

    ValueNotifier<double> listOf(double width) {
      final list = ValueNotifier(width);
      addTearDown(list.dispose);
      return list;
    }

    void opened(BuildContext context) => Toast.show(
      context,
      "Opened yesterday's 3 notes",
      action: 'Undo',
      onAction: () {},
    );

    testWidgets('centres on the page beside the list, clear of it, at every '
        'width the list stands beside the page', (tester) async {
      // 720 is the narrowest window with the list beside the page, which
      // then has the least the list ever leaves it: 324 and 320.
      for (final (width, list) in [
        (720.0, 324.0),
        (820.0, 336.0),
        (1280.0, 336.0),
      ]) {
        opened(await window(tester, width: width, list: listOf(list)));
        await tester.pumpAndSettle();

        final page = 76 + list;
        expect(
          tester.getCenter(surface).dx,
          (page + width) / 2,
          reason: '$width',
        );
        expect(
          tester.getRect(surface).left,
          greaterThanOrEqualTo(page + 16),
          reason: '$width',
        );
      }
    });

    testWidgets("and between the list and Kapy AI's panel", (tester) async {
      opened(await window(tester, width: 1280, list: listOf(336), panel: 360));
      await tester.pumpAndSettle();

      expect(tester.getCenter(surface).dx, (412 + 920) / 2);
      expect(tester.getRect(surface).right, lessThanOrEqualTo(920 - 16));
    });

    testWidgets('wraps its words inside the narrowest page rather than '
        'reach over the list', (tester) async {
      final context = await window(tester, width: 720, list: listOf(324));
      Toast.show(
        context,
        'Moved 12 notes to Hidden Notes. Choose Hidden in the notes filter to '
        'find them.',
      );
      await tester.pumpAndSettle();

      expect(tester.getSize(surface).width, 320 - 32);
      expect(tester.getRect(surface).left, 400 + 16);
    });

    testWidgets('centres on the window where the room beside what it keeps '
        'beside is narrower than the least page the list leaves', (
      tester,
    ) async {
      for (final (width, list, panel, centre) in [
        // 319 beside the list, then 320.
        (731.0, 336.0, 0.0, 731 / 2),
        (732.0, 336.0, 0.0, (412 + 732) / 2),
        // The list open over a new window's page.
        (600.0, 336.0, 0.0, 300.0),
        // The list beside the page and Kapy AI over it.
        (1100.0, 336.0, 372.0, 550.0),
      ]) {
        opened(
          await window(tester, width: width, list: listOf(list), panel: panel),
        );
        await tester.pumpAndSettle();

        expect(tester.getCenter(surface).dx, centre, reason: '$width');
      }
    });

    testWidgets('centres on the window with the list slid shut, as with no '
        'list at all', (tester) async {
      for (final list in [listOf(0), null]) {
        opened(await window(tester, list: list));
        await tester.pumpAndSettle();

        expect(tester.getCenter(surface).dx, 410);
      }
    });

    testWidgets('follows the list as it opens and shuts', (tester) async {
      final list = listOf(0);
      opened(await window(tester, list: list));
      await tester.pumpAndSettle();
      expect(tester.getCenter(surface).dx, 410);

      list.value = 336;
      await tester.pumpAndSettle();
      expect(tester.getCenter(surface).dx, (412 + 820) / 2);

      list.value = 0;
      await tester.pumpAndSettle();
      expect(tester.getCenter(surface).dx, 410);
    });

    testWidgets('centres on the window under a dialog, and on the page again '
        'once it closes', (tester) async {
      final context = await window(tester, list: listOf(336));
      late BuildContext dialog;
      unawaited(
        showDialog<void>(
          context: context,
          builder: (value) {
            dialog = value;
            return const SizedBox(width: 200, height: 200);
          },
        ),
      );
      await tester.pumpAndSettle();
      Toast.show(dialog, 'Copied');
      await tester.pumpAndSettle();
      expect(tester.getCenter(surface).dx, 410);

      Navigator.pop(dialog);
      await tester.pumpAndSettle();
      expect(tester.getCenter(surface).dx, (412 + 820) / 2);
    });

    // Parity item 64: a menu took it to the middle of the window, over the
    // list, until it closed.
    testWidgets('keeps its place under a menu and a menu from it, and centres '
        "on the window under a dialog a menu's item opens", (tester) async {
      final context = await window(tester, list: listOf(336));
      opened(context);
      await tester.pumpAndSettle();
      const page = (412 + 820) / 2;
      expect(tester.getCenter(surface).dx, page);

      Future<String?> menu(BuildContext over, String item) =>
          showKapyContextMenu<String>(
            context: over,
            globalPosition: const Offset(500, 200),
            items: [PopupMenuItem(value: item, child: Text(item))],
          );
      unawaited(menu(context, 'Tags'));
      await tester.pumpAndSettle();
      expect(tester.getCenter(surface).dx, page);
      unawaited(menu(tester.element(find.text('Tags')), 'Work'));
      await tester.pumpAndSettle();
      expect(tester.getCenter(surface).dx, page);

      Navigator.pop(context);
      await tester.pumpAndSettle();
      Navigator.pop(context);
      await tester.pumpAndSettle();
      expect(find.text('Tags'), findsNothing);
      expect(tester.getCenter(surface).dx, page);

      // As a shortcut can open one over a menu still open.
      unawaited(menu(context, 'Copy'));
      await tester.pumpAndSettle();
      unawaited(
        showDialog<void>(
          context: tester.element(find.text('Copy')),
          builder: (_) => const SizedBox(width: 200, height: 200),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getCenter(surface).dx, 410);
      Navigator.pop(context);
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsOneWidget);
      expect(tester.getCenter(surface).dx, page);
      Navigator.pop(context);
      await tester.pumpAndSettle();
      expect(tester.getCenter(surface).dx, page);

      unawaited(
        menu(context, 'Rename').then((_) {
          if (context.mounted) {
            unawaited(
              showDialog<void>(
                context: context,
                builder: (_) => const SizedBox(width: 200, height: 200),
              ),
            );
          }
        }),
      );
      await tester.pumpAndSettle();
      expect(tester.getCenter(surface).dx, page);
      await tester.tap(find.text('Rename'));
      await tester.pumpAndSettle();
      expect(find.text('Rename'), findsNothing);
      expect(tester.getCenter(surface).dx, 410);
    });

    testWidgets("keeps its place under a popover, as the tag list a menu's "
        'Tags opens', (tester) async {
      final context = await window(tester, list: listOf(336));
      opened(context);
      await tester.pumpAndSettle();
      const page = (412 + 820) / 2;

      unawaited(
        showKapyContextMenu<String>(
          context: context,
          globalPosition: const Offset(500, 200),
          items: const [PopupMenuItem(value: 'Tags', child: Text('Tags'))],
        ).then((_) {
          if (context.mounted) {
            unawaited(
              showKapyPopover<void>(
                context: context,
                barrierLabel: 'Close tags',
                pageBuilder: (_, _, _) => const Center(child: Text('Work')),
              ),
            );
          }
        }),
      );
      await tester.pumpAndSettle();
      expect(tester.getCenter(surface).dx, page);
      await tester.tap(find.text('Tags'));
      await tester.pump();
      expect(tester.getCenter(surface).dx, page);
      await tester.pumpAndSettle();
      expect(find.text('Work'), findsOneWidget);
      expect(tester.getCenter(surface).dx, page);

      Navigator.pop(context);
      await tester.pumpAndSettle();
      expect(find.text('Work'), findsNothing);
      expect(tester.getCenter(surface).dx, page);
    });

    testWidgets("keeps above the list's foot where it centres on the window "
        'over the list, and not where it keeps beside the list or the list '
        'is slid shut', (tester) async {
      for (final (width, list, panel, centre, bottom) in [
        (820.0, 336.0, 0.0, 616.0, 800.0 - 24),
        (600.0, 336.0, 0.0, 300.0, 800.0 - 80),
        (600.0, 0.0, 300.0, 300.0, 800.0 - 24),
      ]) {
        opened(
          await window(
            tester,
            width: width,
            list: listOf(list),
            foot: 64,
            panel: panel,
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.getCenter(surface).dx, centre, reason: '$width $list');
        expect(tester.getRect(surface).bottom, bottom, reason: '$width $list');
      }
    });

    testWidgets("leaves a phone's card on the window", (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      opened(await window(tester, width: 1024, list: listOf(336)));
      await tester.pumpAndSettle();

      expect(tester.getCenter(surface).dx, 512);
      expect(tester.getSize(surface).width, 480);
    });

    testWidgets("leaves a phone's card stepping down under a menu, as under "
        'anything over its bar', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.android;
      Toast.debugAnimateLifetimeInTests = false;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.reset);
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Builder(
            builder: (value) {
              context = value;
              return const Align(
                alignment: Alignment.bottomCenter,
                child: ToastClearance(child: SizedBox(width: 400, height: 100)),
              );
            },
          ),
        ),
      );
      Toast.show(context, 'Copied');
      await tester.pumpAndSettle();
      expect(tester.getRect(surface).bottom, 800 - 100 - 16);

      unawaited(
        showKapyContextMenu<void>(
          context: context,
          globalPosition: const Offset(200, 300),
          items: const [PopupMenuItem(child: Text('Copy'))],
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getRect(surface).bottom, greaterThan(800 - 100 - 16));
    });
  });

  for (final (platform, size) in [
    (TargetPlatform.iOS, const Size(390, 844)),
    (TargetPlatform.macOS, const Size(1280, 800)),
  ]) {
    for (final undo in [false, true]) {
      testWidgets('on ${platform.name}, a tap on a notice '
          '${undo ? 'with' : 'without'} Undo never lands on what is under it', (
        tester,
      ) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        Toast.debugAnimateLifetimeInTests = false;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = size;
        addTearDown(tester.view.reset);
        var under = 0;
        var undone = 0;
        late BuildContext context;
        await tester.pumpWidget(
          MaterialApp(
            theme: KapyTheme.dark(),
            home: Builder(
              builder: (value) {
                context = value;
                return TextButton(
                  key: const ValueKey('under'),
                  onPressed: () => under++,
                  child: const SizedBox.expand(),
                );
              },
            ),
          ),
        );

        Toast.show(
          context,
          'Archived',
          action: undo ? 'Undo' : null,
          onAction: undo ? () => undone++ : null,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Archived'));
        await tester.pump();
        expect(under, 0);

        await tester.tapAt(
          tester.getTopLeft(find.byKey(const ValueKey('toast-surface'))) -
              const Offset(0, 8),
        );
        await tester.pump();
        expect(under, 1, reason: 'just outside the card, it reaches');
        if (undo) {
          await tester.tap(find.text('Undo'));
          await tester.pump();
          expect(undone, 1);
          expect(under, 1);
        }
      });
    }
  }
  group("a toast's onGone", () {
    testWidgets('runs once its time is up, and never after its action', (
      tester,
    ) async {
      late BuildContext context;
      await tester.pumpWidget(_harness((value) => context = value));
      var gone = 0;
      var undone = 0;

      Toast.show(
        context,
        'Note deleted',
        action: 'Undo',
        onAction: () => undone++,
        onGone: () => gone++,
      );
      await tester.pump();
      await tester.pump(
        Toast.actionLifetime - const Duration(milliseconds: 100),
      );
      expect(gone, 0);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Note deleted'), findsNothing);
      expect(gone, 1);

      Toast.show(
        context,
        'Note deleted',
        action: 'Undo',
        onAction: () => undone++,
        onGone: () => gone++,
      );
      await tester.pump();
      await tester.tap(find.text('Undo'));
      await tester.pump(Toast.actionLifetime * 2);
      expect(undone, 1);
      expect(gone, 1);
    });

    testWidgets('runs as another toast takes its place', (tester) async {
      late BuildContext context;
      await tester.pumpWidget(_harness((value) => context = value));
      final gone = <String>[];

      Toast.show(
        context,
        'Note deleted',
        action: 'Undo',
        onAction: () {},
        onGone: () => gone.add('first'),
      );
      await tester.pump();
      Toast.show(
        context,
        '2 notes deleted',
        action: 'Undo',
        onAction: () {},
        onGone: () => gone.add('second'),
      );
      expect(gone, ['first']);
      await tester.pump();
      expect(find.text('2 notes deleted'), findsOneWidget);

      Toast.show(context, 'Copied');
      expect(gone, ['first', 'second']);
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('never runs for a toast still showing as the app closes', (
      tester,
    ) async {
      late BuildContext context;
      await tester.pumpWidget(_harness((value) => context = value));
      var gone = 0;

      Toast.show(
        context,
        'Note deleted',
        action: 'Undo',
        onAction: () {},
        onGone: () => gone++,
      );
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await tester.pump(Toast.actionLifetime * 2);
      expect(gone, 0);

      await tester.pumpWidget(_harness((value) => context = value));
      Toast.show(context, 'Copied');
      await tester.pump(const Duration(seconds: 2));
      expect(gone, 0);
    });
  });
}
