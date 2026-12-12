import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/system_transparency.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/chrome_capsule.dart';
import 'package:kapy_notes/ui/day_strip.dart';
import 'package:kapy_notes/ui/floating_glass.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

/// The desktop's and the iPad's glass (Liquid Glass, Final M1 and M4): the
/// toolbar row's capsules and what opens from them are glass on macOS and
/// iPadOS 26 and later, and solid everywhere else, under Reduce
/// Transparency, and, outlined, under Increase Contrast.
void main() {
  setUpAll(loadTestFonts);

  void on(TargetPlatform platform, {int? version}) {
    AppPlatform.debugTargetPlatformOverride = platform;
    AppPlatform.debugAppleVersionOverride = version;
    addTearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      AppPlatform.debugAppleVersionOverride = null;
    });
  }

  Future<SystemTransparency> pump(
    WidgetTester tester, {
    ThemeData? theme,
    bool reduced = false,
  }) async {
    final transparency = SystemTransparency()..value = reduced;
    addTearDown(transparency.dispose);
    await tester.pumpWidget(
      SystemTransparencyScope(
        notifier: transparency,
        child: MaterialApp(
          theme: theme ?? KapyTheme.light(),
          home: Scaffold(
            body: RepaintBoundary(
              child: BackdropGroup(
                child: Stack(
                  children: [
                    // A page under the glass, so the blur shows.
                    Positioned.fill(
                      child: Column(
                        children: [
                          for (var line = 0; line < 30; line++)
                            Expanded(
                              child: ColoredBox(
                                color: line.isEven
                                    ? const Color(0xFFD9692A)
                                    : const Color(0xFF5873A8),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const ChromeCapsule(
                            key: ValueKey('group'),
                            child: SizedBox(width: 120),
                          ),
                          const ChromeCapsule(
                            key: ValueKey('raised'),
                            role: CapsuleRole.raised,
                            child: SizedBox(width: 120),
                          ),
                          DayPicker(
                            month: DateTime(2026, 11),
                            today: DateTime(2026, 11, 21),
                            filled: DateTime(2026, 11, 21),
                            counts: (_) => const {},
                            firstWeekday: DateTime.monday,
                            onPicked: (_) {},
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return transparency;
  }

  FloatingGlass glassOf(WidgetTester tester, String key) =>
      tester.widget<FloatingGlass>(
        find.descendant(
          of: find.byKey(ValueKey(key)),
          matching: find.byType(FloatingGlass),
        ),
      );
  FloatingGlass month(WidgetTester tester) => tester.widget<FloatingGlass>(
    find.descendant(
      of: find.byType(DayPicker),
      matching: find.byType(FloatingGlass),
    ),
  );

  testWidgets('on macOS 26 the row is glass, the navigator and the month '
      'thicker glass, each blurring the page under it', (tester) async {
    on(TargetPlatform.macOS, version: 26);
    await pump(tester);
    expect(glassOf(tester, 'group').look, GlassLook.glass);
    expect(glassOf(tester, 'group').role, GlassRole.bar);
    expect(glassOf(tester, 'raised').role, GlassRole.thick);
    expect(month(tester).role, GlassRole.thick);
    expect(month(tester).radius, 18);
    expect(find.byType(BackdropFilter), findsNWidgets(3));
  });

  testWidgets('on an iPad on iPadOS 26 the row is glass too', (tester) async {
    on(TargetPlatform.iOS, version: 26);
    await pump(tester);
    expect(glassOf(tester, 'group').look, GlassLook.glass);
  });

  for (final (name, platform, version) in [
    ('macOS 15', TargetPlatform.macOS, 15),
    ('Windows', TargetPlatform.windows, null),
    ('Linux', TargetPlatform.linux, null),
    ('iPadOS 18', TargetPlatform.iOS, 18),
  ]) {
    testWidgets('on $name the row keeps solid colours and blurs nothing', (
      tester,
    ) async {
      on(platform, version: version);
      await pump(tester);
      expect(glassOf(tester, 'group').look, GlassLook.solid);
      expect(month(tester).look, GlassLook.solid);
      expect(find.byType(BackdropFilter), findsNothing);
    });
  }

  testWidgets('Reduce Transparency turns the glass solid while the app is '
      'open, and back', (tester) async {
    on(TargetPlatform.macOS, version: 26);
    final transparency = await pump(tester);
    expect(glassOf(tester, 'group').look, GlassLook.glass);

    transparency.value = true;
    await tester.pump();
    expect(glassOf(tester, 'group').look, GlassLook.solid);
    expect(glassOf(tester, 'raised').look, GlassLook.solid);
    expect(month(tester).look, GlassLook.solid);
    expect(find.byType(BackdropFilter), findsNothing);

    transparency.value = false;
    await tester.pump();
    expect(glassOf(tester, 'group').look, GlassLook.glass);
  });

  testWidgets('the Mac answers whether Reduce Transparency is on', (
    tester,
  ) async {
    on(TargetPlatform.macOS, version: 26);
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemTransparency.channel,
      (call) async => call.method == 'reduceTransparency' ? true : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemTransparency.channel,
        null,
      ),
    );
    final transparency = SystemTransparency();
    addTearDown(transparency.dispose);
    await transparency.start();
    expect(transparency.value, isTrue);
  });

  testWidgets('Increase Contrast draws the row solid with an outline', (
    tester,
  ) async {
    on(TargetPlatform.macOS, version: 26);
    await pump(tester, theme: KapyTheme.dark(increaseContrast: true));
    expect(glassOf(tester, 'group').look, GlassLook.outlined);
    expect(glassOf(tester, 'raised').look, GlassLook.outlined);
    expect(month(tester).look, GlassLook.outlined);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets('a tab, a day or the month open inside a group is a lit chip '
      'on glass, and the control fill on solid', (tester) async {
    BoxDecoration? fill(BuildContext context) =>
        ChromeCapsule.innerFill(context, selected: true, hovered: false);
    on(TargetPlatform.macOS, version: 26);
    await pump(tester);
    final context = tester.element(find.byKey(const ValueKey('group')));
    expect(fill(context)!.color, const Color(0xE6FFFFFF));
    expect(fill(context)!.boxShadow, isNotEmpty);
    expect(
      ChromeCapsule.innerFill(context, selected: false, hovered: false),
      isNull,
    );

    AppPlatform.debugAppleVersionOverride = 15;
    await pump(tester);
    final solid = tester.element(find.byKey(const ValueKey('group')));
    expect(fill(solid)!.color, solid.palette.controlBackground);
    expect(
      ChromeCapsule.innerFill(solid, selected: false, hovered: true)!.color,
      solid.palette.hoverWash,
    );
  });
}
