import 'package:flutter/gestures.dart' show kDoubleTapTimeout;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/core/window_chrome.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ask_bar.dart' show KapyBarEdge;
import 'package:kapy_notes/ui/side_panel.dart' show RightCut;
import 'package:material_ui/material_ui.dart';

import 'golden_test.dart' show pumpForGolden, goldenNotes;
import 'test_fonts.dart';

/// A note whose first two tasks run long, so "Which is more important?"
/// stacks its choices if the page is squeezed, and three short ones under
/// them in Up next.
const _errands =
    'Errands\n'
    '☐ Renew the passport before the trip to Lisbon in the spring, and ask '
    'at the post office about the photos\n'
    '☐ Find the receipts for the new laptop and the desk chair and send '
    'them on\n'
    '☐ Call the bank\n'
    '☐ Water the plants\n'
    '☐ Book flights';

const _rows = ['Call the bank', 'Water the plants', 'Book flights'];

final _field = find.byKey(const ValueKey('task-row-field'));

/// The task's panel, or in a page of one column its pane over the page,
/// under its way back (KAP-1076).
final _panel = find.byWidgetPredicate(
  (widget) =>
      widget.key == const ValueKey('task-panel') ||
      widget.key == const ValueKey('task-pane'),
);

/// The pane over the page: over its right side, or taking it all in a page
/// of one column.
final _over = find.byWidgetPredicate(
  (widget) =>
      widget.key == const ValueKey('task-panel-overlay') ||
      widget.key == const ValueKey('task-page-pane'),
);

/// Whether a task's pane takes the whole page, the list kept under it.
bool _taken() =>
    find.byKey(const ValueKey('task-page-pane')).evaluate().isNotEmpty;
final _pair = find.text('Which is more important?');

