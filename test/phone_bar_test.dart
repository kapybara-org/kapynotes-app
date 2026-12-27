import 'dart:async';

import 'package:flutter/rendering.dart' show RenderBackdropFilter;
import 'package:flutter/semantics.dart' show SemanticsNode;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/system_transparency.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/context_menu.dart' show KapyMenuAction;
import 'package:kapy_notes/ui/floating_glass.dart';
import 'package:kapy_notes/ui/spaces_rail.dart';
import 'package:material_ui/material_ui.dart';

import 'kapy_icon_finder.dart';

/// The bar's tabs from left to right, by name.
List<String> barOrder(WidgetTester tester) {
  final tabs = [
    for (final tab in PhoneTab.values)
      if (find.byKey(ValueKey('bar-${tab.name}')).evaluate().isNotEmpty)
        (
          tab.name,
          tester.getCenter(find.byKey(ValueKey('bar-${tab.name}'))).dx,
        ),
  ]..sort((a, b) => a.$2.compareTo(b.$2));
  return [for (final (name, _) in tabs) name];
}

void main() {
  Future<void> pumpBar(
    WidgetTester tester, {
    required double scale,
    required Size size,
    PhoneTab tab = PhoneTab.notes,
    ValueChanged<PhoneTab>? onSelected,
    List<KapyMenuAction> createActions = const [],
    ValueChanged<String>? onCreateAction,
    bool showTasks = true,
    Widget? ask,
    bool notesDot = false,
    VoidCallback? onTapPlus,
    String plusLabel = 'New',
    ThemeData? theme,
    SystemTransparency? transparency,
    Widget child = const SizedBox.expand(),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final reduce = transparency ?? SystemTransparency();
    if (transparency == null) addTearDown(reduce.dispose);
    await tester.pumpWidget(
      SystemTransparencyScope(
        notifier: reduce,
        child: MaterialApp(
          theme: theme ?? KapyTheme.dark(),
          home: PhoneSpaces(
            tab: tab,
            onSelected: onSelected ?? (_) {},
            showTasks: showTasks,
            ask: ask,
            notesDot: notesDot,
            onTapPlus: onTapPlus,
            plusLabel: plusLabel,
            createActions: createActions,
            onCreateAction: onCreateAction ?? (_) {},
            page: (_, _) => child,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// iOS at [version], for this test.
  void onIOS(int version) {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    AppPlatform.debugAppleVersionOverride = version;
    addTearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      AppPlatform.debugAppleVersionOverride = null;
    });
  }

  final barFinder = find.byKey(const ValueKey('phone-bar'));
  final plusFinder = find.byKey(const ValueKey('phone-new'));
  final shrunkFinder = find.byKey(const ValueKey('phone-bar-shrunk'));
  GlassLook lookOf(WidgetTester tester, Finder finder) =>
      tester.widget<FloatingGlass>(finder).look;
  FloatingGlass plusGlass(WidgetTester tester) => tester.widget<FloatingGlass>(
    find.descendant(of: plusFinder, matching: find.byType(FloatingGlass)),
  );

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    for (final (scale, size) in [
      (1.0, const Size(393, 852)),
      (1.3, const Size(393, 852)),
      (2.0, const Size(412, 915)),
      (3.1, const Size(375, 667)),
    ]) {
      testWidgets('the bar fits its labels at $scale× text on '
          '${platform.name}', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        await pumpBar(tester, scale: scale, size: size);
        expect(tester.takeException(), isNull);
        for (final label in ['Notes', 'Tasks', 'Calendar']) {
          final text = find.text(label);
          expect(text, findsOneWidget, reason: label);
          expect(
            tester.getSize(text).height,
            lessThanOrEqualTo(14 * 1.3 + 0.5),
            reason: label,
          );
        }
      });
    }
  }

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('on ${platform.name} a toast sits above the bar and its +, '
        'and back at the bottom edge over a sheet', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.padding = const FakeViewPadding(bottom: 34);
      addTearDown(tester.view.resetPadding);
      await pumpBar(tester, scale: 1, size: const Size(393, 852));
      final context = tester.element(find.byType(SizedBox).last);
      final toast = find.byKey(const ValueKey('toast-surface'));

      Toast.show(context, 'Copied');
      await tester.pumpAndSettle();
      final top = [
        tester.getTopLeft(find.byKey(const ValueKey('phone-bar'))).dy,
        tester.getTopLeft(find.bySemanticsLabel('New')).dy,
      ].reduce((a, b) => a < b ? a : b);
      expect(tester.getBottomLeft(toast).dy, lessThanOrEqualTo(top - 16));
      expect(tester.getTopLeft(toast).dx, 16);
      expect(tester.getTopRight(toast).dx, 393 - 16);

      unawaited(
        showModalBottomSheet<void>(
          context: context,
          builder: (_) => const SizedBox(height: 200),
        ),
      );
      await tester.pumpAndSettle();
      Toast.show(context, 'Copied');
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(toast).dy, 852 - 34 - 16);
      expect(tester.getSize(toast).width, 393 - 32, reason: 'the same card');
    });
  }

  testWidgets('with the bar in a navigator of its own, as on Home, a sheet '
      'from the one around it takes a toast back to the bottom edge', (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.view.padding = const FakeViewPadding(bottom: 34);
    addTearDown(tester.view.resetPadding);
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: ToastClearanceScope(
          child: Navigator(
            pages: [
              MaterialPage<void>(
                child: PhoneSpaces(
                  tab: PhoneTab.notes,
                  onSelected: (_) {},
                  createActions: const [],
                  onCreateAction: (_) {},
                  page: (_, _) => const SizedBox.expand(),
                ),
              ),
            ],
            onDidRemovePage: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final outer = tester.element(find.byType(ToastClearanceScope));
    final toast = find.byKey(const ValueKey('toast-surface'));

    Toast.show(outer, 'Removed Carol from this note');
    await tester.pumpAndSettle();
    expect(
      tester.getBottomLeft(toast).dy,
      lessThanOrEqualTo(
        tester.getTopLeft(find.byKey(const ValueKey('phone-bar'))).dy - 16,
      ),
    );

    unawaited(
      showModalBottomSheet<void>(
        context: outer,
        builder: (_) => const SizedBox(height: 200),
      ),
    );
    await tester.pumpAndSettle();
    Toast.show(outer, 'Removed Carol from this note');
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(toast).dy, 852 - 34 - 16);
  });

  for (final (name, version, platform) in [
    ('iOS 18', 18, TargetPlatform.iOS),
    ('iOS 25', 25, TargetPlatform.iOS),
    ('Android', 0, TargetPlatform.android),
  ]) {
    testWidgets('on $name the bar, its open tab and its + float solid, in '
        "today's colours, and blur nothing", (tester) async {
      onIOS(version);
      AppPlatform.debugTargetPlatformOverride = platform;
      await pumpBar(tester, scale: 1, size: const Size(393, 852));
      expect(lookOf(tester, barFinder), GlassLook.solid);
      expect(
        lookOf(tester, find.byKey(const ValueKey('bar-open'))),
        GlassLook.solid,
      );
      expect(plusGlass(tester).look, GlassLook.solid);
      expect(find.byType(BackdropFilter), findsNothing);
    });
  }

  testWidgets('on iOS 26 the bar and its + are glass, blurring the page '
      'under them through one shared read of it', (tester) async {
    onIOS(26);
    await pumpBar(tester, scale: 1, size: const Size(393, 852));
    expect(lookOf(tester, barFinder), GlassLook.glass);
    expect(plusGlass(tester).look, GlassLook.glass);
    final filters = tester
        .renderObjectList<RenderBackdropFilter>(find.byType(BackdropFilter))
        .toList();
    expect(filters, hasLength(2), reason: 'the bar and the +, nothing else');
    expect(filters.first.backdropKey, isNotNull);
    expect(filters.last.backdropKey, filters.first.backdropKey);
    expect(
      find.descendant(of: barFinder, matching: find.byType(BackdropFilter)),
      findsOneWidget,
    );
  });

  testWidgets('on iOS 27 Reduce Transparency turns the glass solid, and '
      'back, while the app is open', (tester) async {
    onIOS(27);
    final transparency = SystemTransparency();
    addTearDown(transparency.dispose);
    await pumpBar(
      tester,
      scale: 1,
      size: const Size(393, 852),
      transparency: transparency,
    );
    expect(lookOf(tester, barFinder), GlassLook.glass);

    transparency.value = true;
    await tester.pump();
    expect(lookOf(tester, barFinder), GlassLook.solid);
    expect(plusGlass(tester).look, GlassLook.solid);
    expect(find.byType(BackdropFilter), findsNothing);

    transparency.value = false;
    await tester.pump();
    expect(lookOf(tester, barFinder), GlassLook.glass);
    expect(find.byType(BackdropFilter), findsNWidgets(2));
  });

  for (final version in [26, 18]) {
    testWidgets('on iOS $version Increase Contrast draws the bar solid with '
        'an outline, and every label at full strength', (tester) async {
      onIOS(version);
      final theme = KapyTheme.light(increaseContrast: true);
      await pumpBar(tester, scale: 1, size: const Size(393, 852), theme: theme);
      expect(lookOf(tester, barFinder), GlassLook.outlined);
      expect(find.byType(BackdropFilter), findsNothing);
      final ink = theme.extension<CalcPalette>()!.textPrimary;
      for (final label in ['Notes', 'Tasks', 'Calendar']) {
        expect(tester.widget<Text>(find.text(label)).style!.color, ink);
      }
    });
  }

  testWidgets("at 393 the bar is P1's 280 by 62 from 16 and 22 up, three "
      'tabs inside 4, 2 apart, labels at 10 / 12, and the + a 62 circle 19 '
      'past it', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await pumpBar(tester, scale: 1, size: const Size(393, 852));
    expect(
      tester.getRect(barFinder),
      const Rect.fromLTWH(16, 852 - 22 - 62, 280, 62),
    );
    const tab = (280 - 4 * 2 - 2 * 2) / 3;
    for (final (i, name, label) in [
      (0, 'notes', 'Notes'),
      (1, 'tasks', 'Tasks'),
      (2, 'calendar', 'Calendar'),
    ]) {
      final rect = tester.getRect(find.byKey(ValueKey('bar-$name')));
      expect(rect.width, closeTo(tab, 0.01), reason: name);
      expect(rect.height, 54, reason: name);
      expect(rect.left, closeTo(16 + 4 + i * (tab + 2), 0.01), reason: name);
      final style = tester.widget<Text>(find.text(label)).style!;
      expect(style.fontSize, 10, reason: name);
      expect(style.height, 12 / 10, reason: name);
      expect(
        style.fontWeight,
        AppWeight.font(name == 'notes' ? AppWeight.semibold : AppWeight.medium),
        reason: name,
      );
    }
    expect(
      tester.getRect(find.byKey(const ValueKey('bar-open'))),
      tester.getRect(find.byKey(const ValueKey('bar-notes'))),
    );
    expect(
      tester.getRect(plusFinder),
      const Rect.fromLTWH(16 + 280 + 19, 852 - 22 - 62, 62, 62),
    );
  });

  for (final (side, padding) in [
    ('right', const FakeViewPadding(right: 84, bottom: 34)),
    ('left', const FakeViewPadding(left: 84, bottom: 34)),
  ]) {
    testWidgets('on a folded iPhone Duo with the status column on the $side, '
        'the bar and its + stay 12 clear of it', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.view.padding = padding;
      addTearDown(tester.view.resetPadding);
      await pumpBar(tester, scale: 1, size: const Size(466, 678));
      final bar = tester.getRect(find.byKey(const ValueKey('phone-bar')));
      final plus = tester.getRect(find.byKey(const ValueKey('phone-new')));
      if (side == 'right') {
        expect(bar.left, 16);
        expect(plus.right, 466 - 84 - 12);
      } else {
        expect(bar.left, 84 + 12);
        expect(plus.right, 466 - 16);
      }
      expect(plus.left - bar.right, 19);
      expect(plus.size, const Size(62, 62));
      expect(tester.takeException(), isNull);
    });
  }

  group("Android's bar", () {
    final android = TargetPlatformVariant.only(TargetPlatform.android);
    setUp(
      () => AppPlatform.debugTargetPlatformOverride = TargetPlatform.android,
    );
    tearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final bar = find.byKey(const ValueKey('phone-bar'));
    final plus = find.byKey(const ValueKey('phone-new'));

    testWidgets("is P1's solid capsule with the + on its own beside it, and "
        "not Material's bar and button", (tester) async {
      await pumpBar(tester, scale: 1, size: const Size(412, 915));
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(tester.getSize(bar).height, 62);
      expect(tester.widget<FloatingGlass>(bar).role, GlassRole.bar);
      expect(tester.widget<FloatingGlass>(bar).look, GlassLook.solid);
      expect(tester.getSize(plus), const Size.square(62));
      expect(plusGlass(tester).role, GlassRole.accent);
      expect(plusGlass(tester).look, GlassLook.solid);
      expect(tester.getRect(plus).left - tester.getRect(bar).right, 19);
      expect(tester.getCenter(plus).dy, tester.getCenter(bar).dy);
    }, variant: android);

    testWidgets('reads each tab to TalkBack as a button by its name, the '
        'open one selected', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpBar(
        tester,
        scale: 1,
        size: const Size(412, 915),
        tab: PhoneTab.tasks,
      );
      for (final (tab, label) in [
        (PhoneTab.notes, 'Notes'),
        (PhoneTab.tasks, 'Tasks'),
        (PhoneTab.calendar, 'Calendar'),
      ]) {
        expect(
          tester.getSemantics(find.byKey(ValueKey('bar-${tab.name}'))),
          matchesSemantics(
            label: label,
            isButton: true,
            hasSelectedState: true,
            isSelected: tab == PhoneTab.tasks,
            hasTapAction: true,
          ),
          reason: label,
        );
      }
      semantics.dispose();
    }, variant: android);

    for (final (mode, inset, lift) in [
      ('no', 0.0, 22.0),
      ('three-button', 48.0, 56.0),
      ('gesture', 24.0, 32.0),
    ]) {
      testWidgets('clears $mode navigation, $lift above the bottom', (
        tester,
      ) async {
        tester.view.viewPadding = FakeViewPadding(bottom: inset);
        tester.view.padding = FakeViewPadding(bottom: inset);
        await pumpBar(tester, scale: 1, size: const Size(412, 915));
        expect(915 - tester.getRect(bar).bottom, lift);
        expect(915 - tester.getRect(plus).bottom, lift);
      }, variant: android);
    }
  });

  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('on ${platform.name} the tabs rest in T3 and the open one is '
        'T1, at 20', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpBar(tester, scale: 1, size: const Size(393, 852));
      final palette = KapyTheme.darkPalette;
      KapyIcon icon(String tab, KapyIconData data) => tester.widget<KapyIcon>(
        find.descendant(
          of: find.byKey(ValueKey('bar-$tab')),
          matching: findKapyIcon(data),
        ),
      );

      expect(icon('notes', KapyIcons.noteOutlined).color, palette.textPrimary);
      expect(icon('notes', KapyIcons.noteOutlined).size, 21);
      expect(
        icon('tasks', KapyIcons.checklistRounded).color,
        palette.textSecondary,
      );
      expect(
        icon('calendar', KapyIcons.calendarDateOutlined).color,
        palette.textSecondary,
      );
    });

    testWidgets('on ${platform.name} the bar is Notes, Tasks and Calendar, '
        'each tab handing back its own, with + on its own', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final chosen = <PhoneTab>[];
      final made = <String>[];
      await pumpBar(
        tester,
        scale: 1,
        size: const Size(393, 852),
        tab: PhoneTab.tasks,
        onSelected: chosen.add,
        createActions: const [
          KapyMenuAction(
            value: 'note',
            label: 'New note',
            icon: KapyIcons.addRounded,
          ),
        ],
        onCreateAction: made.add,
      );
      final bar = find.byKey(const ValueKey('phone-bar'));
      final plus = find.byKey(const ValueKey('phone-new'));
      final tabs = [
        for (final tab in PhoneTab.values)
          find.byKey(ValueKey('bar-${tab.name}')),
      ];
      expect(
        tester.getCenter(tabs[0]).dx,
        lessThan(tester.getCenter(tabs[1]).dx),
      );
      expect(
        tester.getCenter(tabs[1]).dx,
        lessThan(tester.getCenter(tabs[2]).dx),
      );
      expect(PhoneTab.values, [
        PhoneTab.notes,
        PhoneTab.tasks,
        PhoneTab.calendar,
      ]);
      for (final tab in tabs) {
        expect(find.descendant(of: bar, matching: tab), findsOneWidget);
      }
      for (final gone in ['folders', 'drawings', 'settings']) {
        expect(find.byKey(ValueKey('bar-$gone')), findsNothing, reason: gone);
      }
      expect(find.descendant(of: bar, matching: plus), findsNothing);
      expect(tester.getRect(plus).left - tester.getRect(bar).right, 19);
      expect(tester.getRect(plus).right, 393 - 16);
      expect(tester.getRect(bar).left, 16);
      expect(tester.getCenter(plus).dy, closeTo(tester.getCenter(bar).dy, 0.5));
      expect(
        tester.getSemantics(tabs[1]),
        matchesSemantics(
          label: 'Tasks',
          isButton: true,
          isSelected: true,
          hasSelectedState: true,
          hasTapAction: true,
        ),
      );
      expect(tester.getSize(plus), const Size.square(62));

      for (final tab in tabs) {
        await tester.tap(tab);
      }
      await tester.tap(plus);
      await tester.pumpAndSettle();
      expect(chosen, PhoneTab.values);
      expect(made, isEmpty);
      await tester.tap(find.byKey(const ValueKey('phone-new-note')));
      await tester.pumpAndSettle();
      expect(made, ['note']);
    });

    testWidgets('on ${platform.name} the ask bar stands over the tabs, 48 '
        'tall and 10 above them, from edge to edge of the bar and the + '
        '(KAP-1000)', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpBar(
        tester,
        scale: 1,
        size: const Size(393, 852),
        ask: const SizedBox.expand(key: ValueKey('ask')),
      );
      expect(barOrder(tester), ['notes', 'tasks', 'calendar']);
      final bar = tester.getRect(barFinder);
      final ask = tester.getRect(find.byKey(const ValueKey('ask')));
      expect(ask.left, bar.left);
      expect(ask.right, tester.getRect(plusFinder).right);
      expect(ask.height, 48);
      expect(bar.top - ask.bottom, 10);
    });

    testWidgets('on ${platform.name} a build without Tasks leaves its tab '
        'out', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpBar(
        tester,
        scale: 1,
        size: const Size(393, 852),
        showTasks: false,
      );
      expect(find.byKey(const ValueKey('bar-notes')), findsOneWidget);
      expect(find.byKey(const ValueKey('bar-tasks')), findsNothing);
      expect(barOrder(tester), ['notes', 'calendar']);
    });

    testWidgets('on ${platform.name} without Tasks, Calendar still stands '
        'beside Notes, the bar keeping its width', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpBar(
        tester,
        scale: 1,
        size: const Size(393, 852),
        showTasks: false,
      );
      expect(barOrder(tester), ['notes', 'calendar']);
      expect(
        tester.getRect(find.byKey(const ValueKey('phone-bar'))).width,
        280,
        reason: 'the bar keeps its width, and the + stays on its own',
      );
    });

    testWidgets('on ${platform.name} a + with a tap of its own, as Tasks\' '
        'adds a task, does that on a tap and still opens New on a hold, and '
        'a screen reader reaches both', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final semantics = tester.ensureSemantics();
      var tapped = 0;
      final made = <String>[];
      await pumpBar(
        tester,
        scale: 1,
        size: const Size(393, 852),
        tab: PhoneTab.tasks,
        onTapPlus: () => tapped++,
        plusLabel: 'New task',
        createActions: const [
          KapyMenuAction(
            value: 'note',
            label: 'New note',
            icon: KapyIcons.addRounded,
          ),
        ],
        onCreateAction: made.add,
      );
      final plus = find.byKey(const ValueKey('phone-new'));
      await tester.tap(plus);
      await tester.pumpAndSettle();
      expect(tapped, 1);
      expect(find.byKey(const ValueKey('phone-new-note')), findsNothing);

      await tester.longPress(plus);
      await tester.pumpAndSettle();
      expect(tapped, 1);
      await tester.tap(find.byKey(const ValueKey('phone-new-note')));
      await tester.pumpAndSettle();
      expect(made, ['note']);

      expect(
        tester.getSemantics(plus),
        isSemantics(
          label: 'New task',
          isButton: true,
          hasTapAction: true,
          hasLongPressAction: true,
        ),
      );
      semantics.dispose();
    });

    testWidgets('on ${platform.name} a screen reader presses the + as a tap '
        'does for its menu, where it presses a choice or Close as a tap '
        'does (KAP-365)', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final semantics = tester.ensureSemantics();
      final made = <String>[];
      await pumpBar(
        tester,
        scale: 1,
        size: const Size(393, 852),
        createActions: const [
          KapyMenuAction(
            value: 'drawing',
            label: 'New drawing',
            icon: KapyIcons.addRounded,
          ),
          KapyMenuAction(
            value: 'folder',
            label: 'New notebook',
            icon: KapyIcons.addRounded,
            enabled: false,
          ),
        ],
        onCreateAction: made.add,
      );
      SemanticsNode node(String key) =>
          tester.getSemantics(find.byKey(ValueKey(key)));
      Future<void> tap(SemanticsNode node) async {
        tester.semantics.tap(
          find.semantics.byPredicate((n) => n.id == node.id),
        );
        await tester.pumpAndSettle();
      }

      final plus = node('phone-new');
      expect(
        plus,
        isSemantics(label: 'New', isButton: true, hasTapAction: true),
      );
      await tap(plus);
      expect(
        node('phone-new-folder'),
        isSemantics(
          label: 'New notebook',
          isButton: true,
          hasEnabledState: true,
          isEnabled: false,
          hasTapAction: false,
        ),
      );
      final drawing = node('phone-new-drawing');
      expect(
        drawing,
        isSemantics(
          label: 'New drawing',
          isButton: true,
          isEnabled: true,
          hasTapAction: true,
        ),
      );
      await tap(drawing);
      expect(made, ['drawing']);
      expect(find.byKey(const ValueKey('phone-new-drawing')), findsNothing);

      await tap(node('phone-new'));
      final close = node('phone-new-close');
      expect(
        close,
        isSemantics(label: 'Close', isButton: true, hasTapAction: true),
      );
      await tap(close);
      expect(find.byKey(const ValueKey('phone-new-close')), findsNothing);
      expect(made, ['drawing']);
      semantics.dispose();
    });
  }

  testWidgets('every tab and the + are at least 44 pt each way, on an SE at '
      '3.1× text', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await pumpBar(tester, scale: 3.1, size: const Size(375, 667));
    expect(tester.takeException(), isNull);
    for (final key in ['bar-notes', 'bar-tasks', 'bar-calendar', 'phone-new']) {
      final size = tester.getSize(find.byKey(ValueKey(key)));
      expect(size.width, greaterThanOrEqualTo(44), reason: key);
      expect(size.height, greaterThanOrEqualTo(44), reason: key);
    }
  });

  group("Notes' dot", () {
    final dot = find.byKey(const ValueKey('bar-notes-dot'));

    for (final tab in PhoneTab.values) {
      testWidgets('with ${tab.name} open, a 6 pt red dot sits on the '
          "Notes icon's top right while something waits in Shared", (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        await pumpBar(
          tester,
          scale: 1,
          size: const Size(393, 852),
          tab: tab,
          notesDot: true,
        );
        expect(dot, findsOneWidget);
        expect(tester.getSize(dot), const Size.square(6));
        expect(
          (tester.widget<Container>(dot).decoration! as BoxDecoration).color,
          waitingMarker,
        );
        final icon = tester.getRect(
          find.descendant(
            of: find.byKey(const ValueKey('bar-notes')),
            matching: findKapyIcon(KapyIcons.noteOutlined),
          ),
        );
        final mark = tester.getRect(dot);
        expect(mark.center.dx, greaterThan(icon.center.dx));
        expect(mark.center.dy, lessThan(icon.center.dy));
        expect(find.bySemanticsLabel('Notes, new in Shared'), findsOneWidget);
        semantics.dispose();
      });
    }

    testWidgets('nothing waiting, there is no dot and Notes reads its name '
        'alone', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpBar(tester, scale: 1, size: const Size(393, 852));
      expect(dot, findsNothing);
      expect(find.bySemanticsLabel('Notes'), findsOneWidget);
      semantics.dispose();
    });
  });

  group('Scrolling', () {
    Widget page() => Column(
      children: [
        SizedBox(
          height: 80,
          child: ListView(
            key: const ValueKey('sideways'),
            scrollDirection: Axis.horizontal,
            children: [
              for (var i = 0; i < 20; i++)
                const SizedBox(width: 120, child: Text('Pinned')),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            key: const ValueKey('list'),
            children: [
              for (var i = 0; i < 60; i++)
                SizedBox(height: 80, child: Text('Note $i')),
            ],
          ),
        ),
      ],
    );
    final list = find.byKey(const ValueKey('list'));

    Future<void> scroll(WidgetTester tester, double by, {Finder? on}) async {
      await tester.drag(on ?? list, Offset(0, by));
      await tester.pumpAndSettle();
    }

    for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
      testWidgets('on ${platform.name} down shrinks the bar to the open tab '
          'and a smaller +, and up brings it back', (tester) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        await pumpBar(
          tester,
          scale: 1,
          size: const Size(393, 852),
          tab: PhoneTab.tasks,
          child: page(),
        );
        expect(shrunkFinder, findsNothing);

        await scroll(tester, -300);
        expect(
          tester.getRect(barFinder),
          const Rect.fromLTWH(16, 852 - 26 - 48, 64, 48),
        );
        expect(
          tester.getRect(plusFinder),
          const Rect.fromLTWH(393 - 16 - 48, 852 - 26 - 48, 48, 48),
        );
        expect(find.byKey(const ValueKey('bar-tasks')), findsNothing);
        expect(tester.getSize(shrunkFinder), const Size(64, 48));
        expect(
          find.descendant(
            of: shrunkFinder,
            matching: findKapyIcon(KapyIcons.checklistRounded),
          ),
          findsOneWidget,
          reason: 'the open tab, Tasks',
        );

        await scroll(tester, 120);
        expect(shrunkFinder, findsNothing);
        expect(
          tester.getRect(barFinder),
          const Rect.fromLTWH(16, 852 - 22 - 62, 280, 62),
        );
        expect(tester.getSize(plusFinder), const Size.square(62));
      });

      testWidgets('on ${platform.name} down slides the ask bar between the '
          'open tab and the + into one row, and up lifts it back', (
        tester,
      ) async {
        AppPlatform.debugTargetPlatformOverride = platform;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        await pumpBar(
          tester,
          scale: 1,
          size: const Size(393, 852),
          ask: const SizedBox.expand(key: ValueKey('ask')),
          child: page(),
        );
        final ask = find.byKey(const ValueKey('ask'));
        expect(
          tester.getRect(ask),
          const Rect.fromLTWH(16, 852 - 22 - 62 - 10 - 48, 361, 48),
        );
        await scroll(tester, -300);
        expect(
          tester.getRect(ask),
          const Rect.fromLTWH(
            16 + 64 + 8,
            852 - 26 - 48,
            393 - 16 - 48 - 8 - (16 + 64 + 8),
            48,
          ),
        );
        await scroll(tester, 120);
        expect(
          tester.getRect(ask),
          const Rect.fromLTWH(16, 852 - 22 - 62 - 10 - 48, 361, 48),
        );
      });
    }

    testWidgets('a tap on the shrunk bar brings every tab back without '
        'leaving the open one, and a screen reader can press it', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final chosen = <PhoneTab>[];
      await pumpBar(
        tester,
        scale: 1,
        size: const Size(393, 852),
        onSelected: chosen.add,
        child: page(),
      );
      await scroll(tester, -300);
      final semantics = tester.ensureSemantics();
      expect(
        tester.getSemantics(shrunkFinder),
        isSemantics(label: 'Show tabs', isButton: true, hasTapAction: true),
      );
      semantics.dispose();

      await tester.tap(shrunkFinder);
      await tester.pumpAndSettle();
      expect(shrunkFinder, findsNothing);
      expect(tester.getSize(barFinder), const Size(280, 62));
      expect(chosen, isEmpty);
    });

    testWidgets('the shrunk bar keeps the + working as it was', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      var tapped = 0;
      await pumpBar(
        tester,
        scale: 1,
        size: const Size(393, 852),
        onTapPlus: () => tapped++,
        child: page(),
      );
      await scroll(tester, -300);
      await tester.tap(plusFinder);
      await tester.pumpAndSettle();
      expect(tapped, 1);
      expect(shrunkFinder, findsOneWidget);
    });

    testWidgets('mid-shrink, a press on a fading tab opens no tab, and '
        'brings the bar back as a press on the small bar does', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final chosen = <PhoneTab>[];
      await pumpBar(
        tester,
        scale: 1,
        size: const Size(393, 852),
        onSelected: chosen.add,
        child: page(),
      );
      await tester.drag(list, const Offset(0, -300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byKey(const ValueKey('bar-tasks')), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey('bar-tasks')),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
      expect(chosen, isEmpty);
      expect(shrunkFinder, findsNothing);
      expect(tester.getSize(barFinder), const Size(280, 62));
    });

    testWidgets("a sheet's list scrolled over the page leaves the bar as it "
        'is', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpBar(
        tester,
        scale: 1,
        size: const Size(393, 852),
        child: Navigator(
          onGenerateRoute: (_) =>
              MaterialPageRoute<void>(builder: (_) => page()),
        ),
      );
      unawaited(
        showModalBottomSheet<void>(
          context: tester.element(list),
          builder: (_) => ListView(
            key: const ValueKey('sheet-list'),
            children: [
              for (var i = 0; i < 40; i++)
                SizedBox(height: 60, child: Text('Choice $i')),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const ValueKey('sheet-list')),
        const Offset(0, -200),
      );
      await tester.pumpAndSettle();
      Navigator.of(tester.element(list)).pop();
      await tester.pumpAndSettle();
      expect(shrunkFinder, findsNothing);
      expect(tester.getSize(barFinder), const Size(280, 62));
    });

    testWidgets('a sideways row, such as Pinned, leaves the bar as it is', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpBar(
        tester,
        scale: 1,
        size: const Size(393, 852),
        child: page(),
      );
      await tester.drag(
        find.byKey(const ValueKey('sideways')),
        const Offset(-300, 0),
      );
      await tester.pumpAndSettle();
      expect(shrunkFinder, findsNothing);
      expect(tester.getSize(barFinder), const Size(280, 62));
    });

    testWidgets('a new tab opens on the full bar', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      final reduce = SystemTransparency();
      addTearDown(reduce.dispose);
      Widget bar(PhoneTab tab) => SystemTransparencyScope(
        notifier: reduce,
        child: MaterialApp(
          theme: KapyTheme.dark(),
          home: PhoneSpaces(
            tab: tab,
            onSelected: (_) {},
            createActions: const [],
            onCreateAction: (_) {},
            page: (_, _) => page(),
          ),
        ),
      );
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(bar(PhoneTab.notes));
      await scroll(tester, -300);
      expect(shrunkFinder, findsOneWidget);

      await tester.pumpWidget(bar(PhoneTab.calendar));
      await tester.pumpAndSettle();
      expect(shrunkFinder, findsNothing);
      expect(tester.getSize(barFinder), const Size(280, 62));
    });

    testWidgets('with a screen reader on, the bar stays full, every tab '
        'where it is', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(accessibleNavigation: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await pumpBar(
        tester,
        scale: 1,
        size: const Size(393, 852),
        child: page(),
      );
      await scroll(tester, -300);
      expect(shrunkFinder, findsNothing);
      expect(tester.getSize(barFinder), const Size(280, 62));
    });

    testWidgets('with Reduce Motion on, the bar shrinks and grows at once', (
      tester,
    ) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await pumpBar(
        tester,
        scale: 1,
        size: const Size(393, 852),
        child: page(),
      );
      await tester.drag(list, const Offset(0, -300));
      await tester.pump();
      expect(tester.getSize(barFinder), const Size(64, 48));
      await tester.drag(list, const Offset(0, 120));
      await tester.pump();
      expect(tester.getSize(barFinder), const Size(280, 62));
    });
  });
}
