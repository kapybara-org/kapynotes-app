import 'dart:async';

import 'package:flutter/semantics.dart' show SemanticsNode;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/context_menu.dart' show KapyMenuAction;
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
    bool showKapyAi = true,
    bool notesDot = false,
    VoidCallback? onTapPlus,
    String plusLabel = 'New',
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: PhoneSpaces(
          tab: tab,
          onSelected: onSelected ?? (_) {},
          showTasks: showTasks,
          showKapyAi: showKapyAi,
          notesDot: notesDot,
          onTapPlus: onTapPlus,
          plusLabel: plusLabel,
          createActions: createActions,
          onCreateAction: onCreateAction ?? (_) {},
          child: const SizedBox.expand(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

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
        for (final label in ['Notes', 'Tasks', 'Kapy AI']) {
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
                  child: const SizedBox.expand(),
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

  testWidgets("iOS's bar is a quiet opaque pill with an 8% edge, and the open "
      'tab is the control fill', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await pumpBar(tester, scale: 1, size: const Size(393, 852));
    final palette = KapyTheme.darkPalette;
    BoxDecoration decorationOf(Finder finder) =>
        tester.widget<Container>(finder).decoration! as BoxDecoration;

    final bar = decorationOf(find.byKey(const ValueKey('phone-bar')));
    expect(bar.color, palette.cardBackground);
    expect(bar.color!.a, 1);
    expect(bar.border, isNull);
    Color? tab(String name) => decorationOf(
      find
          .descendant(
            of: find.byKey(ValueKey('bar-$name')),
            matching: find.byType(Container),
          )
          .first,
    ).color;
    expect(tab('notes'), palette.controlBackground);
    expect(tab('tasks'), isNull);
    expect(tab('kapyAi'), isNull);
    expect(find.byType(BackdropFilter), findsNothing);
  });

  testWidgets("iOS's bar is 58 high, its tabs 48 high with radius 24", (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await pumpBar(tester, scale: 1, size: const Size(393, 852));
    final bar = find.byKey(const ValueKey('phone-bar'));
    expect(tester.getSize(bar).height, 58);
    expect(
      (tester.widget<Container>(bar).decoration! as BoxDecoration).borderRadius,
      BorderRadius.circular(29),
    );
    for (final name in ['notes', 'tasks', 'kapyAi']) {
      final tab = find
          .descendant(
            of: find.byKey(ValueKey('bar-$name')),
            matching: find.byType(Container),
          )
          .first;
      expect(tester.getSize(tab).height, 48, reason: name);
      expect(
        (tester.widget<Container>(tab).decoration! as BoxDecoration)
            .borderRadius,
        BorderRadius.circular(24),
        reason: name,
      );
    }
  });

  testWidgets("at 393 the bar is the board's 280 from 20, four 67.5 tabs, "
      'and labels at 11.5 / 14 with +0.1', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await pumpBar(tester, scale: 1, size: const Size(393, 852));
    expect(
      tester.getRect(find.byKey(const ValueKey('phone-bar'))),
      const Rect.fromLTWH(20, 852 - 30 - 58, 280, 58),
    );
    for (final (name, label) in [
      ('notes', 'Notes'),
      ('tasks', 'Tasks'),
      ('calendar', 'Calendar'),
      ('kapyAi', 'Kapy AI'),
    ]) {
      final tab = find
          .descendant(
            of: find.byKey(ValueKey('bar-$name')),
            matching: find.byType(Container),
          )
          .first;
      expect(tester.getSize(tab), const Size(67.5, 48), reason: name);
      final style = tester.widget<Text>(find.text(label)).style!;
      expect(style.fontSize, 11.5, reason: name);
      expect(style.height, 14 / 11.5, reason: name);
      expect(style.letterSpacing, 0.1, reason: name);
    }
    expect(
      tester.getRect(find.byKey(const ValueKey('phone-new'))).left,
      20 + 280 + 15,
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
        expect(bar.left, 20);
        expect(plus.right, 466 - 84 - 12);
      } else {
        expect(bar.left, 84 + 12);
        expect(plus.right, 466 - 20);
      }
      expect(plus.left - bar.right, 15);
      expect(plus.size, const Size(58, 58));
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

    testWidgets("is M01's pill with the + on its own beside it, and not "
        "Material's bar and button", (tester) async {
      await pumpBar(tester, scale: 1, size: const Size(412, 915));
      expect(find.byType(NavigationBar), findsNothing);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(tester.getSize(bar).height, 58);
      expect(
        (tester.widget<Container>(bar).decoration! as BoxDecoration)
            .borderRadius,
        BorderRadius.circular(29),
      );
      expect(tester.getSize(plus), const Size.square(58));
      expect(
        tester
            .widget<Material>(
              find.descendant(of: plus, matching: find.byType(Material)).first,
            )
            .color,
        KapyTheme.darkPalette.accentFill,
      );
      expect(tester.getRect(plus).left - tester.getRect(bar).right, 15);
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
        (PhoneTab.kapyAi, 'Kapy AI'),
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
      ('no', 0.0, 30.0),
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
      expect(icon('notes', KapyIcons.noteOutlined).size, 22);
      expect(
        icon('tasks', KapyIcons.checklistRounded).color,
        palette.textSecondary,
      );
      expect(
        icon('kapyAi', KapyIcons.sparklesOutlined).color,
        palette.textSecondary,
      );
    });

    testWidgets('on ${platform.name} the bar is Notes, Tasks, Calendar and '
        'Kapy AI, each tab handing back its own, with + on its own', (
      tester,
    ) async {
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
      expect(
        tester.getCenter(tabs[2]).dx,
        lessThan(tester.getCenter(tabs[3]).dx),
      );
      expect(PhoneTab.values, [
        PhoneTab.notes,
        PhoneTab.tasks,
        PhoneTab.calendar,
        PhoneTab.kapyAi,
      ]);
      for (final tab in tabs) {
        expect(find.descendant(of: bar, matching: tab), findsOneWidget);
      }
      for (final gone in ['folders', 'drawings', 'settings']) {
        expect(find.byKey(ValueKey('bar-$gone')), findsNothing, reason: gone);
      }
      expect(find.descendant(of: bar, matching: plus), findsNothing);
      expect(tester.getRect(plus).left - tester.getRect(bar).right, 15);
      expect(tester.getRect(plus).right, 393 - 20);
      expect(tester.getRect(bar).left, 20);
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
      expect(tester.getSize(plus), const Size.square(58));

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

    testWidgets('on ${platform.name} a build without Kapy AI leaves its tab '
        'out', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpBar(
        tester,
        scale: 1,
        size: const Size(393, 852),
        showKapyAi: false,
      );
      expect(find.byKey(const ValueKey('bar-notes')), findsOneWidget);
      expect(find.byKey(const ValueKey('bar-tasks')), findsOneWidget);
      expect(find.byKey(const ValueKey('bar-kapyAi')), findsNothing);
      expect(find.text('Kapy AI'), findsNothing);
      expect(barOrder(tester), ['notes', 'tasks', 'calendar']);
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
      expect(find.byKey(const ValueKey('bar-kapyAi')), findsOneWidget);
      expect(barOrder(tester), ['notes', 'calendar', 'kapyAi']);
    });

    testWidgets('on ${platform.name} with neither Tasks nor Kapy AI, Calendar '
        'still stands beside Notes', (tester) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      await pumpBar(
        tester,
        scale: 1,
        size: const Size(393, 852),
        showTasks: false,
        showKapyAi: false,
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
            label: 'New folder',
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
          label: 'New folder',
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
    for (final key in [
      'bar-notes',
      'bar-tasks',
      'bar-calendar',
      'bar-kapyAi',
      'phone-new',
    ]) {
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
}
