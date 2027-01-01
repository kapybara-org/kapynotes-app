import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/core/window_chrome.dart';
import 'package:kapy_notes/ui/spaces_rail.dart' show SpacesRail;
import 'package:kapy_notes/ui/window_pane.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_kapy_ai.dart';
import 'golden_test.dart' show pumpForGolden, goldenNotes;
import 'test_fonts.dart';
import 'ui/calendar_harness.dart';

/// Every pane that lies over a page in a narrow window, on each computer:
/// beside the rail, clear of the window's own buttons, and cutting through
/// no button in the row across the window above it.
void main() {
  setUpAll(loadTestFonts);

  Finder key(String name) => find.byKey(ValueKey(name));

  Future<void> open(WidgetTester tester, String button) async {
    if (key(button).hitTestable().evaluate().isEmpty) {
      await tester.tap(key('page-more'));
      await tester.pumpAndSettle();
      button = switch (button) {
        'page-calendar' => 'page-more-show-calendar',
        _ => button.replaceFirst('page-', 'page-more-'),
      };
    }
    await tester.tap(key(button).first);
    await tester.pumpAndSettle();
  }

  final panes = <String, Future<String> Function(WidgetTester tester)>{
    'Kapy AI': (tester) async {
      await open(tester, 'page-kapy-ai');
      return 'kapy-ai-overlay';
    },
    "the calendar's panel": (tester) async {
      await open(tester, 'page-calendar');
      return 'calendar-panel-overlay';
    },
    "a task's pane": (tester) async {
      await tester.tap(key('rail-tasks'));
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Call the bank').first);
      await tester.pumpAndSettle();
      // In a page of one column it takes the page, as Calendar's does
      // (KAP-1076).
      return key('task-page-pane').evaluate().isNotEmpty
          ? 'task-page-pane'
          : 'task-panel-overlay';
    },
  };

  /// A window [width] wide on [platform], with the pane [show] opens over
  /// its page, at the text size [scale] where given; the pane's own finder.
  Future<Finder> showPane(
    WidgetTester tester,
    TargetPlatform platform,
    Future<String> Function(WidgetTester tester) show,
    double width, {
    double? scale,
  }) async {
    final wasAvailable = kapyAiAvailable;
    kapyAiAvailable = true;
    addTearDown(() => kapyAiAvailable = wasAvailable);
    await pumpForGolden(
      tester,
      size: const Size(1440, 760),
      brightness: Brightness.light,
      platform: platform,
      calendars: await boardSource(tester),
      kapyAi: FakeKapyAi(),
      withTasks: true,
      sidebarVisible: false,
    );
    goldenNotes.create(
      body:
          'Errands\n'
          '☐ Renew the passport before the trip to Lisbon in the '
          'spring\n'
          '☐ Find the receipts for the new laptop and send them on\n'
          '☐ Call the bank\n'
          '☐ Water the plants',
    );
    if (scale != null) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }
    await tester.pumpAndSettle();
    tester.view.physicalSize = Size(width, 720);
    await tester.pumpAndSettle();
    return key(await show(tester));
  }

  /// The way to the list and New, each where a click reaches it, beside a
  /// pane at [at] and over its scrim (KAP-1038).
  void listAndNewInReach(WidgetTester tester, Rect at) {
    for (final button in ['page-show-list', 'page-new']) {
      expect(
        key(button).hitTestable(),
        findsOneWidget,
        reason: '$button with the pane at $at',
      );
      expect(
        tester.getRect(key(button)).overlaps(at),
        isFalse,
        reason: '$button at ${tester.getRect(key(button))}, the pane at $at',
      );
    }
  }

  for (final (platform, name) in [
    (TargetPlatform.macOS, 'a Mac'),
    (TargetPlatform.windows, 'Windows'),
    (TargetPlatform.linux, 'Linux'),
  ]) {
    for (final MapEntry(key: pane, value: show) in panes.entries) {
      for (final width in [400.0, 600.0, 700.0, 759.0]) {
        testWidgets('on $name ${width.toInt()} wide, $pane over the page '
            'stands beside the rail, clear of the window\'s buttons, and '
            'cuts through no button in the row', (tester) async {
          final overlay = await showPane(tester, platform, show, width);
          expect(overlay, findsOneWidget);
          final at = tester.getRect(overlay);

          final rail = tester.getRect(
            find
                .ancestor(
                  of: find.byType(SpacesRail),
                  matching: find.byType(WindowPane),
                )
                .first,
          );
          expect(
            at.left,
            greaterThanOrEqualTo(rail.right),
            reason: 'the pane at $at, the rail at $rail',
          );

          final buttons = switch (platform) {
            TargetPlatform.macOS => Rect.fromLTWH(
              0,
              0,
              WindowChrome.trafficLightsWidth,
              WindowChrome.rowMiddle.value + WindowChrome.buttonSize / 2,
            ),
            TargetPlatform.windows => Rect.fromLTWH(
              width - WindowChrome.captionWidth,
              0,
              WindowChrome.captionWidth,
              WindowChrome.captionHeight,
            ),
            _ => Rect.zero,
          };
          expect(
            at.overlaps(buttons),
            isFalse,
            reason: "the pane at $at, the window's buttons at $buttons",
          );

          // Each of the row's buttons stands wholly beside the pane or
          // wholly under it, never cut by its edge.
          final row = find.descendant(
            of: key('page-toolbar'),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget.key is ValueKey<String> &&
                  (widget.key! as ValueKey<String>).value.startsWith('page-') &&
                  widget.key != const ValueKey('page-tabs-row'),
            ),
          );
          for (final element in row.evaluate()) {
            final box = element.renderObject;
            if (box is! RenderBox || !box.attached || !box.hasSize) continue;
            final rect = box.localToGlobal(Offset.zero) & box.size;
            if (rect.isEmpty) continue;
            final inside =
                at.left <= rect.left + 0.5 &&
                rect.right <= at.right + 0.5 &&
                at.top <= rect.top + 0.5 &&
                rect.bottom <= at.bottom + 0.5;
            expect(
              inside || !rect.deflate(0.5).overlaps(at),
              isTrue,
              reason: '${element.widget.key} at $rect, the pane at $at',
            );
          }

          if (pane != "a task's pane") listAndNewInReach(tester, at);

          if (pane == 'Kapy AI') {
            for (final part in ['kapy-ai-close', 'kapy-ai-field']) {
              final rect = tester.getRect(key(part).first);
              expect(
                at.contains(rect.topLeft) && at.contains(rect.bottomRight),
                isTrue,
                reason: '$part at $rect is whole in the pane at $at',
              );
              expect(key(part).hitTestable(), findsWidgets, reason: part);
            }
          }
        });
      }
    }
  }

  for (final (platform, name) in [
    (TargetPlatform.macOS, 'a Mac'),
    (TargetPlatform.windows, 'Windows'),
    (TargetPlatform.linux, 'Linux'),
  ]) {
    for (final pane in ['Kapy AI', "the calendar's panel"]) {
      for (final scale in [1.3, 2.0]) {
        testWidgets('on $name 400 wide at ${scale}x text, $pane over the '
            'page leaves the way to the list and New in reach', (tester) async {
          final overlay = await showPane(
            tester,
            platform,
            panes[pane]!,
            400,
            scale: scale,
          );
          listAndNewInReach(tester, tester.getRect(overlay));
        });
      }
    }
  }
}
