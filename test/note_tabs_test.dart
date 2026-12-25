import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/semantics.dart'
    show CustomSemanticsAction, SemanticsAction;
import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/editor_panes.dart'
    show NoteDragData, NoteDragFeedback;
import 'package:kapy_notes/ui/focus_ring.dart';
import 'package:kapy_notes/ui/chrome_capsule.dart';
import 'package:kapy_notes/ui/note_tabs.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  List<NoteTab> tabsOf(List<String> titles) => [
    for (final (index, title) in titles.indexed)
      NoteTab(id: 't$index', title: title, icon: KapyIcons.noteOutlined),
  ];

  Future<void> pumpRow(
    WidgetTester tester,
    List<NoteTab> tabs, {
    double width = 1000,
    String? activeId = 't0',
    VoidCallback? onNew,
    bool Function(String id, int to)? onMove,
    ValueChanged<String>? onSelect,
    bool ring = false,
    Brightness brightness = Brightness.dark,
  }) async {
    tester.view.physicalSize = Size(width, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: brightness == Brightness.dark
            ? KapyTheme.dark()
            : KapyTheme.light(),
        builder: ring ? (context, child) => FocusRing(child: child!) : null,
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              child: NoteTabRow(
                tabs: tabs,
                activeId: activeId,
                recentIds: [for (final tab in tabs) tab.id],
                onSelect: onSelect ?? (_) {},
                onClose: (_) {},
                onCloseOthers: (_) {},
                onNew: onNew ?? () {},
                onMove: onMove,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder tab(String id) => find.byKey(ValueKey('note-tab-$id'));
  final plus = find.byKey(const ValueKey('note-tabs-new'));

  testWidgets('each tab\'s icon, title and × sit on the row\'s middle line, '
      'only the open tab sits in a 28 pill in the middle of the 36 capsule, '
      'and the first icon starts 14 in (Liquid Glass M1)', (tester) async {
    await pumpRow(tester, tabsOf(['SnowAnalytics', 'Launch checklist', 'Q4']));
    final row = tester.getRect(find.byType(NoteTabRow));

    for (final id in ['t0', 't1', 't2']) {
      final icon = find.descendant(
        of: tab(id),
        matching: find.byType(KapyIcon),
      );
      final title = find.descendant(of: tab(id), matching: find.byType(Text));
      for (final part in [
        icon.first,
        title,
        find.byKey(ValueKey('close-tab-$id')),
      ]) {
        expect(tester.getCenter(part).dy, row.center.dy, reason: '$id $part');
      }
    }
    expect(
      tester
          .getTopLeft(
            find
                .descendant(of: tab('t0'), matching: find.byType(KapyIcon))
                .first,
          )
          .dx,
      row.left + 14,
    );

    expect(row.height, ChromeCapsule.outer);
    Finder chip(String id) => find.descendant(
      of: tab(id),
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is Container &&
            widget.decoration is BoxDecoration &&
            (widget.decoration! as BoxDecoration).color != null,
      ),
    );
    // The open tab's pill is the glass that travels between tabs.
    final lens = find.byKey(const ValueKey('note-tab-lens'));
    final fill = tester.getRect(lens);
    expect(fill.height, 28);
    expect(fill.center.dy, row.center.dy);
    expect(fill.left, tester.getRect(tab('t0')).left);
    expect(fill.width, tester.getSize(tab('t0')).width);
    final decoration =
        tester.widget<Container>(lens).decoration! as BoxDecoration;
    expect(
      decoration.color,
      KapyTheme.dark().extension<CalcPalette>()!.controlBackground,
    );
    expect(decoration.borderRadius, BorderRadius.circular(14));
    for (final id in ['t0', 't1', 't2']) {
      expect(chip(id), findsNothing);
    }
  });

  testWidgets("a tab holding another day's note names that day after its "
      'title, muted, keeps it whole when the title is cut, and says it', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpRow(tester, [
      const NoteTab(
        id: 't0',
        title: 'Refined Requirements',
        icon: KapyIcons.noteOutlined,
      ),
      const NoteTab(
        id: 't1',
        title: 'SnowSEO Issues and every other thing it has to say',
        icon: KapyIcons.noteOutlined,
        listedUnder: 'Fri 4',
      ),
    ]);

    expect(find.byKey(const ValueKey('tab-day-t0')), findsNothing);
    final day = find.byKey(const ValueKey('tab-day-t1'));
    expect(tester.widget<Text>(day).data, ' · Fri 4');
    final palette = tester.element(day).palette;
    expect(tester.widget<Text>(day).style!.color, palette.textTertiary);
    expect(
      tester.getRect(day).right,
      lessThanOrEqualTo(
        tester.getRect(find.byKey(const ValueKey('close-tab-t1'))).left,
      ),
      reason: 'the day is never cut with a long title',
    );
    expect(
      tester.getSemantics(tab('t1')),
      isSemantics(
        label: 'SnowSEO Issues and every other thing it has to say, Fri 4',
      ),
    );
    semantics.dispose();
  });

  // KAP-859: "· Pinned" never takes a tab's room. Short of room, it is a
  // small pin after the title, before any tab folds away; a day stays words.
  testWidgets('short of room, "· Pinned" is a pin after the title', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    const tabs = [
      NoteTab(
        id: 't0',
        title: 'Groceries',
        icon: KapyIcons.noteOutlined,
        listedUnder: NoteTab.pinnedPlace,
      ),
      NoteTab(
        id: 't1',
        title: 'Q4',
        icon: KapyIcons.noteOutlined,
        listedUnder: 'Fri 4',
      ),
      NoteTab(id: 't2', title: 'Tea', icon: KapyIcons.noteOutlined),
    ];
    final words = find.byKey(const ValueKey('tab-day-t0'));
    final pin = find.byKey(const ValueKey('tab-pinned-t0'));

    await pumpRow(tester, tabs);
    expect(tester.widget<Text>(words).data, ' · Pinned');
    expect(pin, findsNothing);

    await pumpRow(tester, tabs, width: 380);
    expect(words, findsNothing);
    expect(pin, findsOneWidget);
    expect(tester.getSize(pin).width, lessThanOrEqualTo(16));
    final title = find.descendant(
      of: tab('t0'),
      matching: find.text('Groceries'),
    );
    expect(
      tester.getRect(pin).left,
      greaterThanOrEqualTo(tester.getRect(title).right),
    );
    expect(
      tester.getRect(pin).right,
      lessThanOrEqualTo(
        tester.getRect(find.byKey(const ValueKey('close-tab-t0'))).left,
      ),
    );
    expect(find.byTooltip('Pinned'), findsOneWidget);
    expect(
      tester.getSemantics(tab('t0')),
      isSemantics(label: 'Groceries, Pinned'),
    );
    for (final id in ['t0', 't1', 't2']) {
      expect(tab(id), findsOneWidget, reason: 'the pin gives back the room');
    }
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('tab-day-t1'))).data,
      ' · Fri 4',
      reason: 'a day has no pin to stand for it',
    );
    semantics.dispose();
  });

  testWidgets('tabs are 2 apart, each × is a target of 24 or more, and a '
      'long title stops at the widest a title gets, with all of it on '
      'hover (KAP-433)', (tester) async {
    const long =
        'A very long note title that goes on well past where any tab stops';
    await pumpRow(tester, tabsOf(['Short', long, 'Another note']));

    for (final (left, right) in [('t0', 't1'), ('t1', 't2')]) {
      expect(
        tester.getTopLeft(tab(right)).dx - tester.getTopRight(tab(left)).dx,
        2,
      );
    }
    for (final id in ['t0', 't1', 't2']) {
      final close = tester.getSize(find.byKey(ValueKey('close-tab-$id')));
      expect(close.width, greaterThanOrEqualTo(24));
      expect(close.height, greaterThanOrEqualTo(24));
    }
    final cut = find.descendant(of: tab('t1'), matching: find.text(long));
    expect(tester.getSize(cut).width, NoteTabRow.maxLabelWidth);
    expect(tester.widget<Text>(cut).overflow, TextOverflow.ellipsis);
    expect(find.byTooltip(long), findsOneWidget);
  });

  for (final count in [1, 3, 14]) {
    testWidgets('with $count ${count == 1 ? 'tab' : 'tabs'}, + comes 5 '
        'after the last tab or "+N", on the middle line, a 32 by 28 target, '
        'and always in the capsule (KAP-433)', (tester) async {
      await pumpRow(
        tester,
        tabsOf([for (var i = 0; i < count; i++) 'Note number $i']),
        width: 720,
      );
      final row = tester.getRect(find.byType(NoteTabRow));
      final more = find.byKey(const ValueKey('note-tabs-more'));
      expect(more, count == 14 ? findsOneWidget : findsNothing);
      final shown = [
        for (var i = 0; i < count; i++)
          if (tab('t$i').evaluate().isNotEmpty) tab('t$i'),
      ];
      final last = count == 14 ? more : shown.last;

      expect(plus, findsOneWidget);
      final at = tester.getRect(plus);
      expect(at.size, const Size(32, 28));
      expect(at.left - tester.getTopRight(last).dx, 5);
      expect(at.center.dy, row.center.dy);
      expect(at.right, lessThanOrEqualTo(row.right - 4));
    });
  }

  testWidgets('+ is a button a screen reader names and taps, not a tab, with '
      'a plain tooltip, and a click or Enter makes a new tab (KAP-433)', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var made = 0;
    await pumpRow(tester, tabsOf(['First', 'Second']), onNew: () => made++);

    final node = tester.getSemantics(plus);
    expect(
      node,
      isSemantics(
        label: 'New note in a new tab',
        isButton: true,
        hasTapAction: true,
        isSelected: false,
      ),
    );
    expect(find.byTooltip('New note in a new tab'), findsOneWidget);

    await tester.tap(plus);
    expect(made, 1);
    tester.semantics.tap(
      find.semantics.byPredicate((candidate) => candidate.id == node.id),
    );
    expect(made, 2);
    Focus.of(
      tester.element(
        find.descendant(of: plus, matching: find.byType(KapyIcon)),
      ),
    ).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(made, 3);
    semantics.dispose();
  });

  group('short of room (KAP-972)', () {
    const long = 'Quarterly planning with the whole design team';
    final three = ['Groceries', 'Reading list'];

    testWidgets('the open tab keeps its × and "Launch…" of its name, and '
        'the others go into "+N"', (tester) async {
      await pumpRow(tester, tabsOf([long, ...three]), width: 200);
      expect(tab('t0'), findsOneWidget);
      expect(find.byKey(const ValueKey('close-tab-t0')), findsOneWidget);
      final name = find.descendant(of: tab('t0'), matching: find.text(long));
      expect(
        tester.getSize(name).width,
        greaterThanOrEqualTo(NoteTabRow.minLabelWidth),
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('note-tabs-more')),
          matching: find.text('+2'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('short even of that, the row folds to the open note\'s '
        'name and the count, as a scrolled one does', (tester) async {
      await pumpRow(tester, tabsOf([long, ...three]), width: 160);
      expect(find.byKey(const ValueKey('note-tabs-folded')), findsOneWidget);
      expect(tab('t0'), findsNothing);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('note-tabs-folded')),
          matching: find.text(long),
        ),
        findsOneWidget,
      );
    });
  });

  testWidgets('without onNew there is no +', (tester) async {
    tester.view.physicalSize = const Size(600, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tabs = tabsOf(['First', 'Second']);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: NoteTabRow(
            tabs: tabs,
            activeId: 't0',
            recentIds: const ['t0', 't1'],
            onSelect: (_) {},
            onClose: (_) {},
            onCloseOthers: (_) {},
          ),
        ),
      ),
    );
    expect(plus, findsNothing);
  });

  for (final brightness in [Brightness.dark, Brightness.light]) {
    testWidgets('tab row, ${brightness.name}', (tester) async {
      await pumpRow(
        tester,
        [
          ...tabsOf([
            'SnowAnalytics',
            'Launch checklist',
            'A very long note title that goes on well past where a tab stops',
          ]),
          const NoteTab(
            id: 'pinned',
            title: 'Groceries',
            icon: KapyIcons.noteOutlined,
            pinned: true,
          ),
        ],
        width: 900,
        brightness: brightness,
      );
      await expectLater(
        find.byType(NoteTabRow),
        matchesGoldenFile('goldens/note_tab_row_${brightness.name}.png'),
      );
    });
  }

  testWidgets(
    'a screen reader opens the folded tabs from "N more" as a click does, '
    'and the tab picked there opens (KAP-365)',
    (tester) async {
      AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
      final semantics = tester.ensureSemantics();
      tester.view.physicalSize = const Size(480, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final tabs = [
        for (var i = 1; i <= 8; i++)
          NoteTab(
            id: 'n$i',
            title: 'Note number $i',
            icon: KapyIcons.noteOutlined,
          ),
      ];
      final picked = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: NoteTabRow(
                tabs: tabs,
                activeId: 'n1',
                recentIds: [for (final tab in tabs) tab.id],
                onSelect: picked.add,
                onClose: (_) {},
                onCloseOthers: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final more = tester.getSemantics(
        find.byKey(const ValueKey('note-tabs-more')),
      );
      expect(more, isSemantics(isButton: true, hasTapAction: true));
      final count = RegExp(r'^(\d+) more tabs?$').firstMatch(more.label);
      expect(count, isNotNull, reason: more.label);
      tester.semantics.tap(
        find.semantics.byPredicate((node) => node.id == more.id),
      );
      await tester.pumpAndSettle();
      final folded = [
        for (final tab in tabs)
          if (find.byKey(ValueKey('more-tab-${tab.id}')).evaluate().isNotEmpty)
            tab.id,
      ];
      expect(folded, hasLength(int.parse(count!.group(1)!)));
      expect(folded, isNot(contains('n1')));

      await tester.tap(find.byKey(ValueKey('more-tab-${folded.last}')));
      await tester.pumpAndSettle();
      expect(picked, [folded.last]);
      semantics.dispose();
    },
    variant: TargetPlatformVariant(const {
      TargetPlatform.macOS,
      TargetPlatform.windows,
      TargetPlatform.linux,
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
  );

  group('moving a tab', () {
    final mark = find.byKey(const ValueKey('tab-drop-mark'));
    Finder titleOf(String id) =>
        find.descendant(of: tab(id), matching: find.byType(Text)).first;
    final more = find.byKey(const ValueKey('note-tabs-more'));

    Future<TestGesture> grab(WidgetTester tester, String id) async {
      final gesture = await tester.startGesture(
        tester.getCenter(tab(id)),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveBy(const Offset(4, 0));
      await tester.pump();
      return gesture;
    }

    Future<void> dragTo(
      WidgetTester tester,
      TestGesture gesture,
      double x,
    ) async {
      await gesture.moveTo(
        Offset(x, tester.getCenter(find.byType(NoteTabRow)).dy),
      );
      await tester.pump();
    }

    const pinRow = [
      NoteTab(
        id: 'p1',
        title: 'Pinned one',
        icon: KapyIcons.noteOutlined,
        pinned: true,
      ),
      NoteTab(
        id: 'p2',
        title: 'Pinned two',
        icon: KapyIcons.noteOutlined,
        pinned: true,
      ),
      NoteTab(
        id: 'a',
        title: 'Alpha',
        icon: KapyIcons.noteOutlined,
        pinned: false,
      ),
      NoteTab(
        id: 'b',
        title: 'Bravo',
        icon: KapyIcons.noteOutlined,
        pinned: false,
      ),
      NoteTab(
        id: 'c',
        title: 'Charlie',
        icon: KapyIcons.noteOutlined,
        pinned: false,
      ),
    ];

    testWidgets('a tab dragged along the row shows a mark between the tabs it '
        'would land, and lands there when let go', (tester) async {
      final moves = <(String, int)>[];
      await pumpRow(
        tester,
        tabsOf(['One', 'Two', 'Three', 'Four']),
        onMove: (id, to) {
          moves.add((id, to));
          return true;
        },
      );
      expect(mark, findsNothing);

      final gesture = await grab(tester, 't0');
      expect(mark, findsNothing, reason: 'still in its own place');
      await dragTo(tester, gesture, tester.getCenter(tab('t1')).dx - 6);
      expect(mark, findsNothing, reason: 'short of its neighbour');
      await dragTo(tester, gesture, tester.getCenter(tab('t2')).dx + 6);
      expect(mark, findsOneWidget);
      final gap =
          (tester.getTopRight(tab('t2')).dx + tester.getTopLeft(tab('t3')).dx) /
          2;
      expect(tester.getCenter(mark).dx, closeTo(gap, 0.01));
      expect(tester.getSize(mark).width, 2);

      await gesture.up();
      await tester.pumpAndSettle();
      expect(mark, findsNothing);
      expect(moves, [('t0', 2)]);
    });

    testWidgets('dragged past either end it lands first or last, and let go '
        'where it was it moves nothing', (tester) async {
      final moves = <(String, int)>[];
      await pumpRow(
        tester,
        tabsOf(['One', 'Two', 'Three']),
        onMove: (id, to) {
          moves.add((id, to));
          return true;
        },
      );

      var gesture = await grab(tester, 't1');
      await dragTo(tester, gesture, 0);
      expect(
        tester.getCenter(mark).dx,
        closeTo(tester.getTopLeft(tab('t0')).dx - 1, 0.01),
      );
      await gesture.up();
      await tester.pumpAndSettle();

      gesture = await grab(tester, 't1');
      await dragTo(tester, gesture, 990);
      expect(
        tester.getCenter(mark).dx,
        closeTo(tester.getTopRight(tab('t2')).dx + 2.5, 0.01),
      );
      await gesture.up();
      await tester.pumpAndSettle();

      gesture = await grab(tester, 't1');
      await dragTo(tester, gesture, tester.getCenter(tab('t1')).dx + 3);
      expect(mark, findsNothing);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(moves, [('t1', 0), ('t1', 2)]);
    });

    // Each state of a drag, and a focused tab, as a person meets them: the
    // tab held left faint where it was, a copy under the pointer, and the
    // mark in the gap where it would land.
    Future<void> shoot(
      WidgetTester tester,
      Brightness brightness,
      String name, {
      required List<NoteTab> tabs,
      required String hold,
      required double Function(WidgetTester) to,
      double width = 700,
      String? active,
    }) async {
      await pumpRow(
        tester,
        tabs,
        width: width,
        activeId: active ?? tabs.first.id,
        brightness: brightness,
        onMove: (_, _) => true,
      );
      final gesture = await grab(tester, hold);
      await dragTo(tester, gesture, to(tester));
      expect(mark, findsOneWidget);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile(
          'goldens/note_tab_row_${name}_${brightness.name}.png',
        ),
      );
      await gesture.up();
      await tester.pumpAndSettle();
    }

    for (final brightness in [Brightness.dark, Brightness.light]) {
      testWidgets(
        'tab row, ${brightness.name}, a tab held between two others',
        (tester) async {
          await shoot(
            tester,
            brightness,
            'dragging',
            tabs: tabsOf([
              'SnowAnalytics',
              'Launch checklist',
              'Q4',
              'Standup',
            ]),
            hold: 't0',
            to: (tester) => tester.getCenter(tab('t1')).dx + 30,
          );
        },
      );

      testWidgets(
        'tab row, ${brightness.name}, a tab dragged across the pinned line',
        (tester) async {
          await shoot(
            tester,
            brightness,
            'dragging_pinned',
            tabs: const [
              NoteTab(
                id: 'gym',
                title: 'Gym plan',
                icon: KapyIcons.noteOutlined,
                pinned: true,
              ),
              NoteTab(
                id: 'standup',
                title: 'Standup notes',
                icon: KapyIcons.noteOutlined,
                pinned: false,
              ),
              NoteTab(
                id: 'books',
                title: 'Book ideas',
                icon: KapyIcons.noteOutlined,
                pinned: false,
              ),
              NoteTab(
                id: 'call',
                title: 'Call with Arjun',
                icon: KapyIcons.noteOutlined,
                pinned: false,
              ),
            ],
            active: 'standup',
            hold: 'books',
            to: (tester) => tester.getTopLeft(tab('gym')).dx + 4,
          );
        },
      );

      testWidgets(
        'tab row, ${brightness.name}, a tab dragged to the end beside '
        '"N more"',
        (tester) async {
          await shoot(
            tester,
            brightness,
            'dragging_more',
            tabs: tabsOf([
              for (final title in [
                'SnowAnalytics',
                'Launch checklist',
                'Q4 plan',
                'Standup notes',
                'Book ideas',
                'Call with Arjun',
                'Gym plan',
                'Groceries',
              ])
                title,
            ]),
            width: 640,
            hold: 't0',
            to: (tester) => tester.getTopLeft(more).dx,
          );
        },
      );

      testWidgets('tab row, ${brightness.name}, a tab with keyboard focus', (
        tester,
      ) async {
        AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
        await pumpRow(
          tester,
          tabsOf(['SnowAnalytics', 'Launch checklist', 'Q4']),
          width: 700,
          brightness: brightness,
          ring: true,
          onMove: (_, _) => true,
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile(
            'goldens/note_tab_row_focused_${brightness.name}.png',
          ),
        );
      });
    }

    testWidgets('while a tab is held no other tab lights up under the pointer, '
        'so the mark alone says where it lands', (tester) async {
      await pumpRow(
        tester,
        tabsOf(['One', 'Two', 'Three', 'Four']),
        onMove: (_, _) => true,
      );
      Color? titleColor(String id) => tester
          .widget<Text>(
            find.descendant(of: tab(id), matching: find.byType(Text)),
          )
          .style
          ?.color;
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(tab('t2')));
      await tester.pump();
      final lit = titleColor('t2');
      expect(lit, isNot(titleColor('t3')), reason: 'hover lights a tab');
      await mouse.removePointer();

      final gesture = await grab(tester, 't0');
      await dragTo(tester, gesture, tester.getCenter(tab('t2')).dx);
      expect(titleColor('t2'), titleColor('t3'));
      await gesture.up();
      await tester.pumpAndSettle();
    });

    for (final dx in [0.0, 1.5, 3.0, 6.0]) {
      testWidgets('a click that moves the mouse $dx px still picks the tab '
          'and moves nothing', (tester) async {
        final picked = <String>[];
        final moves = <(String, int)>[];
        await pumpRow(
          tester,
          tabsOf(['One', 'Two', 'Three']),
          onSelect: picked.add,
          onMove: (id, to) {
            moves.add((id, to));
            return true;
          },
        );
        final gesture = await tester.startGesture(
          tester.getCenter(tab('t1')),
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveBy(Offset(dx, 0));
        await gesture.up();
        await tester.pumpAndSettle();
        expect(picked, ['t1']);
        expect(moves, isEmpty);
      });
    }

    testWidgets('Escape puts a drag down: the tab stays where it was, nothing '
        'is picked or moved, and the next drag works', (tester) async {
      final moves = <(String, int)>[];
      final picked = <String>[];
      await pumpRow(
        tester,
        tabsOf(['One', 'Two', 'Three', 'Four']),
        onSelect: picked.add,
        onMove: (id, to) {
          moves.add((id, to));
          return true;
        },
      );

      var gesture = await grab(tester, 't0');
      await dragTo(tester, gesture, tester.getCenter(tab('t2')).dx + 6);
      expect(mark, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(mark, findsNothing);
      expect(find.byType(NoteDragFeedback), findsNothing);
      await dragTo(tester, gesture, tester.getCenter(tab('t3')).dx);
      expect(mark, findsNothing, reason: 'the drag is over');
      await gesture.up();
      await tester.pumpAndSettle();
      expect(moves, isEmpty);
      expect(picked, isEmpty);
      expect(tester.takeException(), isNull);

      gesture = await grab(tester, 't0');
      await dragTo(tester, gesture, tester.getCenter(tab('t2')).dx + 6);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(moves, [('t0', 2)]);
    });

    testWidgets('the Escape that puts a drag down goes no further', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1000, 200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      var escapes = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Focus(
              autofocus: true,
              onKeyEvent: (node, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.escape) {
                  escapes++;
                }
                return KeyEventResult.ignored;
              },
              child: NoteTabRow(
                tabs: tabsOf(['One', 'Two', 'Three']),
                activeId: 't0',
                recentIds: const ['t0', 't1', 't2'],
                onSelect: (_) {},
                onClose: (_) {},
                onCloseOthers: (_) {},
                onNew: () {},
                onMove: (_, _) => true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final gesture = await grab(tester, 't0');
      await dragTo(tester, gesture, tester.getCenter(tab('t2')).dx + 6);
      expect(mark, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(mark, findsNothing);
      expect(escapes, 0);
      await gesture.up();
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(escapes, 1, reason: 'Escape after the drag is the page\'s again');
    });

    testWidgets('a drag carries on when the page builds its tabs anew', (
      tester,
    ) async {
      final moves = <(String, int)>[];
      bool onMove(String id, int to) {
        moves.add((id, to));
        return true;
      }

      await pumpRow(tester, tabsOf(['One', 'Two', 'Three']), onMove: onMove);
      final gesture = await grab(tester, 't0');
      await pumpRow(tester, tabsOf(['One', 'Two', 'Three']), onMove: onMove);
      await dragTo(tester, gesture, tester.getCenter(tab('t2')).dx + 6);
      expect(mark, findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(moves, [('t0', 2)]);
    });

    testWidgets('a tab dragged off the row carries its note, as a note from '
        'the list does, and a tab that holds no one note carries none', (
      tester,
    ) async {
      final dropped = <NoteDragData>[];
      tester.view.physicalSize = const Size(700, 400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Column(
              children: [
                NoteTabRow(
                  tabs: const [
                    NoteTab(
                      id: 'a',
                      title: 'Alpha',
                      icon: KapyIcons.noteOutlined,
                      noteId: 'note-a',
                    ),
                    NoteTab(
                      id: 'b',
                      title: 'Bravo',
                      icon: KapyIcons.noteOutlined,
                    ),
                  ],
                  activeId: 'a',
                  recentIds: const ['a', 'b'],
                  onSelect: (_) {},
                  onClose: (_) {},
                  onCloseOthers: (_) {},
                  onMove: (_, _) => true,
                ),
                Expanded(
                  child: DragTarget<NoteDragData>(
                    onAcceptWithDetails: (details) => dropped.add(details.data),
                    builder: (context, _, _) => const SizedBox.expand(),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      for (final (id, title) in [('a', 'Alpha'), ('b', 'Bravo')]) {
        // Straight down, which a drag along the row would not begin with.
        final gesture = await tester.startGesture(
          tester.getCenter(tab(id)),
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveBy(const Offset(0, 12));
        await tester.pump();
        await gesture.moveTo(const Offset(350, 250));
        await tester.pump();
        expect(
          find.descendant(
            of: find.byType(NoteDragFeedback),
            matching: find.text(title),
          ),
          findsOneWidget,
        );
        expect(mark, findsNothing);
        await gesture.up();
        await tester.pumpAndSettle();
      }
      expect([for (final data in dropped) data.noteId], ['note-a', '']);
      expect([for (final data in dropped) data.title], ['Alpha', 'Bravo']);
    });

    group('off the row', () {
      final dropped = <NoteDragData>[];

      Future<void> pumpBeside(WidgetTester tester) async {
        dropped.clear();
        tester.view.physicalSize = const Size(700, 400);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            theme: KapyTheme.dark(),
            home: Scaffold(
              body: Row(
                children: [
                  SizedBox(
                    width: 200,
                    child: DragTarget<NoteDragData>(
                      onAcceptWithDetails: (details) =>
                          dropped.add(details.data),
                      builder: (context, _, _) => const SizedBox.expand(),
                    ),
                  ),
                  Expanded(
                    child: Column(
                      children: [
                        NoteTabRow(
                          tabs: const [
                            NoteTab(
                              id: 'a',
                              title: 'Alpha',
                              icon: KapyIcons.noteOutlined,
                              noteId: 'note-a',
                              fileable: true,
                            ),
                            NoteTab(
                              id: 'b',
                              title: 'Bravo',
                              icon: KapyIcons.noteOutlined,
                              noteId: 'note-b',
                            ),
                            NoteTab(
                              id: 'c',
                              title: 'Charlie',
                              icon: KapyIcons.folderOutlined,
                              fileable: true,
                            ),
                          ],
                          activeId: 'a',
                          recentIds: const ['a', 'b', 'c'],
                          onSelect: (_) {},
                          onClose: (_) {},
                          onCloseOthers: (_) {},
                          onMove: (_, _) => true,
                        ),
                        const Spacer(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }

      testWidgets('a tab carries its note to be filed only where its note '
          'can be', (tester) async {
        await pumpBeside(tester);
        for (final id in ['a', 'b', 'c']) {
          final gesture = await tester.startGesture(
            tester.getCenter(tab(id)),
            kind: PointerDeviceKind.mouse,
          );
          await gesture.moveBy(const Offset(0, 12));
          await tester.pump();
          await gesture.moveTo(const Offset(100, 200));
          await tester.pump();
          await gesture.up();
          await tester.pumpAndSettle();
        }
        expect(
          [for (final data in dropped) data.fileable],
          [
            ['note-a'],
            <String>[],
            <String>[],
          ],
        );
      });

      testWidgets('the copy of the tab follows the pointer once it has left '
          'the row sideways, level with the row', (tester) async {
        await pumpBeside(tester);
        final gesture = await tester.startGesture(
          tester.getCenter(tab('a')),
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveBy(const Offset(-12, 0));
        await tester.pump();
        expect(find.byType(NoteDragFeedback), findsNothing);
        await gesture.moveTo(Offset(100, tester.getCenter(tab('a')).dy));
        await tester.pump();
        expect(find.byType(NoteDragFeedback), findsOneWidget);
        await gesture.up();
        await tester.pumpAndSettle();
        expect([for (final data in dropped) data.noteId], ['note-a']);
      });

      testWidgets('on touch a long press that then moves starts the drag, '
          'and one that does not move starts none', (tester) async {
        await pumpBeside(tester);
        var hold = await tester.startGesture(tester.getCenter(tab('a')));
        await tester.pump(const Duration(milliseconds: 700));
        expect(find.byType(NoteDragFeedback), findsNothing);
        await hold.up();
        await tester.pumpAndSettle();
        expect(dropped, isEmpty);

        hold = await tester.startGesture(tester.getCenter(tab('a')));
        await tester.pump(const Duration(milliseconds: 700));
        await hold.moveBy(const Offset(0, 40));
        await tester.pump();
        await hold.moveTo(const Offset(100, 200));
        await tester.pump();
        expect(find.byType(NoteDragFeedback), findsOneWidget);
        await hold.up();
        await tester.pumpAndSettle();
        expect(
          [for (final data in dropped) data.fileable],
          [
            ['note-a'],
          ],
        );
      });
    });

    testWidgets('without onMove a tab has nothing to drag', (tester) async {
      await pumpRow(tester, tabsOf(['One', 'Two']));
      expect(
        find.byWidgetPredicate((widget) => widget is Draggable),
        findsNothing,
      );
      await pumpRow(tester, tabsOf(['One', 'Two']), onMove: (_, _) => true);
      expect(
        find.byWidgetPredicate((widget) => widget is Draggable),
        findsNWidgets(2),
      );
    });

    testWidgets('a pinned tab stays among the pinned, and any other among the '
        'rest', (tester) async {
      final moves = <(String, int)>[];
      tester.view.physicalSize = const Size(1000, 200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: NoteTabRow(
                tabs: pinRow,
                activeId: 'p1',
                recentIds: [for (final tab in pinRow) tab.id],
                onSelect: (_) {},
                onClose: (_) {},
                onCloseOthers: (_) {},
                onMove: (id, to) {
                  moves.add((id, to));
                  return true;
                },
              ),
            ),
          ),
        ),
      );

      Future<void> drag(String id, double x) async {
        final gesture = await tester.startGesture(
          tester.getCenter(tab(id)),
          kind: PointerDeviceKind.mouse,
        );
        await gesture.moveBy(const Offset(4, 0));
        await gesture.moveTo(Offset(x, tester.getCenter(tab(id)).dy));
        await tester.pump();
        await gesture.up();
        await tester.pumpAndSettle();
      }

      await drag('p1', 990);
      await drag('c', 0);
      await drag('a', 990);
      await drag('b', 990);
      expect(moves, [('p1', 1), ('c', 2), ('a', 4), ('b', 4)]);
    });

    testWidgets('with tabs folded into "N more", the shown ones move and the '
        'place counts the whole row', (tester) async {
      final moves = <(String, int)>[];
      await pumpRow(
        tester,
        tabsOf([for (var i = 0; i < 14; i++) 'Note number $i']),
        width: 720,
        onMove: (id, to) {
          moves.add((id, to));
          return true;
        },
      );
      expect(more, findsOneWidget);
      final shown = [
        for (var i = 0; i < 14; i++)
          if (tab('t$i').evaluate().isNotEmpty) 't$i',
      ];
      expect(shown.length, lessThan(14));

      final gesture = await grab(tester, shown.first);
      await dragTo(tester, gesture, tester.getTopLeft(more).dx);
      expect(
        tester.getCenter(mark).dx,
        closeTo(tester.getTopRight(tab(shown.last)).dx + 1, 0.01),
        reason: 'the mark stays among the tabs shown',
      );
      await gesture.up();
      await tester.pumpAndSettle();
      expect(moves, [(shown.first, shown.length - 1)]);
      expect(more, findsOneWidget);
    });

    testWidgets(
      'a tab with the keyboard moves a place with Shift and ⌘ on a Mac or Ctrl '
      'elsewhere and an arrow, and no further than its group',
      (tester) async {
        final platform = defaultTargetPlatform;
        AppPlatform.debugTargetPlatformOverride = platform;
        final moves = <(String, int)>[];
        await pumpRow(
          tester,
          tabsOf(['One', 'Two', 'Three']),
          onMove: (id, to) {
            moves.add((id, to));
            return true;
          },
        );
        final modifier = platform == TargetPlatform.macOS
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft;
        Future<void> press(LogicalKeyboardKey arrow) async {
          await tester.sendKeyDownEvent(modifier);
          await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
          await tester.sendKeyEvent(arrow);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
          await tester.sendKeyUpEvent(modifier);
          await tester.pump();
        }

        Focus.of(tester.element(titleOf('t1'))).requestFocus();
        await tester.pump();
        await press(LogicalKeyboardKey.arrowRight);
        await press(LogicalKeyboardKey.arrowLeft);
        expect(moves, [('t1', 2), ('t1', 0)]);

        Focus.of(tester.element(titleOf('t0'))).requestFocus();
        await tester.pump();
        await press(LogicalKeyboardKey.arrowLeft);
        expect(moves, hasLength(2), reason: 'the first has nowhere left');

        Focus.of(
          tester.element(
            find.descendant(of: plus, matching: find.byType(KapyIcon)),
          ),
        ).requestFocus();
        await tester.pump();
        await press(LogicalKeyboardKey.arrowRight);
        expect(moves, hasLength(2), reason: 'only a focused tab moves');
      },
      variant: TargetPlatformVariant(const {
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      }),
    );

    testWidgets('a keyboard move is announced, and a move that is refused '
        'says nothing about moving', (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
      var accept = true;
      await pumpRow(
        tester,
        tabsOf(['One', 'Two', 'Three']),
        onMove: (_, _) => accept,
      );
      Future<void> moveRight() async {
        Focus.of(tester.element(titleOf('t1'))).requestFocus();
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
      }

      await moveRight();
      expect(
        tester.takeAnnouncements(),
        contains(isAccessibilityAnnouncement('Moved to 3 of 3')),
      );

      accept = false;
      await moveRight();
      expect(tester.takeAnnouncements(), isEmpty);
    });

    testWidgets('a screen reader moves a tab with Move tab left and Move tab '
        'right, offered only where the tab can go that way', (tester) async {
      final semantics = tester.ensureSemantics();
      final moves = <(String, int)>[];
      await pumpRow(
        tester,
        tabsOf(['One', 'Two', 'Three']),
        onMove: (id, to) {
          moves.add((id, to));
          return true;
        },
      );
      Map<String, int> actions(String id) => {
        for (final action
            in tester
                    .getSemantics(tab(id))
                    .getSemanticsData()
                    .customSemanticsActionIds ??
                const <int>[])
          CustomSemanticsAction.getAction(action)!.label!: action,
      };
      expect(actions('t0').keys, containsAll(['Move tab right']));
      expect(actions('t0').keys, isNot(contains('Move tab left')));
      expect(
        actions('t1').keys,
        containsAll(['Move tab left', 'Move tab right']),
      );
      expect(actions('t2').keys, containsAll(['Move tab left']));
      expect(actions('t2').keys, isNot(contains('Move tab right')));

      final node = tester.getSemantics(tab('t1'));
      node.owner!.performAction(
        node.id,
        SemanticsAction.customAction,
        actions('t1')['Move tab left'],
      );
      await tester.pump();
      expect(moves, [('t1', 0)]);
      semantics.dispose();
    });
  });
}
