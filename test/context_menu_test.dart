import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/context_menu.dart';
import 'package:kapy_notes/ui/editor/editor_context_menu.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const window = Size(800, 600);
  const menu = Size(200, 300);

  /// Where a menu of [size] opened at [at] sits in an 800 by 600 window, as
  /// tall as the layout lets it be. [list] is a note row's notes list.
  Rect place(Offset at, {Size size = menu, Rect? list}) {
    final layout = KapyMenuLayout(
      position: at,
      mediaPadding: EdgeInsets.zero,
      preferredBounds: list,
    );
    final laid = layout
        .getConstraintsForChild(BoxConstraints.tight(window))
        .constrain(size);
    return layout.getPositionForChild(window, laid) & laid;
  }

  for (final side in Brightness.values) {
    for (final pointer in [true, false]) {
      final where = pointer ? 'with a pointer' : 'on touch';
      testWidgets('a menu stands on the shared surface and lights a hovered '
          'row, $where, ${side.name}', (tester) async {
        AppPlatform.debugTargetPlatformOverride = pointer
            ? TargetPlatform.macOS
            : TargetPlatform.iOS;
        addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
        late BuildContext inside;
        await tester.pumpWidget(
          MaterialApp(
            theme: side == Brightness.dark
                ? KapyTheme.dark()
                : KapyTheme.light(),
            home: KapyContextMenuSurface(
              child: Builder(
                builder: (context) {
                  inside = context;
                  return const SizedBox();
                },
              ),
            ),
          ),
        );
        final palette = inside.palette;
        final surface = tester.widget<Material>(
          find
              .descendant(
                of: find.byType(KapyContextMenuSurface),
                matching: find.byType(Material),
              )
              .first,
        );
        expect(surface.color, palette.menuBackground);
        final shape = surface.shape! as RoundedRectangleBorder;
        expect(shape.borderRadius, BorderRadius.circular(AppRadii.menu));
        expect(shape.side, palette.menuEdge);
        final shadows = find.descendant(
          of: find.byType(KapyContextMenuSurface),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is DecoratedBox &&
                widget.decoration is BoxDecoration &&
                ((widget.decoration as BoxDecoration).boxShadow?.isNotEmpty ??
                    false),
          ),
        );
        if (pointer) {
          expect(surface.color, palette.desk.raised);
          expect(AppRadii.menu, 12);
          expect(
            shape.side,
            BorderSide.none,
            reason: "the shadow's edge rings it",
          );
          final shadow = tester.widget<DecoratedBox>(shadows);
          expect(
            (shadow.decoration as BoxDecoration).boxShadow,
            palette.desk.floating,
          );
          expect(
            (shadow.decoration as BoxDecoration).borderRadius,
            BorderRadius.circular(12),
          );
        } else {
          expect(surface.color, palette.cardBackground);
          expect(
            palette.menuEdge.width,
            1,
            reason: 'a card-coloured menu keeps a hairline ring over the note',
          );
          expect(shadows, findsNothing, reason: 'menus are flat on touch');
        }
        expect(Theme.of(inside).hoverColor, palette.menuHighlight);
      });
    }
  }

  testWidgets("a note's menu lines are 28 tall with a pointer", (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final items = kapyMenuItems((
      heading: null,
      groups: [
        [const KapyMenuAction(value: 'pin', label: 'Pin note')],
      ],
    ), key: (value) => 'menu-$value');
    expect((items.single as PopupMenuItem<String>).height, 28);
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    final touch = kapyMenuItems((
      heading: null,
      groups: [
        [const KapyMenuAction(value: 'pin', label: 'Pin note')],
      ],
    ), key: (value) => 'menu-$value');
    expect((touch.single as PopupMenuItem<String>).height, 32);
  });

  test('in a 400 px window a click near the middle still leaves a menu room '
      'for its longest label, up to 280', () {
    const narrow = Size(400, 600);
    final layout = KapyMenuLayout(
      position: const Offset(200, 100),
      mediaPadding: EdgeInsets.zero,
    );
    final laid = layout
        .getConstraintsForChild(BoxConstraints.tight(narrow))
        .constrain(const Size(280, 300));
    expect(laid.width, 280);
    final placed = layout.getPositionForChild(narrow, laid) & laid;
    expect(placed, (Offset.zero & narrow).deflate(8).intersect(placed));
  });

  test('a menu that fits opens down and right from the pointer', () {
    expect(
      place(const Offset(100, 100)),
      const Rect.fromLTWH(100, 100, 200, 300),
    );
  });

  test('near the bottom it opens up, and near the right edge left, keeping '
      'a corner at the pointer', () {
    expect(place(const Offset(100, 500)).bottomLeft, const Offset(100, 500));
    expect(place(const Offset(700, 100)).topRight, const Offset(700, 100));
    expect(place(const Offset(700, 500)).bottomRight, const Offset(700, 500));
  });

  test('too tall for either side but not for the window, it stays whole '
      'beside the pointer, with no item under it', () {
    const size = Size(200, 400);
    expect(
      place(const Offset(100, 300), size: size),
      const Rect.fromLTWH(101, 192, 200, 400),
    );
    expect(
      place(const Offset(700, 300), size: size),
      const Rect.fromLTWH(500, 192, 200, 400),
    );
  });

  test('beside the pointer, a menu as wide as the larger side still keeps '
      'clear of the pointer', () {
    const at = Offset(300, 300);
    final placed = place(at, size: const Size(600, 700));
    expect(placed.left, greaterThan(at.dx));
  });

  test('taller than the window, it fills the window beside the pointer and '
      'scrolls', () {
    expect(
      place(const Offset(100, 250), size: const Size(200, 700)),
      const Rect.fromLTRB(101, 8, 301, 592),
    );
  });

  test("a note row's menu that fits the list on neither side stays inside it, "
      'with the pointer on its top edge', () {
    const list = Rect.fromLTRB(0, 0, 300, 600);
    final placed = place(const Offset(150, 100), list: list);
    expect(placed.left, 12, reason: 'the list starts at 8, the window gap');
    expect(placed.top, 100);
  });

  test('too wide for either side, it narrows to the side with more room '
      'and keeps a corner at the pointer', () {
    expect(
      place(const Offset(400, 200), size: const Size(500, 100)),
      const Rect.fromLTWH(400, 200, 392, 100),
    );
  });

  test("a note row's menu hangs left from the click while the list holds "
      'it, and otherwise opens right from it', () {
    const list = Rect.fromLTRB(240, 0, 560, 600);
    expect(
      place(const Offset(500, 100), list: list).topRight,
      const Offset(500, 100),
    );
    expect(
      place(const Offset(300, 100), list: list).topLeft,
      const Offset(300, 100),
    );
  });

  group('a note row menu leaves its row uncovered', () {
    const list = Rect.fromLTRB(76, 0, 420, 800);
    const row = Rect.fromLTRB(112, 100, 403, 154);

    Rect placeAround(Offset at, Rect avoid, {Size size = menu}) {
      const tall = Size(800, 800);
      final layout = KapyMenuLayout(
        position: at,
        mediaPadding: EdgeInsets.zero,
        preferredBounds: list,
        avoidBounds: avoid,
      );
      final laid = layout
          .getConstraintsForChild(BoxConstraints.tight(tall))
          .constrain(size);
      return layout.getPositionForChild(tall, laid) & laid;
    }

    test('it opens below the row, and keeps to the list', () {
      final placed = placeAround(const Offset(200, 127), row);
      expect(placed.top, row.bottom + 4);
      expect(placed.overlaps(row), isFalse);
      expect(list.intersect(placed), placed);
    });

    test('where the list ends below the row too soon it opens above the row '
        'instead', () {
      const low = Rect.fromLTRB(112, 600, 403, 654);
      final placed = placeAround(const Offset(200, 627), low);
      expect(placed.bottom, low.top - 4);
      expect(placed.overlaps(low), isFalse);
    });

    test('with room on neither side it stays whole at the pointer', () {
      const middle = Rect.fromLTRB(112, 380, 403, 434);
      final placed = placeAround(
        const Offset(200, 407),
        middle,
        size: const Size(200, 700),
      );
      expect(placed.top, 92);
      expect(placed.height, 700);
    });

    test('a list narrower than the menu holds its left edge and lets the '
        'menu run on to the right', () {
      const narrow = Rect.fromLTRB(76, 0, 226, 800);
      final layout = KapyMenuLayout(
        position: const Offset(200, 127),
        mediaPadding: EdgeInsets.zero,
        preferredBounds: narrow,
        avoidBounds: row,
      );
      final laid = layout
          .getConstraintsForChild(BoxConstraints.tight(const Size(800, 800)))
          .constrain(const Size(232, 282));
      expect(
        layout.getPositionForChild(const Size(800, 800), laid).dx,
        greaterThanOrEqualTo(narrow.left),
      );
    });

    test('with no row to avoid, nothing moves', () {
      final plain = KapyMenuLayout(
        position: const Offset(200, 127),
        mediaPadding: EdgeInsets.zero,
        preferredBounds: list,
      );
      expect(plain.getPositionForChild(const Size(800, 800), menu).dy, 127);
    });
  });

  group('what a menu opens stays in the pane the menu was in', () {
    const pane = Rect.fromLTRB(76, 0, 352, 800);
    const picker = Size(248, 110);

    Offset where(MenuSpot spot, {Size size = picker}) {
      final layout = PopoverAtSpot(spot, mediaPadding: EdgeInsets.zero);
      return layout.getPositionForChild(const Size(400, 800), size);
    }

    test('a list wider than its menu is shifted back into the pane', () {
      final spot = (
        bounds: const Rect.fromLTWH(80, 189, 232, 282),
        corner: Alignment.topRight,
        within: pane,
      );
      expect(where(spot).dx, 76);
    });

    test('a list that hangs from the pane keeps its corner', () {
      final spot = (
        bounds: const Rect.fromLTWH(95, 189, 232, 282),
        corner: Alignment.topRight,
        within: pane,
      );
      expect(where(spot).dx, 79);
    });

    test('a pane narrower than the list holds its left edge', () {
      final spot = (
        bounds: const Rect.fromLTWH(80, 189, 232, 282),
        corner: Alignment.topRight,
        within: const Rect.fromLTRB(76, 0, 150, 800),
      );
      expect(where(spot).dx, 76);
    });

    test('with no pane it is kept in the window alone', () {
      final spot = (
        bounds: const Rect.fromLTWH(80, 189, 232, 282),
        corner: Alignment.topRight,
        within: null,
      );
      expect(where(spot).dx, 64);
    });
  });

  testWidgets(
    'the editor menu near the bottom-right keeps a corner at its anchor, '
    'so the pointer rests on no item',
    (tester) async {
      const anchor = Offset(760, 560);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: const Scaffold(
            body: NoteEditorContextMenu(
              anchors: TextSelectionToolbarAnchors(primaryAnchor: anchor),
              buttonItems: [
                ContextMenuButtonItem(
                  type: ContextMenuButtonType.cut,
                  onPressed: _noop,
                ),
                ContextMenuButtonItem(
                  type: ContextMenuButtonType.copy,
                  onPressed: _noop,
                ),
                ContextMenuButtonItem(
                  type: ContextMenuButtonType.paste,
                  onPressed: _noop,
                ),
                ContextMenuButtonItem(
                  type: ContextMenuButtonType.selectAll,
                  onPressed: _noop,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final menu = tester.getRect(
        find.byKey(const ValueKey('editor-context-menu')),
      );
      expect(
        [
          menu.topLeft,
          menu.topRight,
          menu.bottomLeft,
          menu.bottomRight,
        ].any((corner) => (corner - anchor).distance < 0.01),
        isTrue,
        reason: '$menu has no corner at $anchor',
      );
      final underPointer = {
        for (final entry in tester.hitTestOnBinding(anchor).path) entry.target,
      };
      expect(
        find
            .byType(InkWell)
            .evaluate()
            .where((item) => underPointer.contains(item.renderObject)),
        isEmpty,
      );
    },
  );

  testWidgets('only a note row menu takes the board width, and any other '
      'menu fits its lines', (tester) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: Builder(
            builder: (inside) {
              context = inside;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    Future<double> width([double minWidth = 144]) async {
      unawaited(
        showKapyContextMenu<String>(
          context: context,
          globalPosition: const Offset(100, 100),
          items: const [
            PopupMenuItem(value: 'copy', height: 32, child: Text('Copy')),
          ],
          minWidth: minWidth,
        ),
      );
      await tester.pumpAndSettle();
      final menu = find.byKey(const ValueKey('kapy-context-menu'));
      final size = tester.getSize(menu).width;
      Navigator.of(context).pop();
      await tester.pumpAndSettle();
      return size;
    }

    expect(await width(), lessThan(232));
    expect(await width(KapyContextMenuSurface.rowMenuWidth), 232);
  });
}

void _noop() {}
