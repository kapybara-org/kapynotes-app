import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/chrome_capsule.dart';
import 'package:kapy_notes/ui/floating_glass.dart';
import 'package:kapy_notes/ui/glass_motion.dart';
import 'package:kapy_notes/ui/note_tabs.dart';
import 'package:kapy_notes/ui/side_panel.dart';
import 'package:kapy_notes/ui/split_view.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

/// The desktop chrome's motion (glass-motion.md, Desktop): it moves on the
/// shared springs, and with less motion it changes at once and fades.
void main() {
  setUpAll(loadTestFonts);

  const frame = Duration(microseconds: 16667);

  Future<void> frames(WidgetTester tester, int count) async {
    for (var i = 0; i < count; i++) {
      await tester.pump(frame);
    }
  }

  void lessMotion(WidgetTester tester) {
    tester.view.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(
      tester.view.platformDispatcher.clearAccessibilityFeaturesTestValue,
    );
  }

  Future<void> show(WidgetTester tester, Widget child) => tester.pumpWidget(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: KapyTheme.dark(),
      home: Scaffold(body: child),
    ),
  );

  Future<void> pumpIn(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(1000, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await show(tester, child);
    await frames(tester, 3);
  }

  /// Whether anything under [of] is drawn moved, scaled or stretched.
  bool transformed(WidgetTester tester, Finder of) => tester
      .widgetList<Transform>(
        find.descendant(of: of, matching: find.byType(Transform)),
      )
      .any((transform) => transform.transform != Matrix4.identity());

  group('a spring', () {
    test('a morph passes its mark a little, then settles on it', () {
      final spring = GlassSpring(GlassMotion.morph)..target = 1;
      var most = 0.0;
      var seconds = 0.0;
      while (spring.step(1 / 60)) {
        if (spring.value > most) most = spring.value;
        seconds += 1 / 60;
      }
      expect(most, greaterThan(1));
      expect(most, lessThan(1.05));
      expect(spring.value, 1);
      expect(seconds, lessThan(1));
    });

    test("a selection's leading edge gets there before its trailing one", () {
      final lead = GlassSpring(GlassMotion.lead)..target = 100;
      final trail = GlassSpring(GlassMotion.trail)..target = 100;
      lead.step(0.1);
      trail.step(0.1);
      expect(lead.value, greaterThan(trail.value));
    });
  });

  group("the open tab's glass", () {
    final tabs = [
      for (final (index, title) in ['Budget', 'Launch checklist', 'Q4'].indexed)
        NoteTab(id: 't$index', title: title, icon: KapyIcons.noteOutlined),
    ];
    Widget row(String active) => Align(
      alignment: Alignment.topLeft,
      child: SizedBox(
        width: 900,
        child: NoteTabRow(
          tabs: tabs,
          activeId: active,
          recentIds: [for (final tab in tabs) tab.id],
          onSelect: (_) {},
          onClose: (_) {},
          onCloseOthers: (_) {},
          onNew: () {},
        ),
      ),
    );
    final lens = find.byKey(const ValueKey('note-tab-lens'));
    Rect tab(WidgetTester tester, String id) =>
        tester.getRect(find.byKey(ValueKey('note-tab-$id')));

    testWidgets('slides to the tab opened, stretching on the way and '
        'swelling the tabs it passes, then settles on it', (tester) async {
      await pumpIn(tester, row('t0'));
      expect(tester.getRect(lens).left, tab(tester, 't0').left);

      await show(tester, row('t2'));
      await frames(tester, 6);
      final moving = tester.getRect(lens);
      expect(moving.left, greaterThan(tab(tester, 't0').left));
      expect(moving.left, lessThan(tab(tester, 't2').left));
      expect(
        moving.width,
        greaterThan(tab(tester, 't2').width),
        reason: 'its leading edge runs ahead of its trailing one',
      );
      expect(transformed(tester, find.byType(NoteTabRow)), isTrue);

      await tester.pumpAndSettle();
      expect(tester.getRect(lens).left, tab(tester, 't2').left);
      expect(tester.getRect(lens).width, tab(tester, 't2').width);
      expect(transformed(tester, find.byType(NoteTabRow)), isFalse);
    });

    testWidgets('with less motion, it is on the tab opened at once and fades '
        'over 150 ms, stretching and swelling nothing', (tester) async {
      lessMotion(tester);
      await pumpIn(tester, row('t0'));
      await show(tester, row('t2'));
      await tester.pump(frame);
      expect(tester.getRect(lens).left, tab(tester, 't2').left);
      expect(tester.getRect(lens).width, tab(tester, 't2').width);
      expect(
        find.descendant(
          of: find.byType(NoteTabRow),
          matching: find.byType(Opacity),
        ),
        findsWidgets,
        reason: 'the old and new glass crossfade',
      );
      expect(transformed(tester, find.byType(NoteTabRow)), isFalse);
      await frames(tester, 10);
      expect(tester.hasRunningAnimations, isFalse);
    });
  });

  group('a capsule', () {
    Widget capsule(double width) => Align(
      alignment: Alignment.topLeft,
      child: ChromeCapsule(child: SizedBox(width: width)),
    );
    Rect glass(WidgetTester tester) =>
        tester.getRect(find.byType(FloatingGlass));

    testWidgets("springs to its content's new size, holding its right end", (
      tester,
    ) async {
      await pumpIn(tester, capsule(80));
      final rest = tester.getRect(find.byType(ChromeCapsule));
      expect(glass(tester).width, rest.width);
      await show(tester, capsule(200));
      await frames(tester, 4);
      final grown = tester.getRect(find.byType(ChromeCapsule));
      expect(glass(tester).width, greaterThan(rest.width));
      expect(glass(tester).width, lessThan(grown.width));
      expect(glass(tester).right, grown.right, reason: 'held at its anchor');
      await tester.pumpAndSettle();
      expect(glass(tester).width, grown.width);
    });

    testWidgets('with less motion, takes the new size at once', (tester) async {
      lessMotion(tester);
      await pumpIn(tester, capsule(80));
      await show(tester, capsule(200));
      await tester.pump(frame);
      expect(
        glass(tester).width,
        tester.getSize(find.byType(ChromeCapsule)).width,
      );
    });

    testWidgets('a button swells under a press and settles back, but not '
        'with less motion', (tester) async {
      final button = Align(
        alignment: Alignment.topLeft,
        child: ChromeCapsule(
          child: CapsuleButton(
            icon: KapyIcons.noteOutlined,
            tooltip: 'Note',
            onPressed: () {},
          ),
        ),
      );
      await pumpIn(tester, button);
      final press = await tester.startGesture(
        tester.getCenter(find.byType(CapsuleButton)),
      );
      await frames(tester, 6);
      expect(transformed(tester, find.byType(CapsuleButton)), isTrue);
      await press.up();
      await tester.pumpAndSettle();
      expect(transformed(tester, find.byType(CapsuleButton)), isFalse);

      lessMotion(tester);
      await tester.pump();
      final still = await tester.startGesture(
        tester.getCenter(find.byType(CapsuleButton)),
      );
      await frames(tester, 6);
      expect(transformed(tester, find.byType(CapsuleButton)), isFalse);
      await still.up();
      await tester.pumpAndSettle();
    });
  });

  group('a capsule under a finger', () {
    final capsule = Align(
      alignment: Alignment.topLeft,
      child: ChromeCapsule(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {},
          child: const SizedBox(width: 200, key: ValueKey('content')),
        ),
      ),
    );
    Rect content(WidgetTester tester) =>
        tester.getRect(find.byKey(const ValueKey('content')));

    testWidgets('swells a touch about the finger, from its top, and settles '
        'back; a mouse swells nothing', (tester) async {
      await pumpIn(tester, capsule);
      final rest = content(tester);
      final finger = await tester.startGesture(
        rest.topLeft + const Offset(40, 18),
        kind: PointerDeviceKind.touch,
      );
      await frames(tester, 20);
      final pressed = content(tester);
      expect(pressed.width, closeTo(rest.width * 1.04, 0.5));
      expect(pressed.top, rest.top, reason: 'hanging from its top');
      expect(
        pressed.left,
        lessThan(rest.left),
        reason: 'about the finger, 40 in',
      );
      expect(pressed.right - rest.right, greaterThan(rest.left - pressed.left));
      await finger.up();
      await tester.pumpAndSettle();
      expect(content(tester), rest);

      final mouse = await tester.startGesture(
        rest.center,
        kind: PointerDeviceKind.mouse,
      );
      await frames(tester, 20);
      expect(content(tester), rest);
      await mouse.up();
      await tester.pumpAndSettle();
    });

    testWidgets('with less motion, swells nothing', (tester) async {
      lessMotion(tester);
      await pumpIn(tester, capsule);
      final rest = content(tester);
      final finger = await tester.startGesture(
        rest.center,
        kind: PointerDeviceKind.touch,
      );
      await frames(tester, 20);
      expect(content(tester), rest);
      await finger.up();
      await tester.pumpAndSettle();
    });
  });

  group('a side pane', () {
    const panel = SizedBox.expand(key: ValueKey('panel'));
    Widget dock({required bool open, bool beside = true}) => SidePanelDock(
      beside: beside,
      width: 300,
      panel: open ? panel : null,
      onDismiss: beside ? null : () {},
      overlayKey: const ValueKey('overlay'),
      child: const SizedBox.expand(key: ValueKey('page')),
    );
    double page(WidgetTester tester) =>
        tester.getSize(find.byKey(const ValueKey('page'))).width;

    testWidgets('beside the page, springs open as the page gives way, and '
        'shut again, keeping the panel till it has gone', (tester) async {
      await pumpIn(tester, dock(open: false));
      expect(page(tester), 1000);
      expect(find.byKey(const ValueKey('panel')), findsNothing);

      await show(tester, dock(open: true));
      await frames(tester, 4);
      expect(page(tester), lessThan(1000));
      expect(page(tester), greaterThan(700));
      await tester.pumpAndSettle();
      expect(page(tester), 700);

      await show(tester, dock(open: false));
      await frames(tester, 4);
      expect(find.byKey(const ValueKey('panel')), findsOneWidget);
      expect(page(tester), greaterThan(700));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('panel')), findsNothing);
      expect(page(tester), 1000);
    });

    testWidgets('over the page, slides in from the edge', (tester) async {
      await pumpIn(tester, dock(open: false, beside: false));
      await show(tester, dock(open: true, beside: false));
      await frames(tester, 4);
      final overlay = find.byKey(const ValueKey('overlay'));
      final moving = tester.getRect(overlay).left;
      await tester.pumpAndSettle();
      expect(moving, greaterThan(tester.getRect(overlay).left));
      expect(page(tester), 1000, reason: 'the page keeps its width');
    });

    testWidgets('open at launch, it is there at once', (tester) async {
      await pumpIn(tester, dock(open: true));
      expect(page(tester), 700);
      expect(tester.hasRunningAnimations, isFalse);
    });

    testWidgets('with less motion, opens at once and fades its panel in', (
      tester,
    ) async {
      lessMotion(tester);
      await pumpIn(tester, dock(open: false));
      await show(tester, dock(open: true));
      await tester.pump(frame);
      expect(page(tester), 700);
      final fade = tester.widget<GlassFade>(
        find.ancestor(
          of: find.byKey(const ValueKey('panel')),
          matching: find.byType(GlassFade),
        ),
      );
      expect(fade.opacity, lessThan(1));
      await frames(tester, 10);
      expect(tester.hasRunningAnimations, isFalse);
      await show(tester, dock(open: false));
      await tester.pump(frame);
      expect(page(tester), 1000, reason: 'shut at once');
    });
  });

  group('the notes list', () {
    Widget split({required bool shown}) => SplitView(
      rail: const SizedBox.expand(),
      railWidth: 60,
      sidebar: const SizedBox.expand(key: ValueKey('list')),
      body: const SizedBox.expand(key: ValueKey('body')),
      sidebarWidth: 240,
      onWidthChanged: (_) {},
      onHide: () {},
      sidebarVisible: shown,
    );
    double body(WidgetTester tester) =>
        tester.getRect(find.byKey(const ValueKey('body'))).left;

    testWidgets('springs open beside the page and shut again', (tester) async {
      await pumpIn(tester, split(shown: false));
      final shut = body(tester);
      await show(tester, split(shown: true));
      await frames(tester, 4);
      expect(body(tester), greaterThan(shut));
      expect(body(tester), lessThan(shut + 240));
      await tester.pumpAndSettle();
      expect(body(tester), shut + 240);
      await show(tester, split(shown: false));
      await tester.pumpAndSettle();
      expect(body(tester), shut);
    });

    testWidgets('with less motion, opens at once', (tester) async {
      lessMotion(tester);
      await pumpIn(tester, split(shown: false));
      final shut = body(tester);
      await show(tester, split(shown: true));
      await tester.pump(frame);
      expect(body(tester), shut + 240);
      await frames(tester, 10);
      expect(tester.hasRunningAnimations, isFalse);
    });
  });
}
