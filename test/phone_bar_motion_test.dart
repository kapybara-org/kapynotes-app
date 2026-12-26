import 'dart:math' as math;
import 'dart:ui' show GestureSettings;

import 'package:flutter/rendering.dart' show RenderBackdropFilter;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/system_transparency.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/floating_glass.dart';
import 'package:kapy_notes/ui/spaces_rail.dart';
import 'package:material_ui/material_ui.dart';

/// A phone's bar over three tabs' pages, each a long list naming its tab,
/// that turns where the bar or a swipe says.
class _Phone extends StatefulWidget {
  const _Phone({this.canSwipe = true});

  final bool canSwipe;

  @override
  State<_Phone> createState() => _PhoneState();
}

class _PhoneState extends State<_Phone> {
  PhoneTab tab = PhoneTab.notes;
  final chosen = <PhoneTab>[];
  final built = <PhoneTab>[];

  @override
  Widget build(BuildContext context) => PhoneSpaces(
    tab: tab,
    onSelected: (to) => setState(() {
      chosen.add(to);
      tab = to;
    }),
    createActions: const [],
    onCreateAction: (_) {},
    canSwipe: widget.canSwipe ? (_) => true : null,
    page: (_, tab) {
      built.add(tab);
      return ListView(
        key: ValueKey('page-${tab.name}'),
        children: [
          for (var i = 0; i < 80; i++)
            SizedBox(height: 60, child: Text('${tab.name} $i')),
        ],
      );
    },
  );
}

