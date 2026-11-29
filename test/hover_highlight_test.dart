import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/context_menu.dart';
import 'package:kapy_notes/ui/editor/editor_context_menu.dart';
import 'package:kapy_notes/ui/floating_surface.dart';
import 'package:material_ui/material_ui.dart';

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
          (context) => PopupMenuButton<String>(
            key: const ValueKey('open'),
            itemBuilder: (_) => const [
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
    });
  }
}
