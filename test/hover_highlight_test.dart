import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/context_menu.dart';
import 'package:kapy_notes/ui/editor/editor_context_menu.dart';
import 'package:kapy_notes/ui/floating_surface.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_parts.dart';
import 'package:kapy_notes/ui/notes_list.dart';
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow;
import 'package:material_ui/material_ui.dart';

import 'recaps/timeline_app_fixtures.dart';
import 'support/hover.dart';

void _noop() {}

void main() {
  Future<void> pump(
    WidgetTester tester,
    Brightness brightness,
    Widget Function(BuildContext context) body,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: brightness == Brightness.dark
            ? KapyTheme.dark()
            : KapyTheme.light(),
        home: Scaffold(body: Builder(builder: body)),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final brightness in Brightness.values) {
    group('on desktop in ${brightness.name}, the row under the pointer lifts '
        'off', () {
      testWidgets('in a note or list menu', (tester) async {
        await pump(
          tester,
          brightness,
          (context) => TextButton(
            key: const ValueKey('open'),
            onPressed: () => showKapyContextMenu<String>(
              context: context,
              globalPosition: const Offset(200, 120),
              items: const [
                PopupMenuItem(
                  key: ValueKey('rename'),
                  value: 'rename',
                  child: Text('Rename'),
                ),
                PopupMenuItem(
                  key: ValueKey('delete'),
                  value: 'delete',
                  child: Text('Delete'),
                ),
              ],
            ),
            child: const Text('Open'),
          ),
        );
        await tester.tap(find.byKey(const ValueKey('open')));
        await tester.pumpAndSettle();
        final (rest, hovered) = await hoverOver(
          tester,
          find.byKey(const ValueKey('delete')),
        );
        expect(hovered, apartFrom(rest));
        expect(
          hovered,
          sameAs(tester.element(find.byType(Scaffold)).palette.menuHighlight),
          reason:
              'the row under the pointer looks like the one the keys are on',
        );
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('in a pick-one menu', (tester) async {
        await pump(
          tester,
          brightness,
          (context) => TextButton(
            key: const ValueKey('open'),
            onPressed: () => showKapyContextMenu<String>(
              context: context,
              globalPosition: const Offset(100, 100),
              items: const [
                PopupMenuItem(
                  key: ValueKey('edit'),
                  value: 'edit',
                  child: Text('Can edit'),
                ),
                PopupMenuItem(
                  key: ValueKey('view'),
                  value: 'view',
                  child: Text('Can view'),
                ),
              ],
            ),
            child: const Text('Who'),
          ),
        );
        await tester.tap(find.byKey(const ValueKey('open')));
        await tester.pumpAndSettle();
        final (rest, hovered) = await hoverOver(
          tester,
          find.byKey(const ValueKey('view')),
        );
        expect(hovered, apartFrom(rest));
        expect(
          hovered,
          sameAs(tester.element(find.byType(Scaffold)).palette.menuHighlight),
          reason:
              'the row under the pointer looks like the one the keys are on',
        );
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('in the note\'s right-click menu', (tester) async {
        await pump(
          tester,
          brightness,
          (context) => const NoteEditorContextMenu(
            anchors: TextSelectionToolbarAnchors(
              primaryAnchor: Offset(200, 120),
            ),
            buttonItems: [
              ContextMenuButtonItem(
                type: ContextMenuButtonType.copy,
                onPressed: _noop,
              ),
              ContextMenuButtonItem(
                type: ContextMenuButtonType.paste,
                onPressed: _noop,
              ),
            ],
          ),
        );
        final (rest, hovered) = await hoverOver(
          tester,
          find.byKey(const ValueKey('editor-context-action-Paste')),
        );
        expect(hovered, apartFrom(rest));
        expect(
          hovered,
          sameAs(tester.element(find.byType(Scaffold)).palette.menuHighlight),
          reason:
              'the row under the pointer looks like the one the keys are on',
        );
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('in a popover', (tester) async {
        await pump(
          tester,
          brightness,
          (context) => Center(
            child: SizedBox(
              width: 240,
              child: FloatingSurface(
                child: InkWell(
                  key: const ValueKey('row'),
                  onTap: _noop,
                  child: const SizedBox(
                    height: 32,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Text('Open link'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final (rest, hovered) = await hoverOver(
          tester,
          find.byKey(const ValueKey('row')),
        );
        expect(hovered, apartFrom(rest));
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('on a raised bar, for a row and an icon button alike', (
        tester,
      ) async {
        await pump(
          tester,
          brightness,
          (context) => Center(
            child: Container(
              width: 240,
              color: context.palette.controlBackground,
              child: InkLayer(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    InkWell(
                      key: const ValueKey('row'),
                      onTap: _noop,
                      child: const SizedBox(height: 32, width: 240),
                    ),
                    IconButton(
                      key: const ValueKey('button'),
                      onPressed: _noop,
                      icon: const SizedBox.square(dimension: 8),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        final (rowRest, rowHovered) = await hoverOver(
          tester,
          find.byKey(const ValueKey('row')),
        );
        expect(rowHovered, apartFrom(rowRest));
        final (buttonRest, buttonHovered) = await hoverOver(
          tester,
          find.byKey(const ValueKey('button')),
        );
        expect(buttonHovered, apartFrom(buttonRest));
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('on the recap rail, for a period folded and for a recap '
          'icon, and not for one open', (tester) async {
        final app = TimelineApp()..sample();
        await app.pump(tester, phone: false, brightness: brightness);
        tester.view.physicalSize = const Size(1440, 6000);
        await tester.pumpAndSettle();
        final (iconRest, iconHovered) = await hoverOver(
          tester,
          find.byKey(const ValueKey('recap-icon-month-2026-10-1')),
        );
        expect(iconHovered, apartFrom(iconRest));
        final card = find.byKey(const ValueKey('recap-card-month-2026-10-1'));
        final (foldedRest, foldedHovered) = await hoverOver(tester, card);
        expect(foldedHovered, apartFrom(foldedRest));
        await tester.tap(card);
        await tester.pumpAndSettle();
        final (openRest, openHovered) = await hoverOver(tester, card);
        expect(openHovered, sameAs(openRest), reason: 'an open header is bare');
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('on a row of the notes list and on a rail tile, off the '
          "panel's one colour", (tester) async {
        final app = TimelineApp()..sample();
        await app.pump(tester, phone: false, brightness: brightness);
        final row = find.widgetWithText(NoteRow, 'Gym plan');
        expect(
          tester.widget<NoteRow>(row).selected,
          isFalse,
          reason: 'a row that is not the open one',
        );
        final palette = tester.element(row).palette;
        final (rowRest, rowHovered) = await hoverOver(tester, row);
        expect(rowRest, sameAs(palette.railBackground));
        expect(rowHovered, apartFrom(rowRest));
        final (tileRest, tileHovered) = await hoverOver(
          tester,
          find.descendant(
            of: find.byKey(const ValueKey('rail-calendar')),
            matching: find.byType(AnimatedContainer),
          ),
        );
        expect(tileRest, sameAs(palette.railBackground));
        expect(tileHovered, apartFrom(tileRest));
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('on a Kapy AI button, by its fill alone', (tester) async {
        await pump(
          tester,
          brightness,
          (context) => const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                KapyAiButton('Keep', onPressed: _noop),
                KapyAiButton('Turn on', onPressed: _noop, filled: true),
                KapyAiButton('Delete', onPressed: _noop, destructive: true),
              ],
            ),
          ),
        );
        for (final button in tester.widgetList<TextButton>(
          find.byType(TextButton),
        )) {
          expect(
            button.style!.overlayColor!.resolve({WidgetState.hovered}),
            Colors.transparent,
          );
        }
        // Delete's words are the palette's red words; its fill and the wash
        // under the pointer stay the danger red (KAP-923).
        final palette = tester.element(find.text('Delete')).palette;
        final delete = tester.widget<TextButton>(
          find.ancestor(
            of: find.text('Delete'),
            matching: find.byType(TextButton),
          ),
        );
        expect(
          tester.widget<Text>(find.text('Delete')).style!.color,
          palette.dangerText,
        );
        final red = palette.kapyRed.withValues(alpha: KapyTheme.tintDanger);
        expect(delete.style!.backgroundColor!.resolve({}), red);
        expect(
          delete.style!.backgroundColor!.resolve({WidgetState.hovered}),
          Color.alphaBlend(
            palette.kapyRed.withValues(alpha: KapyTheme.fillHover),
            red,
          ),
        );
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

      testWidgets('on View all by the Pinned heading', (tester) async {
        await pump(
          tester,
          brightness,
          (context) => ColoredBox(
            color: context.palette.sidebarColor,
            child: Center(
              child: ViewAllLink(
                key: const ValueKey('view-all'),
                count: 9,
                onPressed: _noop,
              ),
            ),
          ),
        );
        final link = find.byKey(const ValueKey('view-all'));
        Color ink() => tester
            .widget<Text>(
              find.descendant(of: link, matching: find.text('View all')),
            )
            .style!
            .color!;
        final rest = ink();
        await hoverOver(tester, link);
        expect(ink(), apartFrom(rest));
        expect(
          ink(),
          sameAs(tester.element(find.byType(Scaffold)).palette.textPrimary),
        );
      }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
    });
  }
}
