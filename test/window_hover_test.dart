import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/ui/folders_ui.dart';
import 'package:kapy_notes/ui/spaces_rail.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

Widget light(Widget child) => MaterialApp(
  theme: KapyTheme.light(),
  home: Material(
    child: Align(alignment: Alignment.topLeft, child: child),
  ),
);

void main() {
  setUpAll(loadTestFonts);
  setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  final palette = KapyTheme.lightPalette;

  test('the window has its own hover, apart from the card hover', () {
    expect(palette.windowHover, isNot(palette.hover));
    expect(palette.windowHover, isNot(palette.sidebarBackground));
  });

  testWidgets('a rail space under the pointer takes the window hover', (
    tester,
  ) async {
    await tester.pumpWidget(
      light(
        SizedBox(
          height: 760,
          child: SpacesRail(
            space: LibrarySpace.notes,
            onSelected: (_) {},
            onSettingsPressed: () {},
          ),
        ),
      ),
    );
    final drawings = find.byKey(const ValueKey('rail-drawings'));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: tester.getCenter(drawings));
    await tester.pumpAndSettle();
    final tile = tester.widget<AnimatedContainer>(
      find.descendant(of: drawings, matching: find.byType(AnimatedContainer)),
    );
    expect((tile.decoration! as BoxDecoration).color, palette.windowHover);
  });

  testWidgets('a hovered note in the sidebar tree takes the window hover', (
    tester,
  ) async {
    final now = DateTime(2026, 11, 30);
    await tester.pumpWidget(
      light(
        SizedBox(
          width: 240,
          child: TreeNoteFace(
            note: Note(id: 'n', body: 'Trip', createdAt: now, updatedAt: now),
            line: null,
            inset: 8,
            selected: false,
            hovering: true,
          ),
        ),
      ),
    );
    final face = tester.widget<Container>(
      find
          .descendant(
            of: find.byType(TreeNoteFace),
            matching: find.byType(Container),
          )
          .first,
    );
    expect((face.decoration! as BoxDecoration).color, palette.windowHover);
  });
}