void main() {
  const size = Size(393, 852);
  final bar = find.byKey(const ValueKey('phone-bar'));
  final selection = find.byKey(const ValueKey('bar-open'));
  final plus = find.byKey(const ValueKey('phone-new'));
  Finder page(PhoneTab tab) => find.byKey(ValueKey('page-${tab.name}'));
  Finder tabOf(PhoneTab tab) => find.byKey(ValueKey('bar-${tab.name}'));

  /// How much the tab's face is magnified: 1 where it isn't.
  double magnified(WidgetTester tester, PhoneTab tab) {
    final scale = find.descendant(
      of: tabOf(tab),
      matching: find.byType(Transform),
    );
    return scale.evaluate().isEmpty
        ? 1
        : tester.widget<Transform>(scale).transform.getMaxScaleOnAxis();
  }

  Future<_PhoneState> pump(
    WidgetTester tester, {
    int iOS = 26,
    bool reduceMotion = false,
    bool canSwipe = true,
    Brightness brightness = Brightness.light,

    /// The phone's own touch slop, as Android tells it: 8 on most phones.
    double? slop,
  }) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    AppPlatform.debugAppleVersionOverride = iOS;
    addTearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      AppPlatform.debugAppleVersionOverride = null;
    });
    if (reduceMotion) {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
    }
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    if (slop != null) {
      tester.view.gestureSettings = GestureSettings(physicalTouchSlop: slop);
    }
    addTearDown(tester.view.reset);
    final transparency = SystemTransparency();
    addTearDown(transparency.dispose);
    await tester.pumpWidget(
      SystemTransparencyScope(
        notifier: transparency,
        child: MaterialApp(
          theme: brightness == Brightness.dark
              ? KapyTheme.dark()
              : KapyTheme.light(),
          home: _Phone(canSwipe: canSwipe),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.state<_PhoneState>(find.byType(_Phone));
  }

  double stretchOf(WidgetTester tester) =>
      tester.getSize(selection).width /
      tester.getSize(tabOf(PhoneTab.notes)).width;

  Matrix4 barTransform(WidgetTester tester) => tester
      .widget<Transform>(
        find.ancestor(of: bar, matching: find.byType(Transform)).first,
      )
      .transform;

  /// A finger from [from], [across] sideways and up at [degrees] over [ms],
  /// moving a step each [frame] ms, as a phone reports it.
  Future<void> slanted(
    WidgetTester tester,
    Offset from,
    double across,
    double degrees,
    int ms, {
    int frame = 8,
  }) async {
    final by = Offset(
      across,
      -across.abs() * math.tan(degrees * math.pi / 180),
    );
    final steps = ms ~/ frame;
    final step = Duration(milliseconds: frame);
    var at = const Duration(seconds: 1);
    final finger = await tester.createGesture();
    await finger.down(from, timeStamp: at);
    for (var i = 0; i < steps; i++) {
      at += step;
      await finger.moveBy(by / steps.toDouble(), timeStamp: at);
      await tester.pump(step);
    }
    await finger.up(timeStamp: at);
    await tester.pumpAndSettle();
  }

  group('a swipe between the tabs', () {
    for (final (phone, slop) in const [
      ('an Android phone', 8.0),
      ('an iPhone', null),
    ]) {
      testWidgets("on $phone, a thumb's swipe slanted 25° turns, ahead of "
          "the list's scroll (KAP-903)", (tester) async {
        final state = await pump(tester, slop: slop);
        await slanted(tester, const Offset(300, 400), -160, 25, 240);
        expect(state.chosen, [PhoneTab.tasks]);
      });

      testWidgets("on $phone, a quick thumb's swipe slanted 22°, whose first "
          'move a frame on is past the slop both across and up, turns ahead '
          "of the list's scroll (KAP-903)", (tester) async {
        final state = await pump(tester, slop: slop);
        await slanted(tester, const Offset(300, 400), -240, 22, 64, frame: 16);
        expect(state.chosen, [PhoneTab.tasks]);
      });

      testWidgets('on $phone, a drag right along the bar carries the '
          'selection with the finger to the next tab, and the pages turn to '
          'match (KAP-903)', (tester) async {
        final state = await pump(tester, slop: slop);
        final from = tester.getCenter(selection).dx;
        final finger = await tester.startGesture(
          tester.getCenter(tabOf(PhoneTab.notes)),
        );
        for (var i = 0; i < 10; i++) {
          await finger.moveBy(const Offset(5, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(tester.getCenter(selection).dx, greaterThan(from + 20));
        expect(
          tester.getTopLeft(page(PhoneTab.notes)).dx,
          lessThan(-20),
          reason: 'the pages turn towards the next tab',
        );
        await finger.up();
        await tester.pumpAndSettle();
        expect(state.chosen, [PhoneTab.tasks]);
      });

      testWidgets('on $phone, a drag left along the bar goes back a tab '
          '(KAP-903)', (tester) async {
        final state = await pump(tester, slop: slop);
        await tester.tap(tabOf(PhoneTab.tasks));
        await tester.pumpAndSettle();
        await slanted(
          tester,
          tester.getCenter(tabOf(PhoneTab.tasks)),
          -50,
          0,
          240,
        );
        expect(state.chosen, [PhoneTab.tasks, PhoneTab.notes]);
      });

      testWidgets('on $phone, a swipe along the bar turns nothing where the '
          'page may not turn (KAP-903)', (tester) async {
        final state = await pump(tester, slop: slop, canSwipe: false);
        await slanted(
          tester,
          tester.getCenter(tabOf(PhoneTab.notes)),
          150,
          0,
          240,
        );
        expect(state.chosen, isEmpty);
      });

      testWidgets('on $phone, a flick of 30 pt turns (KAP-903)', (
        tester,
      ) async {
        final state = await pump(tester, slop: slop);
        await slanted(tester, const Offset(300, 400), -30, 0, 32);
        expect(state.chosen, [PhoneTab.tasks]);
      });

      testWidgets('on $phone, a swipe steeper than 30° scrolls the list and '
          'never turns', (tester) async {
        final state = await pump(tester, slop: slop);
        await slanted(tester, const Offset(300, 600), -160, 40, 240);
        expect(state.chosen, isEmpty);
        final list = tester.state<ScrollableState>(
          find.descendant(
            of: page(PhoneTab.notes),
            matching: find.byType(Scrollable),
          ),
        );
        expect(list.position.pixels, greaterThan(0));
      });
    }

    testWidgets('follows the finger, the selection with it, and turns once '
        'let go past a quarter', (tester) async {
      final phone = await pump(tester);
      final from = tester.getCenter(selection).dx;
      final step =
          tester.getCenter(tabOf(PhoneTab.tasks)).dx -
          tester.getCenter(tabOf(PhoneTab.notes)).dx;
      final drag = await tester.startGesture(const Offset(300, 300));
      await drag.moveBy(const Offset(-40, 0));
      await drag.moveBy(const Offset(-110, 0));
      await tester.pump();
      expect(tester.getTopLeft(page(PhoneTab.notes)).dx, closeTo(-150, 0.5));
      expect(tester.getTopLeft(page(PhoneTab.tasks)).dx, closeTo(243, 0.5));
      await tester.pump(const Duration(milliseconds: 600));
      expect(
        tester.getCenter(selection).dx,
        closeTo(from + step * 150 / 393, 1),
      );
      expect(phone.chosen, isEmpty);

      await drag.up();
      await tester.pumpAndSettle();
      expect(phone.chosen, [PhoneTab.tasks]);
      expect(tester.getTopLeft(page(PhoneTab.tasks)).dx, 0);
      expect(page(PhoneTab.notes), findsNothing, reason: 'kept, out of sight');
      expect(
        find.byKey(const ValueKey('page-notes'), skipOffstage: false),
        findsOneWidget,
      );
      expect(tester.getCenter(selection).dx, closeTo(from + step, 0.01));
      expect(stretchOf(tester), closeTo(1, 0.001));
    });

    testWidgets('builds a tab beside only once it shows', (tester) async {
      final phone = await pump(tester);
      expect(phone.built.toSet(), {PhoneTab.notes});
      final drag = await tester.startGesture(const Offset(300, 300));
      await drag.moveBy(const Offset(-40, 0));
      await drag.moveBy(const Offset(-20, 0));
      await tester.pump();
      expect(phone.built.toSet(), {PhoneTab.notes, PhoneTab.tasks});
      await drag.up();
      await tester.pumpAndSettle();
    });

    testWidgets('springs back from a short slow drag, and a short flick '
        'turns', (tester) async {
      final phone = await pump(tester);
      await tester.timedDragFrom(
        const Offset(300, 300),
        const Offset(-60, 0),
        const Duration(milliseconds: 600),
      );
      await tester.pumpAndSettle();
      expect(phone.chosen, isEmpty);
      expect(tester.getTopLeft(page(PhoneTab.notes)).dx, 0);

      await tester.flingFrom(
        const Offset(300, 300),
        const Offset(-60, 0),
        1200,
      );
      await tester.pumpAndSettle();
      expect(phone.chosen, [PhoneTab.tasks]);
    });

    testWidgets('meets resistance past the first and the last tab', (
      tester,
    ) async {
      final phone = await pump(tester);
      final drag = await tester.startGesture(const Offset(100, 300));
      await drag.moveBy(const Offset(40, 0));
      await drag.moveBy(const Offset(200, 0));
      await tester.pump();
      expect(
        tester.getTopLeft(page(PhoneTab.notes)).dx,
        inExclusiveRange(0, 0.08 * 393),
      );
      await drag.up();
      await tester.pumpAndSettle();
      expect(phone.chosen, isEmpty);

      await tester.tap(tabOf(PhoneTab.calendar));
      await tester.pumpAndSettle();
      await tester.dragFrom(const Offset(300, 300), const Offset(-250, 0));
      await tester.pumpAndSettle();
      expect(phone.chosen, [PhoneTab.calendar]);
    });

    testWidgets('a long drag flicked back the way it came calls the turn '
        'off', (tester) async {
      final phone = await pump(tester);
      final drag = await tester.startGesture(const Offset(300, 300));
      var at = Duration.zero;
      for (var i = 0; i < 20; i++) {
        at += const Duration(milliseconds: 16);
        await drag.moveBy(const Offset(-10, 0), timeStamp: at);
        await tester.pump(const Duration(milliseconds: 16));
      }
      for (var i = 0; i < 3; i++) {
        at += const Duration(milliseconds: 8);
        await drag.moveBy(const Offset(30, 0), timeStamp: at);
        await tester.pump(const Duration(milliseconds: 8));
      }
      await drag.up(timeStamp: at);
      await tester.pumpAndSettle();
      expect(phone.chosen, isEmpty);
      expect(tester.getTopLeft(page(PhoneTab.notes)).dx, 0);
    });

    testWidgets('a tap on the bar while a turn settles takes over, and the '
        "swipe's tab never comes after it", (tester) async {
      final phone = await pump(tester);
      final drag = await tester.startGesture(const Offset(300, 300));
      await drag.moveBy(const Offset(-40, 0));
      await drag.moveBy(const Offset(-110, 0));
      await tester.pump();
      await drag.up();
      await tester.pump(const Duration(milliseconds: 16));
      expect(phone.chosen, isEmpty, reason: 'still settling');
      await tester.tap(tabOf(PhoneTab.calendar));
      await tester.pumpAndSettle();
      expect(phone.chosen, [PhoneTab.calendar]);
      expect(tester.getTopLeft(page(PhoneTab.calendar)).dx, 0);
    });

    testWidgets('a scroll up or down never turns, however it drifts', (
      tester,
    ) async {
      final phone = await pump(tester);
      await tester.dragFrom(const Offset(200, 500), const Offset(-30, -300));
      await tester.pumpAndSettle();
      expect(phone.chosen, isEmpty);
    });

    testWidgets("where it can't start, nothing turns", (tester) async {
      final phone = await pump(tester, canSwipe: false);
      await tester.dragFrom(const Offset(300, 300), const Offset(-250, 0));
      await tester.pumpAndSettle();
      expect(phone.chosen, isEmpty);
      expect(tester.getTopLeft(page(PhoneTab.notes)).dx, 0);
    });

    testWidgets('under reduce motion, nothing follows the finger and a turn '
        'crossfades', (tester) async {
      final phone = await pump(tester, reduceMotion: true);
      final from = tester.getCenter(selection).dx;
      final drag = await tester.startGesture(const Offset(300, 300));
      await drag.moveBy(const Offset(-40, 0));
      await drag.moveBy(const Offset(-160, 0));
      await tester.pump();
      expect(tester.getTopLeft(page(PhoneTab.notes)).dx, 0);
      expect(tester.getCenter(selection).dx, from);
      await drag.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      expect(tester.getTopLeft(page(PhoneTab.tasks)).dx, 0);
      final fading = tester
          .widgetList<Opacity>(
            find.ancestor(
              of: page(PhoneTab.tasks),
              matching: find.byType(Opacity),
            ),
          )
          .map((opacity) => opacity.opacity);
      expect(fading.any((opacity) => opacity > 0 && opacity < 1), isTrue);
      await tester.pumpAndSettle();
      expect(phone.chosen, [PhoneTab.tasks]);
    });
  });

  group("the selection's movement", () {
    testWidgets('a tap sends it stretched the way it goes, over the tabs it '
        'passes, magnified, and it settles at rest', (tester) async {
      await pump(tester);
      final rest = tester.getSize(selection);

      expect(magnified(tester, PhoneTab.tasks), 1);

      await tester.tap(tabOf(PhoneTab.calendar));
      await tester.pump();
      var widest = 0.0;
      var lifted = 1.0;
      var leadsRight = false;
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        widest = [widest, stretchOf(tester)].reduce((a, b) => a > b ? a : b);
        lifted = [
          lifted,
          magnified(tester, PhoneTab.tasks),
          magnified(tester, PhoneTab.calendar),
        ].reduce((a, b) => a > b ? a : b);
        final rect = tester.getRect(selection);
        final middle = tester.getCenter(tabOf(PhoneTab.tasks)).dx;
        if (rect.center.dx < middle && rect.right > middle) leadsRight = true;
      }
      expect(widest, greaterThan(1.15), reason: 'it stretches');
      expect(lifted, greaterThan(1.03), reason: 'the tabs it passes magnify');
      expect(leadsRight, isTrue);
      await tester.pumpAndSettle();
      expect(tester.getSize(selection).width, closeTo(rest.width, 0.01));
      expect(tester.getSize(selection).height, rest.height);
      expect(
        tester.getCenter(selection).dx,
        closeTo(tester.getCenter(tabOf(PhoneTab.calendar)).dx, 0.01),
      );
      expect(magnified(tester, PhoneTab.tasks), 1);
      expect(magnified(tester, PhoneTab.calendar), 1);
    });

    testWidgets('under reduce motion, it fades from the tab it left to the '
        'one tapped, with nothing magnified', (tester) async {
      await pump(tester, reduceMotion: true);
      await tester.tap(tabOf(PhoneTab.calendar));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 75));
      final capsules = find.descendant(
        of: bar,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is FloatingGlass && widget.role == GlassRole.selected,
        ),
      );
      expect(capsules, findsNWidgets(2));
      for (final capsule in capsules.evaluate()) {
        expect(
          tester.getSize(find.byWidget(capsule.widget)).width,
          closeTo(tester.getSize(tabOf(PhoneTab.notes)).width, 0.01),
        );
      }
      expect(magnified(tester, PhoneTab.tasks), 1);
      await tester.pumpAndSettle();
      expect(capsules, findsOneWidget);
    });
  });

  group('the bar and its + as they shrink and come back', () {
    testWidgets('spring a little past their marks, the + a beat behind, '
        'drawing a neck between them as they part, and none at rest', (
      tester,
    ) async {
      await pump(tester);
      final neck = find.byKey(const ValueKey('phone-bar-neck'));
      expect(neck, findsNothing);
      await tester.drag(page(PhoneTab.notes), const Offset(0, -300));
      await tester.pump();
      var sawNeck = false;
      var plusBehind = false;
      var smallest = double.infinity;
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (neck.evaluate().isNotEmpty) sawNeck = true;
        final barHeight = tester.getSize(bar).height;
        if (tester.getSize(plus).height > barHeight + 0.5) plusBehind = true;
        smallest = smallest < barHeight ? smallest : barHeight;
      }
      expect(sawNeck, isTrue);
      expect(plusBehind, isTrue);
      expect(smallest, lessThan(48), reason: 'past the mark, and back');
      await tester.pumpAndSettle();
      expect(neck, findsNothing);
      expect(tester.getSize(bar), const Size(64, 48));

      await tester.drag(page(PhoneTab.notes), const Offset(0, 150));
      await tester.pumpAndSettle();
      expect(tester.getSize(bar), const Size(280, 62));
      expect(neck, findsNothing);
    });

    testWidgets('under reduce motion, change at once and fade what they hold '
        'in', (tester) async {
      await pump(tester, reduceMotion: true);
      await tester.drag(page(PhoneTab.notes), const Offset(0, -300));
      await tester.pump();
      expect(tester.getSize(bar), const Size(64, 48));
      expect(find.byKey(const ValueKey('phone-bar-neck')), findsNothing);
      final shrunk = tester.widget<Opacity>(
        find
            .ancestor(
              of: find.byKey(const ValueKey('phone-bar-shrunk')),
              matching: find.byType(Opacity),
            )
            .first,
      );
      expect(shrunk.opacity, lessThan(1));
      await tester.pumpAndSettle();
    });
  });

  group('a press', () {
    testWidgets('swells the bar under the finger, with a glow on glass, and '
        'it springs back on release', (tester) async {
      await pump(tester);
      final press = await tester.startGesture(
        tester.getCenter(tabOf(PhoneTab.tasks)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(barTransform(tester).getMaxScaleOnAxis(), greaterThan(1.02));
      expect(tester.widget<FloatingGlass>(bar).light?.glow, greaterThan(0.5));
      await press.up();
      await tester.pumpAndSettle();
      expect(barTransform(tester).getMaxScaleOnAxis(), 1);
      expect(tester.widget<FloatingGlass>(bar).light!.isDark, isTrue);
    });

    testWidgets('swells the + too', (tester) async {
      await pump(tester);
      final press = await tester.startGesture(tester.getCenter(plus));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      final scale = tester
          .widget<Transform>(
            find.ancestor(of: plus, matching: find.byType(Transform)).first,
          )
          .transform
          .getMaxScaleOnAxis();
      expect(scale, greaterThan(1.04));
      await press.cancel();
      await tester.pumpAndSettle();
    });

    testWidgets('under reduce motion only glows', (tester) async {
      await pump(tester, reduceMotion: true);
      final press = await tester.startGesture(
        tester.getCenter(tabOf(PhoneTab.tasks)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(barTransform(tester).getMaxScaleOnAxis(), 1);
      expect(tester.widget<FloatingGlass>(bar).light?.glow, greaterThan(0.5));
      await press.up();
      await tester.pumpAndSettle();
    });
  });

  group('the page passing under it', () {
    Future<double> flingAndWatch(
      WidgetTester tester, {
      required bool sheen,
    }) async {
      await tester.fling(page(PhoneTab.notes), const Offset(0, -400), 4000);
      var most = 0.0;
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final value = sheen
            ? tester.widget<FloatingGlass>(bar).light!.sheen
            : barTransform(tester).storage[5];
        if (value > most) most = value;
      }
      await tester.pumpAndSettle();
      return most;
    }

    testWidgets('lights glass along its rim and stretches it a little on a '
        'fast fling, and at rest leaves it as it was', (tester) async {
      await pump(tester);
      expect(await flingAndWatch(tester, sheen: true), greaterThan(0.3));
      expect(tester.widget<FloatingGlass>(bar).light!.isDark, isTrue);
      await tester.drag(page(PhoneTab.notes), const Offset(0, 200));
      await tester.pumpAndSettle();
      final stretch = await flingAndWatch(tester, sheen: false);
      expect(stretch, greaterThan(1.005));
      expect(stretch, lessThan(1.06));
      expect(barTransform(tester).getMaxScaleOnAxis(), 1);
    });

    testWidgets('casts no light on a solid bar, below iOS 26', (tester) async {
      await pump(tester, iOS: 18);
      expect(tester.widget<FloatingGlass>(bar).look, GlassLook.solid);
      expect(await flingAndWatch(tester, sheen: true), 0);
    });

    testWidgets('under reduce motion neither lights nor stretches it', (
      tester,
    ) async {
      await pump(tester, reduceMotion: true);
      expect(await flingAndWatch(tester, sheen: true), 0);
      expect(await flingAndWatch(tester, sheen: false), 1);
    });
  });

  testWidgets('glass blurs no more than the bar and the + at rest and while '
      'they move, besides the neck while they part', (tester) async {
    await pump(tester);
    int blurs() => find
        .byWidgetPredicate((widget) => widget is BackdropFilter)
        .evaluate()
        .length;
    expect(blurs(), 2);
    expect(
      tester.renderObjectList<RenderBackdropFilter>(
        find.byType(BackdropFilter),
      ),
      hasLength(2),
    );
    await tester.tap(tabOf(PhoneTab.calendar));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      expect(blurs(), 2);
    }
    await tester.pumpAndSettle();
  });
}
