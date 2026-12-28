import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kMiddleMouseButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/sync/spaces.dart';
import 'package:kapy_notes/ui/context_menu.dart';
import 'package:kapy_notes/ui/day_strip.dart';
import 'package:kapy_notes/ui/page_pane.dart';
import 'package:kapy_notes/core/window_chrome.dart';
import 'package:kapy_notes/ui/chrome_capsule.dart';
import 'package:kapy_notes/ui/page_toolbar.dart';
import 'package:kapy_notes/ui/unloaded_pictures_status.dart';
import 'package:kapy_notes/ui/empty_state.dart' show showListWords;
import 'package:material_ui/material_ui.dart';

import 'kapy_icon_finder.dart';
import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);
  setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  Widget harness(
    PageToolbar toolbar, {
    double width = 1016,
    Brightness brightness = Brightness.dark,
  }) => MaterialApp(
    theme: brightness == Brightness.dark ? KapyTheme.dark() : KapyTheme.light(),
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: width,
          height: 300,
          child: PagePane(child: Column(children: [toolbar, const Spacer()])),
        ),
      ),
    ),
  );

  const clients = PagePath(
    icon: KapyIcons.noteOutlined,
    root: 'My notes',
    levels: [
      (name: 'Work', folderId: 'work'),
      (name: 'Clients', folderId: 'clients'),
    ],
  );

  PageToolbar toolbar({
    PagePath path = clients,
    bool listVisible = true,
    bool underList = false,
    bool listNoticeWaiting = false,
    int unloadedPictures = 0,
    List<SpaceMember> members = const [],
    List<KapyMenuAction> moreActions = const [],
    void Function(String value, MenuSpot at)? onMore,
    VoidCallback? onShowList,
    VoidCallback? onNew,
    void Function(String folderId, {required bool behind})? onOpenFolder,
    Widget? assistant,
    List<Widget>? actions,
    Widget? date,
  }) => PageToolbar(
    path: path,
    date: date,
    actions: actions,
    listVisible: listVisible,
    underList: underList,
    onShowList: onShowList ?? () {},
    showListShortcut: 'Cmd + \\',
    listNoticeWaiting: listNoticeWaiting,
    create: onNew == null
        ? null
        : (label: 'New note', tooltip: 'New note  Cmd + N', onPressed: onNew),
    onOpenFolder: onOpenFolder ?? (_, {required behind}) {},
    unloadedPictures: unloadedPictures,
    members: members,
    currentUserId: 'me',
    onShare: () {},
    assistant: assistant,
    moreActions: moreActions,
    onMore: onMore ?? (_, _) {},
  );

  final bar = find.byKey(const ValueKey('page-toolbar'));
  final showList = find.byKey(const ValueKey('page-show-list'));
  final newButton = find.byKey(const ValueKey('page-new'));
  final more = find.byKey(const ValueKey('page-more'));
  final path = find.byKey(const ValueKey('page-path'));
  final fold = find.byKey(const ValueKey('page-path-fold'));
  const ai = ValueKey('ai');
  Finder onPath(String text) =>
      find.descendant(of: path, matching: find.text(text));

  const date = ValueKey('date');
  Finder capsuleOf(Finder child) =>
      find.ancestor(of: child, matching: find.byType(ChromeCapsule)).first;

  testWidgets('a notice waiting in the hidden list puts a dot on Show notes', (
    tester,
  ) async {
    final dot = find.byKey(const ValueKey('page-show-list-dot'));
    await tester.pumpWidget(harness(toolbar(listVisible: false)));
    expect(showList, findsOneWidget);
    expect(dot, findsNothing);

    await tester.pumpWidget(
      harness(toolbar(listVisible: false, listNoticeWaiting: true)),
    );
    expect(dot, findsOneWidget);
    expect(tester.getSize(dot), const Size(6, 6));
    final button = tester.getRect(showList);
    final spot = tester.getRect(dot);
    expect(button.contains(spot.center), isTrue);
    expect(spot.center.dx, greaterThan(button.center.dx));
    expect(spot.center.dy, lessThan(button.center.dy));
  });

  testWidgets("on a tablet, where even its last stage doesn't fit, what the "
      "row's right end clips away takes no clicks (on a computer the date "
      'leads the row instead)', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    var taps = 0;
    await tester.pumpWidget(
      harness(
        toolbar(
          assistant: const SizedBox(key: ai, width: 32, height: 28),
          date: GestureDetector(
            key: date,
            behavior: HitTestBehavior.opaque,
            onTap: () => taps++,
            child: const SizedBox(width: 200, height: 28),
          ),
        ),
        width: 280,
      ),
    );
    await tester.pumpAndSettle();
    final shown = tester.getRect(
      find.ancestor(of: more, matching: find.byType(FirstFit)),
    );
    final day = tester.getRect(find.byKey(date));
    expect(day.left, lessThan(shown.left - 20), reason: 'clipped here');
    expect(day.right, greaterThan(shown.left + 20));

    await tester.tapAt(Offset(shown.left - 10, day.center.dy));
    await tester.pumpAndSettle();
    expect(taps, 0);
    await tester.tapAt(Offset(shown.left + 10, day.center.dy));
    await tester.pumpAndSettle();
    expect(taps, 1);
  });

  testWidgets(
    'is a 64 row from the page\'s top, every control on its middle line: the '
    'date 16 in, then 8 later the path, and the capsule of actions with More '
    'last, behind a divider, 16 from the end (Liquid Glass M1; the date '
    'leading, Sanjay 27 Dec)',
    (tester) async {
      await tester.pumpWidget(
        harness(
          toolbar(
            assistant: const SizedBox(key: ai, width: 32, height: 28),
            date: const SizedBox(key: date, width: 120, height: 36),
          ),
        ),
      );

      final rect = tester.getRect(bar);
      final card = tester.getRect(find.byType(PagePane));
      expect(rect.top, card.top);
      expect(rect.height, PageToolbar.height);
      expect(showList, findsNothing);
      expect(
        tester.getTopLeft(find.byKey(date)).dx,
        rect.left + PageToolbar.inset,
      );
      expect(
        tester.getTopLeft(path).dx,
        greaterThanOrEqualTo(tester.getTopRight(find.byKey(date)).dx + 8),
      );
      for (final control in [path, more, find.byKey(ai), find.byKey(date)]) {
        expect(tester.getCenter(control).dy, rect.center.dy);
      }
      expect(tester.getSize(more), const Size(32, 28));
      final actions = tester.getRect(capsuleOf(more));
      expect(actions.height, ChromeCapsule.outer);
      expect(actions.right, rect.right - PageToolbar.inset);
      expect(find.byType(CapsuleDivider), findsOneWidget);
      expect(
        tester.getCenter(find.byType(CapsuleDivider)).dx,
        inExclusiveRange(
          tester.getTopRight(find.byKey(ai)).dx,
          tester.getTopLeft(more).dx,
        ),
      );
      expect(
        find.descendant(
          of: more,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is KapyIcon &&
                widget.icon == KapyIcons.moreVerticalRounded,
          ),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets("the tabs take the path's place at the left", (tester) async {
    const tabs = ValueKey('tabs');
    await tester.pumpWidget(
      harness(
        PageToolbar(
          tabs: const SizedBox(key: tabs, width: 300, height: 36),
          listVisible: true,
          onShowList: () {},
          onMore: (_, _) {},
        ),
      ),
    );
    expect(path, findsNothing);
    expect(
      tester.getTopLeft(find.byKey(tabs)).dx,
      tester.getRect(bar).left + PageToolbar.inset,
    );
  });

  testWidgets("on Windows it keeps the caption buttons' corner clear", (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.windows;
    await tester.pumpWidget(harness(toolbar()));
    expect(
      tester.getRect(capsuleOf(more)).right,
      tester.getRect(bar).right - PageToolbar.inset - WindowChrome.captionWidth,
    );
  });

  testWidgets("a drawing's path is 1UHJ-0's (D4): a 14 icon 16 in, then 6 "
      'apart Drawings at 12 / 16 in the tertiary, a 12 chevron, and the '
      'drawing at 13 / 18 in the primary', (tester) async {
    await tester.pumpWidget(
      harness(
        toolbar(
          path: const PagePath(
            icon: KapyIcons.noteOutlined,
            root: 'Drawings',
            levels: [(name: 'Shelf plan', folderId: null)],
          ),
        ),
      ),
    );
    final left = tester.getRect(bar).left;
    final icons = find.descendant(of: path, matching: find.byType(KapyIcon));
    final icon = tester.getRect(icons.first);
    final chevron = tester.getRect(icons.at(1));
    final root = tester.getRect(onPath('Drawings'));
    final page = tester.getRect(onPath('Shelf plan'));
    expect(icon.size, const Size.square(14));
    expect(
      tester.widget<KapyIcon>(icons.first).color,
      KapyTheme.darkPalette.textTertiary,
    );
    expect(icon.left, left + PageToolbar.inset);
    expect(root.left, icon.right + 6);
    expect(chevron.size, const Size.square(12));
    expect(chevron.left, root.right + 6);
    expect(page.left, chevron.right + 6);
    TextStyle style(String text) => tester.widget<Text>(onPath(text)).style!;
    expect(style('Drawings').fontSize, 12);
    expect(style('Drawings').height, 16 / 12);
    expect(style('Drawings').color, KapyTheme.darkPalette.textTertiary);
    expect(style('Shelf plan').fontSize, 13);
    expect(style('Shelf plan').height, 18 / 13);
    expect(style('Shelf plan').color, KapyTheme.darkPalette.textPrimary);
  });

  testWidgets('a folder page has only Kapy AI and More on its right', (
    tester,
  ) async {
    await tester.pumpWidget(
      harness(
        toolbar(
          actions: const [],
          assistant: const SizedBox(key: ai, width: 49, height: 32),
        ),
      ),
    );

    expect(find.byKey(date), findsNothing);
    expect(
      tester.getRect(capsuleOf(more)).right,
      tester.getRect(bar).right - PageToolbar.inset,
    );
  });

  testWidgets('with the list hidden it leads with the way back to it', (
    tester,
  ) async {
    var shown = 0;
    await tester.pumpWidget(
      harness(toolbar(listVisible: false, onShowList: () => shown++)),
    );

    expect(tester.getSize(showList), const Size(32, 28));
    final lead = tester.getRect(capsuleOf(showList));
    expect(lead.left, tester.getRect(bar).left + PageToolbar.inset);
    expect(tester.getTopLeft(showList).dx, lead.left + 6);
    expect(tester.getTopLeft(path).dx - lead.right, 8);
    expect(
      find.descendant(
        of: showList,
        matching: find.byTooltip('$showListWords  Cmd + \\'),
      ),
      findsOneWidget,
    );
    expect(newButton, findsNothing);

    await tester.tap(showList);
    expect(shown, 1);
  });

  group('New beside the way back to the list', () {
    testWidgets('it is the one filled button: a white plus on a round accent '
        'fill, the colour behind the icon rather than on it', (tester) async {
      await tester.pumpWidget(
        harness(toolbar(listVisible: false, onNew: () {})),
      );

      final palette = tester.element(newButton).palette;
      final plus = tester.widget<KapyIcon>(
        find.descendant(of: newButton, matching: find.byType(KapyIcon)),
      );
      expect(plus.color, palette.onAccent);
      final fill = tester
          .widgetList<Container>(
            find.descendant(of: newButton, matching: find.byType(Container)),
          )
          .map((box) => box.decoration)
          .whereType<BoxDecoration>()
          .single;
      expect(fill.shape, BoxShape.circle);
      expect(fill.color, palette.accentFill);
      final showsList = tester.widget<KapyIcon>(
        find.descendant(of: showList, matching: find.byType(KapyIcon)),
      );
      expect(showsList.color, palette.textSecondary);
    });

    testWidgets(
      'sits 2 after it in its capsule, the same size, and makes what the '
      'list\'s New makes',
      (tester) async {
        var made = 0;
        await tester.pumpWidget(
          harness(toolbar(listVisible: false, onNew: () => made++)),
        );

        expect(tester.getSize(newButton), tester.getSize(showList));
        expect(
          tester.getTopLeft(newButton).dx - tester.getTopRight(showList).dx,
          2,
        );
        expect(tester.getCenter(newButton).dy, tester.getCenter(showList).dy);
        expect(
          tester.getTopLeft(path).dx -
              tester.getRect(capsuleOf(newButton)).right,
          8,
        );
        expect(
          find.descendant(
            of: newButton,
            matching: findKapyIcon(KapyIcons.addRounded),
          ),
          findsOneWidget,
        );
        KapyIcon glyph(Finder button, KapyIconData data) =>
            tester.widget<KapyIcon>(
              find.descendant(of: button, matching: findKapyIcon(data)),
            );
        expect(
          glyph(newButton, KapyIcons.addRounded).size,
          glyph(showList, KapyIcons.menuOpenRounded).size,
        );
        expect(
          IconTheme.of(
            tester.element(
              find.descendant(
                of: newButton,
                matching: findKapyIcon(KapyIcons.addRounded),
              ),
            ),
          ).color,
          IconTheme.of(
            tester.element(
              find.descendant(
                of: showList,
                matching: findKapyIcon(KapyIcons.menuOpenRounded),
              ),
            ),
          ).color,
        );

        await tester.tap(newButton);
        expect(made, 1);
      },
    );

    testWidgets('is left out on a tablet while the list shows, beside the '
        'page or over it, but on every computer stays beside the way to the '
        "list, which leads the window's row in every state", (tester) async {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
      await tester.pumpWidget(harness(toolbar(onNew: () {})));
      expect(newButton, findsNothing);
      await tester.pumpWidget(
        harness(toolbar(listVisible: false, underList: true, onNew: () {})),
      );
      expect(newButton, findsNothing);

      for (final platform in [
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        AppPlatform.debugTargetPlatformOverride = platform;
        await tester.pumpWidget(
          harness(toolbar(listVisible: false, underList: true, onNew: () {})),
        );
        expect(newButton, findsOneWidget, reason: platform.name);
        expect(showList, findsOneWidget, reason: platform.name);
      }
    });

    testWidgets('names what it makes and its chord, and the keyboard reaches '
        'and presses it', (tester) async {
      final semantics = tester.ensureSemantics();
      var made = 0;
      await tester.pumpWidget(
        harness(toolbar(listVisible: false, onNew: () => made++)),
      );
      expect(
        find.descendant(
          of: newButton,
          matching: find.byTooltip('New note  Cmd + N'),
        ),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(newButton),
        isSemantics(
          label: 'New note',
          tooltip: 'New note  Cmd + N',
          isButton: true,
          hasTapAction: true,
          isFocusable: true,
          hasEnabledState: true,
          isEnabled: true,
        ),
      );

      bool focused() => Focus.of(
        tester.element(
          find.descendant(
            of: newButton,
            matching: findKapyIcon(KapyIcons.addRounded),
          ),
        ),
      ).hasPrimaryFocus;
      var tabs = 0;
      while (!focused() && tabs < 10) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        tabs++;
      }
      expect(focused(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(made, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(made, 2);
      semantics.dispose();
    });

    testWidgets('takes its room before the path decides what fits', (
      tester,
    ) async {
      // Its button and the 2 before it.
      const room = 32.0 + 2;
      Widget at(double width, {bool withNew = true}) => harness(
        toolbar(
          listVisible: false,
          onNew: withNew ? () {} : null,
          assistant: const SizedBox(key: ai, width: 32, height: 28),
        ),
        width: width,
      );

      await tester.pumpWidget(at(720 + room - 1));
      expect(fold, findsOneWidget);
      await tester.pumpWidget(at(720 + room));
      expect(fold, findsNothing);
      await tester.pumpWidget(at(560 + room - 1));
      expect(fold, findsNothing);
      expect(onPath('Clients'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  testWidgets('the path names each level, with only where the page is in '
      'primary', (tester) async {
    await tester.pumpWidget(harness(toolbar()));

    TextStyle style(String text) => tester.widget<Text>(onPath(text)).style!;
    for (final text in ['My notes', 'Work']) {
      expect(style(text).fontWeight, FontWeight.w400);
      expect(style(text).color, KapyTheme.darkPalette.textTertiary);
    }
    expect(style('Clients').fontWeight, FontWeight.w400);
    expect(style('Clients').color, KapyTheme.darkPalette.textPrimary);
    expect(fold, findsNothing);
    // All of it shows, so hovering has nothing to add.
    expect(find.byTooltip('My notes › Work › Clients'), findsNothing);
  });

  testWidgets('a folder on the path opens in this tab on a click, and behind '
      'it on ⌘-click or a middle click', (tester) async {
    final opened = <(String, bool)>[];
    await tester.pumpWidget(
      harness(
        toolbar(
          onOpenFolder: (folderId, {required behind}) =>
              opened.add((folderId, behind)),
        ),
      ),
    );

    await tester.tap(onPath('Work'));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.tap(onPath('Clients'));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.tap(
      onPath('Work'),
      buttons: kMiddleMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    // My notes is a place on the rail, not a folder.
    await tester.tap(onPath('My notes'));
    expect(opened, [('work', false), ('clients', true), ('work', true)]);
  });

  testWidgets('a path deeper than two levels folds the middle into "…", '
      'whose menu opens the folder picked', (tester) async {
    final opened = <(String, bool)>[];
    await tester.pumpWidget(
      harness(
        toolbar(
          path: const PagePath(
            icon: KapyIcons.noteOutlined,
            root: 'My notes',
            levels: [
              (name: 'Work', folderId: 'work'),
              (name: 'Clients', folderId: 'clients'),
              (name: 'Acme', folderId: 'acme'),
              (name: '2026', folderId: 'y2026'),
            ],
          ),
          onOpenFolder: (folderId, {required behind}) =>
              opened.add((folderId, behind)),
        ),
      ),
    );

    for (final text in ['My notes', 'Acme', '2026']) {
      expect(onPath(text), findsOneWidget, reason: text);
    }
    expect(onPath('Work'), findsNothing);
    expect(onPath('Clients'), findsNothing);
    expect(
      find.byTooltip('My notes › Work › Clients › Acme › 2026'),
      findsOneWidget,
    );

    await tester.tap(fold);
    await tester.pumpAndSettle();
    Finder line(String folderId, String name) => find.descendant(
      of: find.byKey(ValueKey('page-path-$folderId')),
      matching: find.text(name),
    );
    // Each level sits 12 further in than the one it is inside.
    expect(
      tester.getTopLeft(line('clients', 'Clients')).dx -
          tester.getTopLeft(line('work', 'Work')).dx,
      12,
    );
    await tester.tap(line('clients', 'Clients'));
    await tester.pumpAndSettle();
    expect(opened, [('clients', false)]);
  });

  testWidgets('a narrower page keeps the last level, after a fold, then on '
      'its own, and hovering shows the whole path', (tester) async {
    await tester.pumpWidget(harness(toolbar(listVisible: false), width: 640));
    expect(onPath('Clients'), findsOneWidget);
    expect(onPath('My notes'), findsNothing);
    expect(fold, findsOneWidget);
    expect(find.byTooltip('My notes › Work › Clients'), findsOneWidget);

    await tester.pumpWidget(harness(toolbar(listVisible: false), width: 520));
    expect(onPath('Clients'), findsOneWidget);
    expect(onPath('My notes'), findsNothing);
    expect(fold, findsNothing);
    expect(find.byTooltip('My notes › Work › Clients'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('short of room for its name, the last level is its icon '
      'alone, with the whole path in its tooltip, before it goes', (
    tester,
  ) async {
    final icon = find.byKey(const ValueKey('page-path-icon'));
    final seen = <String>[];
    for (var width = 560.0; width >= 200; width -= 4) {
      await tester.pumpWidget(
        harness(toolbar(listVisible: false), width: width),
      );
      final named = onPath('Clients').evaluate().isNotEmpty;
      final alone = icon.evaluate().isNotEmpty && !named;
      final form = named ? 'named' : (alone ? 'icon' : 'none');
      if (seen.isEmpty || seen.last != form) seen.add(form);
      if (alone) {
        expect(find.byTooltip('My notes › Work › Clients'), findsOneWidget);
      }
      expect(tester.takeException(), isNull, reason: 'at $width');
    }
    expect(seen.take(2), ['named', 'icon']);
  });

  testWidgets("a day's page takes a row of its own for the path sooner than "
      'a page with no day, by about the short day it keeps whole', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (inner) {
            context = inner;
            return const SizedBox();
          },
        ),
      ),
    );
    double widest({required bool dated}) {
      var last = 0.0;
      for (var width = 100.0; width <= 1000; width += 1) {
        if (PageToolbar.pathOwnRow(
          context,
          width: width,
          listVisible: false,
          underList: false,
          offersNew: true,
          dated: dated,
        )) {
          last = width;
        }
      }
      return last;
    }

    final undated = widest(dated: false);
    final dated = widest(dated: true);
    expect(undated, greaterThan(100));
    expect(dated - undated, greaterThanOrEqualTo(40));
  });

  testWidgets('a drawing\'s path, with nothing to fold, keeps Drawings until '
      'Saved leaves the bar', (tester) async {
    const shelf = PagePath(
      icon: KapyIcons.penRounded,
      root: 'Drawings',
      levels: [(name: 'Shelf plan', folderId: null)],
    );
    await tester.pumpWidget(
      harness(toolbar(path: shelf, listVisible: false), width: 640),
    );
    expect(onPath('Drawings'), findsOneWidget);
    expect(onPath('Shelf plan'), findsOneWidget);
    expect(
      tester.widget<Text>(onPath('Drawings')).style!.color,
      KapyTheme.darkPalette.textTertiary,
    );
    expect(
      tester.widget<Text>(onPath('Shelf plan')).style!.fontWeight,
      FontWeight.w400,
    );
    expect(
      find.descendant(
        of: path,
        matching: findKapyIcon(KapyIcons.chevronRightRounded),
      ),
      findsOneWidget,
    );
    expect(fold, findsNothing);
    expect(find.byTooltip('Drawings › Shelf plan'), findsNothing);

    await tester.pumpWidget(
      harness(toolbar(path: shelf, listVisible: false), width: 520),
    );
    expect(onPath('Drawings'), findsNothing);
    expect(onPath('Shelf plan'), findsOneWidget);
    expect(find.byTooltip('Drawings › Shelf plan'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a long name stops at 200 and leaves the other names whole', (
    tester,
  ) async {
    const long = 'Quarterly planning for the regional offices and partners';
    await tester.pumpWidget(
      harness(
        toolbar(
          path: const PagePath(
            icon: KapyIcons.noteOutlined,
            root: 'My notes',
            levels: [(name: long, folderId: 'plans')],
          ),
        ),
      ),
    );

    expect(tester.getSize(onPath(long)).width, lessThanOrEqualTo(200));
    expect(tester.getSize(onPath('My notes')).width, greaterThan(40));
    expect(find.byTooltip('My notes › $long'), findsOneWidget);
  });

  group('the line above a note\'s title', () {
    final line = find.byKey(const ValueKey('note-path'));
    Finder onLine(String text) =>
        find.descendant(of: line, matching: find.text(text));
    Widget pathLine(
      List<PagePlace> folders, {
      void Function(String folderId, {required bool behind})? onOpenFolder,
    }) => MaterialApp(
      theme: KapyTheme.dark(),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: 680,
            child: NotePathLine(
              folders: folders,
              onOpenFolder: onOpenFolder ?? (_, {required behind}) {},
            ),
          ),
        ),
      ),
    );

    testWidgets('names the folders alone, and opens one in this tab on a '
        'click, behind it on ⌘-click or a middle click', (tester) async {
      final opened = <(String, bool)>[];
      await tester.pumpWidget(
        pathLine(
          [
            (name: 'Work', folderId: 'work'),
            (name: 'Clients', folderId: 'clients'),
            (name: 'Acme', folderId: 'acme'),
          ],
          onOpenFolder: (folderId, {required behind}) {
            opened.add((folderId, behind));
          },
        ),
      );

      expect(tester.getSize(line).height, 16);
      for (final name in ['Work', 'Clients', 'Acme']) {
        expect(onLine(name), findsOneWidget, reason: name);
      }
      expect(find.byKey(const ValueKey('note-path-fold')), findsNothing);
      expect(find.byTooltip('Work › Clients › Acme'), findsNothing);

      await tester.tap(onLine('Acme'));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(onLine('Clients'));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
      await tester.tap(
        onLine('Work'),
        buttons: kMiddleMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      expect(opened, [('acme', false), ('clients', true), ('work', true)]);
    });

    testWidgets('a name too long is cut at 200, and hovering shows the whole '
        'line', (tester) async {
      const long = 'Quarterly planning for the regional offices and partners';
      await tester.pumpWidget(
        pathLine([
          (name: 'Work', folderId: 'work'),
          (name: long, folderId: 'plans'),
        ]),
      );

      expect(tester.getSize(onLine(long)).width, lessThanOrEqualTo(200));
      expect(find.byTooltip('Work › $long'), findsOneWidget);
    });
  });

  testWidgets('Share is not in the bar any more', (tester) async {
    await tester.pumpWidget(harness(toolbar()));
    expect(find.text('Share'), findsNothing);
    expect(find.byKey(const ValueKey('page-share')), findsNothing);
  });

  testWidgets("the count of pictures that didn't load sits before the "
      "actions' capsule, past the date that leads the row", (tester) async {
    await tester.pumpWidget(
      harness(
        PageToolbar(
          path: clients,
          date: const SizedBox(key: date, width: 120, height: 36),
          listVisible: true,
          onShowList: () {},
          unloadedPictures: 3,
          onMore: (_, _) {},
        ),
      ),
    );
    final count = find.byType(UnloadedPicturesStatus);
    expect(count, findsOneWidget);
    expect(
      tester.getTopRight(count).dx,
      lessThanOrEqualTo(
        tester
            .getTopLeft(capsuleOf(find.byKey(const ValueKey('page-more'))))
            .dx,
      ),
    );
    expect(
      tester.getTopLeft(count).dx,
      greaterThan(tester.getTopRight(find.byKey(date)).dx),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('More lists its actions and hands back the one picked', (
    tester,
  ) async {
    String? picked;
    await tester.pumpWidget(
      harness(
        toolbar(
          moreActions: const [
            KapyMenuAction(
              value: 'split',
              label: 'Up to three notes side by side',
              icon: KapyIcons.viewColumnOutlined,
              enabled: false,
            ),
            KapyMenuAction(
              value: 'archive',
              label: 'Archive note',
              icon: KapyIcons.archiveOutlined,
              destructive: true,
            ),
          ],
          onMore: (value, _) => picked = value,
        ),
      ),
    );

    await tester.tap(more);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-more-split')));
    await tester.pumpAndSettle();
    expect(picked, isNull);

    await tester.tap(find.byKey(const ValueKey('page-more-archive')));
    await tester.pumpAndSettle();
    expect(picked, 'archive');
  });

  testWidgets('More has nothing to open with nothing to offer', (tester) async {
    await tester.pumpWidget(harness(toolbar()));
    expect(tester.widget<CapsuleButton>(more).onPressed, isNull);
  });

  group('a shared note', () {
    final members = [
      for (final (id, name) in [('me', 'Sanjay'), ('pankaj', 'Pankaj')])
        SpaceMember(
          userId: id,
          email: '$id@example.com',
          name: name,
          role: SpaceRole.member,
          joinedAt: DateTime(2026),
          hasKey: true,
        ),
    ];

    // The days as My notes shows them, with notes on three of them.
    final week = DayNavigator(
      today: DateTime(2026, 11, 19),
      picked: null,
      onPick: (_, _) {},
      notes: [
        for (final (index, edited) in [
          DateTime(2026, 11, 17, 9),
          DateTime(2026, 11, 18, 10),
          DateTime(2026, 11, 18, 17),
          DateTime(2026, 11, 19, 8),
        ].indexed)
          Note(
            id: '$index',
            body: 'Note $index',
            createdAt: edited,
            updatedAt: edited,
          ),
      ],
      displayTime: (at) => at,
      firstWeekday: DateTime.monday,
    );

    testWidgets('keeps its collaborators with the rest on the right', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      for (final width in [1440.0, 480.0]) {
        tester.view.physicalSize = Size(width, 300);
        await tester.pumpWidget(
          harness(
            toolbar(listVisible: width > 600, members: members),
            width: width,
          ),
        );

        final avatars = find.byKey(const ValueKey('toolbar-members'));
        expect(avatars, findsOneWidget);
        final more = find.byKey(const ValueKey('page-more'));
        // Straight after the breadcrumb's empty stretch, never half way
        // across it: the cluster is one group flush with the right edge.
        expect(
          tester.getTopLeft(more).dx - tester.getTopRight(avatars).dx,
          lessThan(160),
        );
        expect(
          tester.getRect(capsuleOf(more)).right,
          closeTo(width - PageToolbar.inset, 0.01),
        );
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('sit 8 before the capsule of actions (KAP-606)', (
      tester,
    ) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      final avatars = find.byKey(const ValueKey('toolbar-members'));
      for (final width in [1440.0, 700.0, 480.0]) {
        {
          for (final assistant in [true, false]) {
            final at = '$width, assistant: $assistant';
            tester.view.physicalSize = Size(width, 300);
            await tester.pumpWidget(
              harness(
                toolbar(
                  listVisible: width > 600,
                  members: members,
                  assistant: assistant
                      ? const SizedBox(key: ai, width: 28, height: 28)
                      : null,
                ),
                width: width,
              ),
            );
            expect(
              tester.getRect(capsuleOf(more)).left -
                  tester.getTopRight(avatars).dx,
              closeTo(8, 0.01),
              reason: at,
            );
          }
        }
      }
    });

    testWidgets('name each face on one line to its left, its access muted, '
        'with room above and below in the bar', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1016, 300);
      await tester.pumpWidget(harness(toolbar(members: members)));
      final face = find.byKey(const ValueKey('member-avatar-pankaj'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      addTearDown(mouse.removePointer);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(face));
      await tester.pumpAndSettle(const Duration(seconds: 1));

      final words = find.text('Pankaj · Can edit', findRichText: true);
      TextSpan? detail;
      tester.widget<RichText>(words).text.visitChildren((span) {
        if (span is TextSpan && span.text == ' · Can edit') detail = span;
        return detail == null;
      });
      expect(
        detail?.style?.color,
        KapyTheme.darkPalette.textSecondary,
        reason: 'the access is muted',
      );
      final tip = find.ancestor(of: words, matching: find.byType(DecoratedBox));
      final rect = tester.getRect(tip.first);
      expect(rect.right, lessThanOrEqualTo(tester.getTopLeft(face).dx));
      expect(rect.top, greaterThanOrEqualTo(tester.getTopLeft(bar).dy + 8));
      expect(rect.bottom, lessThanOrEqualTo(tester.getBottomLeft(bar).dy - 8));
      expect(
        rect.center.dy,
        closeTo(tester.getCenter(face).dy, 1),
        reason: 'level with the face',
      );
    });

    testWidgets('give way, and the days with them, before More leaves the '
        'bar', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      final crowd = [
        ...members,
        for (final id in ['a', 'b', 'c'])
          SpaceMember(
            userId: id,
            email: '$id@example.com',
            name: id,
            role: SpaceRole.member,
            joinedAt: DateTime(2026),
            hasKey: true,
          ),
      ];
      for (final (width, listVisible) in [(260.0, true), (420.0, false)]) {
        tester.view.physicalSize = Size(width, 300);
        await tester.pumpWidget(
          harness(
            toolbar(
              listVisible: listVisible,
              onNew: () {},
              members: crowd,
              assistant: const SizedBox(width: 38, height: 32),
              date: week,
            ),
            width: width,
          ),
        );

        expect(tester.takeException(), isNull, reason: 'at $width');
        expect(
          tester.getTopRight(find.byKey(const ValueKey('page-more'))).dx,
          lessThanOrEqualTo(width),
          reason: 'More left the bar at $width',
        );
      }
    });

    for (final brightness in [Brightness.dark, Brightness.light]) {
      for (final (label, width) in [('wide', 1440.0), ('narrow', 480.0)]) {
        testWidgets('header, $label, ${brightness.name}', (tester) async {
          tester.view.physicalSize = Size(width, 300);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          await tester.pumpWidget(
            harness(
              toolbar(listVisible: width > 600, members: members, date: week),
              width: width,
              brightness: brightness,
            ),
          );
          await tester.pumpAndSettle();
          await expectLater(
            find.byType(PagePane),
            matchesGoldenFile(
              'goldens/page_toolbar_shared_${label}_${brightness.name}.png',
            ),
          );
        });
      }
    }
  });
}
