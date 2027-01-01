import 'package:flutter/gestures.dart'
    show PointerDeviceKind, PointerScrollEvent;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/ui/chrome_capsule.dart';
import 'package:kapy_notes/ui/day_strip.dart';
import 'package:kapy_notes/ui/floating_glass.dart';
import 'package:kapy_notes/ui/glass_motion.dart';
import 'package:kapy_notes/ui/note_tabs.dart';
import 'package:kapy_notes/ui/page_toolbar.dart';
import 'package:kapy_notes/ui/side_panel.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);
  // A tablet's row, whose date stands at the right end and folds into the
  // actions' capsule; a computer's leads the row (Sanjay, 27 Dec).
  setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  const tabs = [
    NoteTab(id: 'lisbon', title: 'Lisbon trip', icon: KapyIcons.noteOutlined),
    NoteTab(id: 'gym', title: 'Gym plan', icon: KapyIcons.noteOutlined),
    NoteTab(id: 'books', title: 'Book ideas', icon: KapyIcons.noteOutlined),
  ];
  final scroll = find.byKey(const ValueKey('page'));
  final folded = find.byKey(const ValueKey('note-tabs-folded'));
  final actions = find.byKey(const ValueKey('page-actions'));
  final date = find.byKey(const ValueKey('day-strip-date'));
  final selected = <String>[];
  // The app keeps the date's state as it moves between capsules.
  final day = GlobalKey();

  Widget row(Object? shown) => RowFold(
    page: shown,
    child: Stack(
      children: [
        Positioned.fill(
          child: ListView(
            key: const ValueKey('page'),
            children: [
              for (var line = 0; line < 80; line++)
                SizedBox(height: 30, child: Text('Line $line')),
            ],
          ),
        ),
        Positioned(
          left: 0,
          top: 0,
          right: 0,
          child: PageToolbar(
            tabs: NoteTabRow(
              tabs: tabs,
              activeId: 'lisbon',
              recentIds: const ['lisbon', 'gym', 'books'],
              onSelect: selected.add,
              onClose: (_) {},
              onCloseOthers: (_) {},
              onNew: () {},
            ),
            date: DayNavigator(
              key: day,
              today: DateTime(2026, 11, 20),
              picked: DateTime(2026, 11, 21),
              onPick: (_, _) {},
              notes: const <Note>[],
              displayTime: (at) => at,
              firstWeekday: DateTime.monday,
            ),
            assistant: const SizedBox(
              key: ValueKey('ai'),
              width: 32,
              height: 28,
            ),
            listVisible: true,
            onShowList: () {},
            onMore: (_, _) {},
          ),
        ),
      ],
    ),
  );

  Widget page({Object? shown = 'lisbon', bool? pane}) => MaterialApp(
    theme: KapyTheme.dark(),
    home: Scaffold(
      body: pane == null
          ? row(shown)
          : SidePanelDock(
              beside: true,
              width: 380,
              panel: pane ? const SizedBox(key: ValueKey('pane')) : null,
              child: row(shown),
            ),
    ),
  );

  Future<void> scrollBy(WidgetTester tester, double dy) async {
    await tester.drag(scroll, Offset(0, -dy), touchSlopY: 0);
    await tester.pumpAndSettle();
  }

  setUp(selected.clear);

  testWidgets('scrolling down folds the row: the open note with a count of '
      'tabs, and the day inside the actions\' capsule', (tester) async {
    tester.view.physicalSize = const Size(1200, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(page());
    expect(folded, findsNothing);
    expect(find.byKey(const ValueKey('note-tab-gym')), findsOneWidget);
    expect(
      find.descendant(of: date, matching: find.text('Sat 21 Nov')),
      findsOneWidget,
    );

    await scrollBy(tester, 300);
    expect(folded, findsOneWidget);
    expect(find.byKey(const ValueKey('note-tab-gym')), findsNothing);
    expect(
      find.descendant(of: folded, matching: find.text('Lisbon trip')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: folded, matching: find.text('3')),
      findsOneWidget,
    );
    expect(find.descendant(of: actions, matching: date), findsOneWidget);
    expect(
      find.descendant(of: actions, matching: find.text('Sat 21')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('day-strip-back')), findsNothing);
  });

  testWidgets('on a computer the date leading the row stays where it is as '
      'the row folds', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    tester.view.physicalSize = const Size(1200, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(page());
    final at = tester.getRect(date);
    expect(
      at.right,
      lessThan(
        tester.getRect(find.byKey(const ValueKey('note-tab-lisbon'))).left,
      ),
    );

    await scrollBy(tester, 300);
    expect(folded, findsOneWidget);
    expect(find.descendant(of: actions, matching: date), findsNothing);
    expect(tester.getRect(date), at);
    expect(tester.getRect(date).right, lessThan(tester.getRect(folded).left));
  });

  testWidgets('on a computer the tabs fold beside the open day rather than '
      'vanish under it, and unfold as it shuts', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(page());
    expect(folded, findsNothing);

    await tester.tap(date);
    await tester.pumpAndSettle();
    final navigator = find.byKey(const ValueKey('day-navigator'));
    expect(navigator, findsOneWidget);
    expect(folded, findsOneWidget);
    expect(
      find.descendant(of: folded, matching: find.text('Lisbon trip')),
      findsOneWidget,
    );
    // The row's gap past the open day, and shown, taking clicks.
    final open = GrowsOpen.shown(tester.renderObject(navigator))!;
    expect(tester.getRect(folded).left, greaterThanOrEqualTo(open.right + 8));
    expect(
      tester
          .widgetList<Opacity>(
            find.ancestor(of: folded, matching: find.byType(Opacity)),
          )
          .every((opacity) => opacity.opacity == 1),
      isTrue,
    );
    expect(
      tester
          .widgetList<AnimatedOpacity>(
            find.ancestor(of: folded, matching: find.byType(AnimatedOpacity)),
          )
          .every((opacity) => opacity.opacity == 1),
      isTrue,
    );
    expect(
      tester
          .hitTestOnBinding(tester.getCenter(folded))
          .path
          .map((entry) => entry.target),
      contains(tester.renderObject(folded)),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(navigator, findsNothing);
    expect(folded, findsNothing);
    expect(find.byKey(const ValueKey('note-tab-gym')), findsOneWidget);
  });

  testWidgets('scrolling up, or back to the top, unfolds it', (tester) async {
    tester.view.physicalSize = const Size(1200, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(page());
    await scrollBy(tester, 600);
    expect(folded, findsOneWidget);
    await scrollBy(tester, -100);
    expect(folded, findsNothing);
    await scrollBy(tester, 100);
    expect(folded, findsOneWidget);
    await scrollBy(tester, 10);
    await scrollBy(tester, -2000);
    expect(folded, findsNothing);
    await scrollBy(tester, RowFold.after - 4);
    expect(folded, findsNothing, reason: 'a nudge at the top keeps it');
  });

  testWidgets('a mouse wheel folds it, but the page moving itself, as a '
      'note opening at its end does, leaves it', (tester) async {
    tester.view.physicalSize = const Size(1200, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(page());
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: scroll, matching: find.byType(Scrollable)),
        )
        .position;
    position.jumpTo(600);
    await tester.pumpAndSettle();
    expect(position.pixels, 600);
    expect(folded, findsNothing);

    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(scroll),
        scrollDelta: const Offset(0, 120),
      ),
    );
    await tester.pumpAndSettle();
    expect(folded, findsOneWidget);
    await tester.sendEventToBinding(
      PointerScrollEvent(
        position: tester.getCenter(scroll),
        scrollDelta: const Offset(0, -40),
      ),
    );
    await tester.pumpAndSettle();
    expect(folded, findsNothing);

    // Once the reader's scrolling has settled, the page moving itself again
    // still leaves the row.
    position.jumpTo(900);
    await tester.pumpAndSettle();
    expect(folded, findsNothing);
  });

  testWidgets('in a window short of room the folded tabs keep their icon, '
      'count and ⌄, and the right end gives way', (tester) async {
    tester.view.physicalSize = const Size(240, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(page());
    await scrollBy(tester, 300);
    expect(tester.takeException(), isNull);
    expect(folded, findsOneWidget);
    expect(
      tester.getSize(folded).width,
      greaterThanOrEqualTo(NoteTabRow.foldedMinWidth - 8),
    );
    expect(tester.getRect(actions).right, lessThanOrEqualTo(240));
  });

  testWidgets('short of room the open tab keeps a shortened title and the '
      'right end gives way; given room again it shows its whole title', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.view.physicalSize = const Size(1200, 700);
    await tester.pumpWidget(page());
    final title = find.descendant(
      of: find.byKey(const ValueKey('note-tab-lisbon')),
      matching: find.text('Lisbon trip'),
    );
    final whole = tester.getSize(title).width;

    tester.view.physicalSize = const Size(300, 700);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.byKey(const ValueKey('note-tab-lisbon'))).width,
      greaterThanOrEqualTo(NoteTabRow.minLabelWidth),
    );
    expect(tester.getRect(actions).right, lessThanOrEqualTo(300));

    tester.view.physicalSize = const Size(80, 700);
    await tester.pumpAndSettle();
    tester.takeException();
    tester.view.physicalSize = const Size(1200, 700);
    await tester.pumpAndSettle();
    expect(tester.getSize(title).width, whole);
    expect(find.byKey(const ValueKey('note-tab-gym')), findsOneWidget);
  });

  testWidgets('another page starts unfolded', (tester) async {
    tester.view.physicalSize = const Size(1200, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(page());
    await scrollBy(tester, 300);
    expect(folded, findsOneWidget);
    await tester.pumpWidget(page(shown: 'gym'));
    expect(folded, findsNothing);
  });

  testWidgets('a pointer on the row\'s left unfolds it; on the day it stays '
      'folded and the day grows within its capsule', (tester) async {
    tester.view.physicalSize = const Size(1200, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(page());
    await scrollBy(tester, 300);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: const Offset(1100, 600));
    final right = tester.getRect(actions).right;

    await mouse.moveTo(tester.getCenter(date));
    await mouse.down(tester.getCenter(date));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(folded, findsOneWidget);
    expect(find.byKey(const ValueKey('day-navigator')), findsOneWidget);
    expect(
      find.descendant(
        of: actions,
        matching: find.byKey(const ValueKey('day-navigator')),
      ),
      findsOneWidget,
    );
    expect(tester.getRect(actions).right, right);

    await mouse.moveTo(const Offset(600, 32));
    await tester.pumpAndSettle();
    expect(folded, findsNothing);
  });

  testWidgets('the folded tabs list every open note, and pick one', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(page());
    await scrollBy(tester, 300);
    expect(
      tester.getSemantics(folded),
      isSemantics(
        label: 'Lisbon trip, 3 open tabs',
        isButton: true,
        hasTapAction: true,
      ),
    );
    await tester.tap(folded);
    await tester.pumpAndSettle();
    for (final tab in tabs) {
      expect(find.byKey(ValueKey('more-tab-${tab.id}')), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('more-tab-books')));
    await tester.pumpAndSettle();
    expect(selected, ['books']);
    semantics.dispose();
  });

  testWidgets('unfolding, the date\'s capsule comes out of the actions\' '
      'one, never lying over it, and folding, the day fades in', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(page());
    final dateCapsule = find.ancestor(
      of: date,
      matching: find.byType(ChromeCapsule),
    );
    Rect glassOf(Finder capsule) => tester.getRect(
      find
          .descendant(of: capsule.first, matching: find.byType(FloatingGlass))
          .first,
    );
    final rest = glassOf(dateCapsule);
    final actionsRest = glassOf(actions);
    final restInset = rest.right - tester.getRect(date).right;

    await tester.drag(scroll, const Offset(0, -300), touchSlopY: 0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final fading = tester.widget<GlassFade>(
      find.ancestor(of: date, matching: find.byType(GlassFade)).first,
    );
    expect(fading.opacity, lessThan(1), reason: 'the day fades in');
    await tester.pumpAndSettle();
    expect(folded, findsOneWidget);

    await tester.drag(scroll, const Offset(0, 1000), touchSlopY: 0);
    await tester.pump();
    expect(folded, findsNothing);
    final widths = <double>[];
    for (var frame = 0; frame < 40; frame++) {
      await tester.pump(const Duration(microseconds: 16667));
      final glass = glassOf(dateCapsule);
      widths.add(glass.width);
      expect(
        glass.right,
        lessThanOrEqualTo(glassOf(actions).left),
        reason: 'frame $frame: it never lies over the actions\' glass',
      );
      if (glass.width >= 1) {
        expect(
          glassOf(actions).left - glass.right,
          moreOrLessEquals(actionsRest.left - rest.right, epsilon: 1.5),
          reason:
              'frame $frame: it comes out of the actions\' left end, held '
              'to it, give or take the stretch',
        );
        expect(
          glass.right - tester.getRect(date).right,
          moreOrLessEquals(restInset, epsilon: 1.5),
          reason: 'frame $frame: the date rides on its right end, › first',
        );
      }
    }
    expect(widths.first, lessThan(rest.width / 2));
    await tester.pumpAndSettle();
    expect(glassOf(dateCapsule), rest);
    expect(glassOf(actions), actionsRest);
  });

  testWidgets('a pane springing open beside the page gives the row way once, '
      'for the width the page settles at, never stepping back: on a computer '
      'the date leading the row takes its shorter form', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    tester.view.physicalSize = const Size(800, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(page(pane: false));
    await tester.pumpAndSettle();
    // The date leads the row after the way to the list (Sanjay, 27 Dec).
    // The arrows stay; the row gives way instead.
    bool inside() =>
        find.byKey(const ValueKey('day-strip-back')).evaluate().isEmpty;
    expect(inside(), isFalse);
    expect(find.descendant(of: actions, matching: date), findsNothing);
    final second = find.byKey(const ValueKey('page-tabs-row'));
    bool onSecond() => second.evaluate().isNotEmpty;
    expect(onSecond(), isFalse, reason: 'the tabs share the row before');
    int stage() =>
        tester.renderObject<RenderFirstFit>(find.byType(FirstFit)).stage;
    await tester.pumpWidget(page(pane: true));
    final title = find.descendant(
      of: find.byKey(const ValueKey('note-tab-lisbon')),
      matching: find.textContaining('Lisb'),
    );
    // Each capsule's own glass that is drawn: not the date's place-holder,
    // at 0, nor a capsule only starting to come out of another.
    List<Rect> glasses() => [
      for (final capsule in find.byType(ChromeCapsule).evaluate())
        if (!capsule.debugGetDiagnosticChain().any(
          (element) =>
              element.widget is Opacity &&
              (element.widget as Opacity).opacity == 0,
        ))
          tester.getRect(
            find
                .descendant(
                  of: find.byWidget(capsule.widget),
                  matching: find.byType(FloatingGlass),
                )
                .first,
          ),
    ].where((glass) => glass.width >= 1).toList();

    // Glass on another line, the tabs' own row under the day, is not under
    // the one beside it.
    void apart(String when) {
      final drawn = glasses()
        ..sort((a, b) => a.center.dy.compareTo(b.center.dy));
      final lines = <List<Rect>>[];
      for (final glass in drawn) {
        if (lines.isEmpty ||
            (glass.center.dy - lines.last.first.center.dy).abs() > 8) {
          lines.add([glass]);
        } else {
          lines.last.add(glass);
        }
      }
      for (final line in lines) {
        line.sort((a, b) => a.left.compareTo(b.left));
        for (var i = 1; i < line.length; i++) {
          expect(
            line[i].left - line[i - 1].right,
            greaterThan(7.9),
            reason: '$when: no glass draws in under the next: $line',
          );
        }
      }
    }

    final seen = [(stage(), inside(), onSecond(), title.evaluate().isNotEmpty)];

    for (var frame = 0; frame < 40; frame++) {
      await tester.pump(const Duration(microseconds: 16667));
      seen.add((stage(), inside(), onSecond(), title.evaluate().isNotEmpty));
      apart('opening, frame $frame');
    }
    int flips(Object? Function((int, bool, bool, bool)) of) => [
      for (var i = 1; i < seen.length; i++)
        if (of(seen[i]) != of(seen[i - 1])) i,
    ].length;
    for (var i = 1; i < seen.length; i++) {
      expect(seen[i].$1, greaterThanOrEqualTo(seen[i - 1].$1), reason: '$seen');
    }
    // The arrows stay, and the title stays. The tabs take the row under
    // the day once, at the first frame, and stay there until the pane closes.
    expect(seen.every((s) => !s.$2), isTrue, reason: 'the arrows stay: $seen');
    expect(flips((s) => s.$2), 0, reason: 'the arrows stay: $seen');
    expect(seen.every((s) => s.$4), isTrue, reason: 'the title stays: $seen');
    expect(flips((s) => s.$4), 0, reason: 'the title stays: $seen');
    expect(find.descendant(of: actions, matching: date), findsNothing);
    expect(find.byKey(const ValueKey('day-strip-back')), findsOneWidget);
    final toSecond = [
      for (var i = 0; i < seen.length; i++)
        if (seen[i].$3) i,
    ];
    expect(toSecond, isNotEmpty, reason: 'the tabs take the second row: $seen');
    expect(
      toSecond.first,
      lessThanOrEqualTo(1),
      reason: 'the tabs go at the first frame: $seen',
    );
    expect(
      toSecond.length,
      seen.length - toSecond.first,
      reason: 'the tabs stay until the pane closes: $seen',
    );

    await tester.pumpAndSettle();
    expect(onSecond(), isTrue, reason: 'the tabs are still under the day');
    await tester.pumpWidget(page(pane: false));
    for (var frame = 0; frame < 40; frame++) {
      await tester.pump(const Duration(microseconds: 16667));
      apart('closing, frame $frame');
    }
    await tester.pumpAndSettle();
    expect(
      onSecond(),
      isFalse,
      reason: 'the tabs come back once the pane closes',
    );
    expect(title.evaluate().isNotEmpty, isTrue, reason: 'the title stays');
    expect(find.byKey(const ValueKey('day-strip-back')), findsOneWidget);
  });

  testWidgets('a capsule held while something grows open in it lets go once '
      'that shuts, and follows its content again', (tester) async {
    final grows = GlobalKey();
    var width = 100.0;
    late StateSetter set;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topRight,
          child: StatefulBuilder(
            builder: (context, setState) {
              set = setState;
              return HoldsShutWidth(
                child: SizedBox(key: grows, width: width, height: 20),
              );
            },
          ),
        ),
      ),
    );
    final held = find.byType(HoldsShutWidth);
    double heldWidth() => tester.getSize(held).width;
    expect(heldWidth(), 100);

    const GrowsOpen(true).dispatch(grows.currentContext);
    set(() => width = 160);
    await tester.pump();
    expect(heldWidth(), 100, reason: 'held while open');
    expect(tester.getRect(find.byKey(grows)).left, 800 - 160);

    const GrowsOpen(false).dispatch(grows.currentContext);
    await tester.pump();
    expect(heldWidth(), 100, reason: 'held while it shrinks back');
    set(() => width = 100);
    await tester.pump();
    set(() => width = 140);
    await tester.pump();
    expect(heldWidth(), 140);
  });
}