void main() {
  setUpAll(loadTestFonts);

  Future<void> openTasks(
    WidgetTester tester, {
    required Size size,
    required TargetPlatform platform,
    bool list = true,
    bool clearOfBar = true,
    Brightness brightness = Brightness.light,
  }) async {
    await pumpForGolden(
      tester,
      size: size,
      brightness: brightness,
      withNote: false,
      withTasks: true,
      sidebarVisible: list,
      platform: platform,
    );
    goldenNotes.create(body: _errands);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('rail-tasks')));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pumpAndSettle();
    // A row the bar at the page's foot covers is scrolled clear of it first,
    // as a person would before clicking it.
    final bar = find.byKey(const ValueKey('kapy-page-bar'));
    final last = find.text(_rows.last).first;
    if (clearOfBar &&
        bar.evaluate().isNotEmpty &&
        tester.getRect(last).bottom > tester.getRect(bar).top) {
      final list = tester.state<ScrollableState>(
        find.ancestor(of: last, matching: find.byType(Scrollable)).first,
      );
      list.position.jumpTo(list.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(last).bottom,
        lessThan(tester.getRect(bar).top),
        reason: "the page's last row scrolls clear of the bar",
      );
    }
  }

  /// Where the page's tasks and the pair's question are.
  Map<String, Rect> places(WidgetTester tester) => {
    for (final words in [..._rows, 'Which is more important?'])
      words: tester.getRect(find.text(words).first),
  };

  /// Whether the panel, at its right edge or over the page, covers [at].
  bool covered(WidgetTester tester, Offset at) =>
      _panel.evaluate().isNotEmpty && tester.getRect(_panel).contains(at);

  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
  }

  for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
    for (final width in [600.0, 760.0, 1000.0, 1200.0]) {
      for (final list in [true, false]) {
        final where =
            '${platform.name}, ${width.toInt()} wide, the list '
            '${list ? 'open' : 'hidden'}';

        testWidgets('opening and closing a task leaves the tasks where they '
            'are, $where', (tester) async {
          await openTasks(
            tester,
            size: Size(width, 720),
            platform: platform,
            list: list,
          );
          expect(_pair, findsOneWidget);
          final before = places(tester);
          await tester.tap(find.text('Water the plants').first);
          await tester.pump();
          expect(_panel, findsOneWidget, reason: 'a click opens it at once');
          // Where the pane takes the page, the tasks wait under it.
          if (!_taken()) expect(places(tester), before);
          await tester.pumpAndSettle();
          if (!_taken()) expect(places(tester), before);

          // Past a double-click's time, so the click is a click of its own.
          await tester.pump(kDoubleTapTimeout);
          // Taking the page, the pane has its way back in Done's place.
          await tester.tap(
            find.byKey(
              ValueKey(_taken() ? 'calendar-details-back' : 'task-done'),
            ),
          );
          await tester.pumpAndSettle();
          expect(_panel, findsNothing);
          expect(places(tester), before);

          await tester.tap(find.text('Call the bank').first);
          await tester.pumpAndSettle();
          expect(_panel, findsOneWidget);
          if (!_taken()) expect(places(tester), before);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await tester.pumpAndSettle();
          expect(_panel, findsNothing);
          expect(places(tester), before);
          await settle(tester);
        });

        testWidgets('a slow double-click, its second click late in '
            "the double-click's time, still changes the words of the task, "
            'wherever on its row, $where', (tester) async {
          await openTasks(
            tester,
            size: Size(width, 720),
            platform: platform,
            list: list,
          );
          final words = find.text('Water the plants').first;
          Rect row() => tester.getRect(
            find
                .ancestor(
                  of: words,
                  matching: find.byWidgetPredicate(
                    (widget) => widget.runtimeType.toString() == '_TaskRow',
                  ),
                )
                .first,
          );
          for (final at in <Offset Function()>[
            () => tester.getCenter(words),
            () => Offset(row().right - 16, row().center.dy),
          ]) {
            final spot = at();
            await tester.tapAt(spot);
            // Frame by frame, as a screen draws, to late in the time a
            // second click makes a double-click.
            for (var ms = 0; ms < 260; ms += 20) {
              await tester.pump(const Duration(milliseconds: 20));
            }
            await tester.tapAt(spot);
            await tester.pumpAndSettle();
            expect(
              _field,
              findsOneWidget,
              reason: 'the second click at $spot went to the panel',
            );
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            await tester.pumpAndSettle();
            if (_panel.evaluate().isNotEmpty) {
              await tester.sendKeyEvent(LogicalKeyboardKey.escape);
              await tester.pumpAndSettle();
            }
            expect(_panel, findsNothing);
            await tester.pump(const Duration(seconds: 1));
          }
          await settle(tester);
        });

        testWidgets('a double-click changes the words of the task that got '
            'the first click, $where', (tester) async {
          await openTasks(
            tester,
            size: Size(width, 720),
            platform: platform,
            list: list,
          );
          final words = find.text('Water the plants').first;
          final at = tester.getCenter(words);
          await tester.tapAt(at);
          await tester.pump(const Duration(milliseconds: 60));
          expect(_panel, findsOneWidget);
          await tester.tapAt(at);
          await tester.pumpAndSettle();
          expect(_field, findsOneWidget);
          expect(
            tester.widget<TextField>(_field).controller!.text,
            'Water the plants',
          );
          // Only a 760 window with its list open leaves too little of the
          // page beside the panel, which then takes it all: the panel goes,
          // so the words change in view.
          final fills = width == 760 && list;
          expect(_panel, fills ? findsNothing : findsOneWidget);
          expect(covered(tester, tester.getCenter(_field)), isFalse);
          await settle(tester);
        });
      }
    }
  }

  for (final (platform, name) in [
    (TargetPlatform.linux, 'Linux'),
    (TargetPlatform.windows, 'Windows'),
    (TargetPlatform.macOS, 'a Mac'),
  ]) {
    for (final width in [400.0, 480.0, 600.0]) {
      testWidgets('on $name ${width.toInt()} wide, the pane over the page '
          'cuts through no button in the row\'s corner: New steps aside '
          'while the pane covers its place', (tester) async {
        await openTasks(
          tester,
          size: Size(width, 720),
          platform: platform,
          list: false,
          clearOfBar: false,
        );
        await tester.tap(find.text('Call the bank').first);
        await tester.pumpAndSettle();
        final pane = tester.getRect(_over);
        // Nor do the row's words: what follows New keeps its place under
        // the pane rather than moving up to its edge.
        for (final words in tester.renderObjectList<RenderParagraph>(
          find.descendant(
            of: find.byKey(const ValueKey('page-toolbar')),
            matching: find.byType(RichText),
          ),
        )) {
          final at = words.localToGlobal(Offset.zero) & words.size;
          // Taking the page, the pane stands under the row.
          if (at.bottom <= pane.top) continue;
          expect(
            at.left < pane.left - 0.5 && at.right > pane.left + 0.5,
            isFalse,
            reason:
                '"${words.text.toPlainText()}" at $at, the pane from '
                '${pane.left}',
          );
        }
        for (final button in ['page-show-list', 'page-new']) {
          for (final element in find.byKey(ValueKey(button)).evaluate()) {
            final box = element.renderObject! as RenderBox;
            final at = box.localToGlobal(Offset.zero) & box.size;
            if (at.bottom <= pane.top) continue;
            expect(
              at.left < pane.left - 0.5 && at.right > pane.left + 0.5,
              isFalse,
              reason: '$button at $at, the pane from ${pane.left}',
            );
          }
        }
        await settle(tester);
      });
    }
  }

  for (final (platform, name) in [
    (TargetPlatform.macOS, 'a Mac'),
    (TargetPlatform.windows, 'Windows'),
  ]) {
    for (final width in [400.0, 480.0, 600.0]) {
      testWidgets('on $name ${width.toInt()} wide, the pane over the page '
          'keeps clear of the window\'s buttons, and the row above it keeps '
          'the way to the list and New', (tester) async {
        await openTasks(
          tester,
          size: Size(width, 720),
          platform: platform,
          list: false,
          clearOfBar: false,
        );
        await tester.tap(find.text('Call the bank').first);
        await tester.pumpAndSettle();
        final pane = tester.getRect(_over);
        final buttons = platform == TargetPlatform.macOS
            ? Rect.fromLTWH(
                0,
                0,
                WindowChrome.trafficLightsWidth,
                WindowChrome.rowMiddle.value + WindowChrome.buttonSize / 2,
              )
            : Rect.fromLTWH(
                width - WindowChrome.captionWidth,
                0,
                WindowChrome.captionWidth,
                WindowChrome.captionHeight,
              );
        expect(
          pane.overlaps(buttons),
          isFalse,
          reason: 'the pane at $pane, the window\'s buttons at $buttons',
        );
        if (platform == TargetPlatform.macOS) {
          for (final button in ['page-show-list', 'page-new']) {
            expect(
              find.byKey(ValueKey(button)).hitTestable(),
              findsOneWidget,
              reason: button,
            );
          }
        }
        await settle(tester);
      });
    }
  }

  for (final brightness in Brightness.values) {
    // At 400 the pane takes the page, as Calendar's does (KAP-1076).
    for (final width in [600.0]) {
      testWidgets('under the bar at the page\'s foot, the pane over Tasks '
          'keeps its rounded foot and the margin under it, '
          '${width.toInt()} wide, ${brightness.name}', (tester) async {
        await openTasks(
          tester,
          size: Size(width, 720),
          platform: TargetPlatform.linux,
          list: false,
          clearOfBar: false,
          brightness: brightness,
        );
        await tester.tap(find.text('Call the bank').first);
        await tester.pumpAndSettle();
        final overlay = find.byKey(const ValueKey('task-panel-overlay'));
        final pane = tester.getRect(overlay);
        final palette = tester.element(overlay).palette;
        expect(palette.sidebarColor, isNot(palette.paperColor));
        final edge = find.byType(KapyBarEdge);
        final origin = tester.getTopLeft(edge);
        Offset local(double x, double y) => Offset(x, y) - origin;
        // The pane's colour fills its own shape, rounded foot and all, and
        // the page's colour the rest: the margins under and beside it.
        expect(
          tester.renderObject(edge),
          paints
            ..clipPath(
              pathMatcher: isPathThat(
                includes: [
                  local(pane.center.dx, pane.bottom - 2),
                  local(pane.left + 2, pane.bottom - 30),
                ],
                excludes: [
                  local(pane.left + 1, pane.bottom - 1),
                  local(pane.right - 1, pane.bottom - 1),
                  local(pane.center.dx, pane.bottom + 4),
                  local(pane.right + 4, pane.bottom - 30),
                ],
              ),
            )
            ..rect(),
        );
        await settle(tester);
      });
    }
  }

  for (final width in [600.0, 760.0, 1000.0]) {
    testWidgets('none of the page shows around the pane over it, '
        '${width.toInt()} wide', (tester) async {
      await openTasks(
        tester,
        size: Size(width, 720),
        platform: TargetPlatform.macOS,
        clearOfBar: false,
      );
      // The first row, which the bar at the page's foot never covers.
      await tester.tap(find.text('Call the bank').first);
      await tester.pumpAndSettle();
      // A 760 window with its list open is a page of one column, which the
      // pane takes whole, the tasks kept out of sight under it (KAP-1076).
      if (width == 760) {
        expect(_taken(), isTrue);
        expect(find.text('Water the plants'), findsNothing);
        await settle(tester);
        return;
      }
      final pane = tester.getRect(
        find.byKey(const ValueKey('task-panel-overlay')),
      );
      final window =
          Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;
      // The margins under and beside the pane, down to the window's foot.
      final margins = [
        Rect.fromLTRB(pane.left, pane.bottom, window.right, window.bottom),
        Rect.fromLTRB(pane.right, pane.top, window.right, window.bottom),
      ];
      final panel = find.byKey(const ValueKey('task-panel-overlay'));
      for (final element in find.byType(RichText).evaluate()) {
        if (find
            .ancestor(of: find.byWidget(element.widget), matching: panel)
            .evaluate()
            .isNotEmpty) {
          continue;
        }
        final box = element.renderObject! as RenderBox;
        if (!box.attached || !box.hasSize) continue;
        final rect = box.localToGlobal(Offset.zero) & box.size;
        for (final margin in margins) {
          final under = rect.intersect(margin);
          if (under.width < 1 || under.height < 1) continue;
          final hits = tester
              .hitTestOnBinding(under.center)
              .path
              .map((entry) => entry.target);
          expect(hits, isNot(contains(box)), reason: '$rect shows by the pane');
        }
      }
      final cut = find.byWidgetPredicate(
        (widget) => widget is ClipRect && widget.clipper is RightCut,
      );
      final cuts = [
        for (final element in cut.evaluate())
          if (tester.getRect(find.byWidget(element.widget)).right ==
              window.right)
            element,
      ];
      expect(cuts, isNotEmpty);
      for (final element in cuts) {
        final clip = element.widget as ClipRect;
        final box = element.renderObject! as RenderBox;
        final kept = clip.clipper!.getClip(box.size);
        expect(
          box.localToGlobal(Offset.zero).dx + kept.right,
          lessThanOrEqualTo(pane.left),
          reason: 'the page stops at the pane',
        );
      }
      await settle(tester);
    });
  }

  testWidgets('a click on another task still in view opens that one, with '
      'the tasks where they were', (tester) async {
    await openTasks(
      tester,
      size: const Size(1000, 720),
      platform: TargetPlatform.macOS,
    );
    final before = places(tester);
    await tester.tap(find.text('Water the plants').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Book flights').first);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: _panel, matching: find.text('Book flights')),
      findsOneWidget,
    );
    expect(places(tester), before);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: _panel, matching: find.text('Water the plants')),
      findsOneWidget,
      reason: 'the arrows still go from task to task with the panel open',
    );
    expect(places(tester), before);
    await settle(tester);
  });

  testWidgets('a screen reader reads the page, then the panel over it', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await openTasks(
      tester,
      size: const Size(1000, 720),
      platform: TargetPlatform.macOS,
    );
    await tester.tap(find.text('Water the plants').first);
    await tester.pumpAndSettle();
    final order = [
      for (final node
          in tester.semantics.simulatedAccessibilityTraversal().where(
            (node) => node.label.isNotEmpty,
          ))
        node.label,
    ];
    final panel = order.indexOf('Add a description');
    for (final words in ['Which is more important?', ..._rows]) {
      expect(
        order.indexWhere((label) => label.contains(words)),
        allOf(greaterThanOrEqualTo(0), lessThan(panel)),
        reason: '$words, read before the panel',
      );
    }
    expect(order.indexOf('Done'), greaterThan(order.indexOf('Book flights')));
    semantics.dispose();
    await settle(tester);
  });

  for (final (name, size) in const [
    ('upright', Size(820, 1180)),
    ('on its side', Size(1180, 820)),
  ]) {
    testWidgets('on an iPad $name a task opens in its sheet over the tasks, '
        'which stay where they are', (tester) async {
      await openTasks(tester, size: size, platform: TargetPlatform.iOS);
      final before = places(tester);
      await tester.tap(find.text('Water the plants').first);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('task-sheet')), findsOneWidget);
      expect(_panel, findsNothing);
      expect(places(tester), before);
      await settle(tester);
    });
  }

  for (final (platform, name) in [
    (TargetPlatform.linux, 'Linux'),
    (TargetPlatform.macOS, 'a Mac'),
  ]) {
    for (final width in [400.0, 500.0]) {
      testWidgets('on $name ${width.toInt()} wide, a task takes the page '
          'under the row, with its way back to the tasks, and back and Esc '
          'each return to them where they were, the list focused', (
        tester,
      ) async {
        await openTasks(
          tester,
          size: Size(width, 460),
          platform: platform,
          list: false,
          clearOfBar: false,
        );
        final list = tester.state<ScrollableState>(
          find
              .ancestor(
                of: find.text('Call the bank').first,
                matching: find.byType(Scrollable),
              )
              .first,
        );
        expect(list.position.maxScrollExtent, greaterThan(0));
        list.position.jumpTo(list.position.maxScrollExtent);
        await tester.pumpAndSettle();
        final offset = list.position.pixels;
        final before = places(tester);

        for (final close in ['back', 'Esc']) {
          await tester.tap(find.text('Call the bank').first);
          await tester.pump(kDoubleTapTimeout);
          await tester.pumpAndSettle();
          expect(_taken(), isTrue, reason: close);
          final pane = tester.getRect(_over);
          expect(
            pane.top,
            greaterThanOrEqualTo(
              tester.getRect(find.byKey(const ValueKey('page-toolbar'))).bottom,
            ),
            reason: 'the row stays over the pane',
          );
          expect(pane.right, width);
          expect(find.text('Book flights'), findsNothing, reason: close);
          final back = find.byKey(const ValueKey('calendar-details-back'));
          expect(back.hitTestable(), findsOneWidget);
          expect(
            find.descendant(of: back, matching: find.textContaining('Tasks')),
            findsOneWidget,
          );
          if (close == 'back') {
            await tester.tap(back);
          } else {
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          }
          await tester.pumpAndSettle();
          expect(_taken(), isFalse, reason: close);
          expect(list.position.pixels, offset, reason: close);
          expect(places(tester), before, reason: close);
          expect(
            FocusManager.instance.primaryFocus?.debugLabel,
            'tasks-list',
            reason: close,
          );
        }
        await settle(tester);
      });
    }
  }

  for (final (from, to) in [(700.0, 650.0), (700.0, 450.0), (450.0, 700.0)]) {
    testWidgets('a window dragged from ${from.toInt()} to ${to.toInt()} wide '
        'keeps the tasks scrolled where they were', (tester) async {
      await openTasks(
        tester,
        size: Size(from, 460),
        platform: TargetPlatform.linux,
        list: false,
        clearOfBar: false,
      );
      ScrollableState list() => tester.state<ScrollableState>(
        find
            .ancestor(
              of: find.text('Call the bank').first,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      list().position.jumpTo(list().position.maxScrollExtent);
      await tester.pumpAndSettle();
      final offset = list().position.pixels;
      expect(offset, greaterThan(0));
      tester.view.physicalSize = Size(to, 460) * tester.view.devicePixelRatio;
      await tester.pumpAndSettle();
      expect(
        list().position.pixels,
        closeTo(offset.clamp(0, list().position.maxScrollExtent), 1),
      );
      await settle(tester);
    });
  }
}
