import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:material_ui/material_ui.dart';

import 'golden_test.dart' show goldenFolders, goldenNotes, pumpForGolden;
import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);

  for (final size in const [Size(1280, 800), Size(400, 800)]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        "a note row's menu and its Move to folder… list open inside the "
        'notes list and leave the row uncovered, ${size.width.toInt()} wide, '
        '${brightness.name}',
        (tester) async {
          await pumpForGolden(
            tester,
            size: size,
            brightness: brightness,
            withNote: false,
            platform: TargetPlatform.linux,
          );
          goldenFolders.create('Work');
          for (var i = 0; i < 20; i++) {
            goldenNotes.create(body: 'Note number $i');
          }
          await tester.pumpAndSettle();
          if (size.width < 500) {
            await tester.tap(find.byKey(const ValueKey('page-show-list')));
            await tester.pumpAndSettle();
          }
          final pane = tester.getRect(find.byType(Sidebar));
          expect(pane.left, greaterThan(0), reason: 'the rail is at its left');

          final listBottom = tester
              .getRect(find.byKey(const ValueKey('sidebar-note-list')))
              .bottom;
          final rows = [
            for (final row in find.byType(NoteRow).evaluate())
              tester.getRect(find.byWidget(row.widget)),
          ].where((row) => row.bottom <= listBottom).toList();
          final first = rows.first;
          final last = rows.last;

          Future<void> expectClear(Offset click, Rect row) async {
            final reason = 'a click at $click on the row $row';
            await tester.tapAt(
              click,
              buttons: kSecondaryButton,
              kind: PointerDeviceKind.mouse,
            );
            await tester.pumpAndSettle();
            final menu = tester.getRect(
              find.byKey(const ValueKey('kapy-context-menu')),
            );
            expect(pane.intersect(menu), menu, reason: reason);
            expect(menu.overlaps(row), isFalse, reason: reason);

            await tester.tap(
              find.byWidgetPredicate(
                (widget) =>
                    widget.key is ValueKey &&
                    (widget.key! as ValueKey).value.toString().startsWith(
                      'folder-note-',
                    ),
              ),
            );
            await tester.pumpAndSettle();
            final picker = tester.getRect(
              find.byKey(const ValueKey('folder-picker')),
            );
            expect(pane.intersect(picker), picker, reason: reason);
            expect(picker.overlaps(row), isFalse, reason: reason);
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            await tester.pumpAndSettle();
          }

          for (final row in [first, last]) {
            for (final x in [8.0, row.width / 2, row.width - 8]) {
              await expectClear(Offset(row.left + x, row.center.dy), row);
            }
          }
        },
      );
    }
  }

  testWidgets('a row near the bottom opens its menu above it, and a row near '
      'the top opens it below', (tester) async {
    await pumpForGolden(
      tester,
      size: const Size(1280, 800),
      brightness: Brightness.light,
      withNote: false,
      platform: TargetPlatform.linux,
    );
    for (var i = 0; i < 20; i++) {
      goldenNotes.create(body: 'Note number $i');
    }
    await tester.pumpAndSettle();
    final listBottom = tester
        .getRect(find.byKey(const ValueKey('sidebar-note-list')))
        .bottom;
    final rows = [
      for (final row in find.byType(NoteRow).evaluate())
        tester.getRect(find.byWidget(row.widget)),
    ].where((row) => row.bottom <= listBottom).toList();

    Future<Rect> menuAt(Rect row) async {
      await tester.tapAt(
        row.center,
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      final menu = tester.getRect(
        find.byKey(const ValueKey('kapy-context-menu')),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      return menu;
    }

    expect(
      (await menuAt(rows.first)).top,
      greaterThanOrEqualTo(rows.first.bottom),
    );
    expect((await menuAt(rows.last)).bottom, lessThanOrEqualTo(rows.last.top));
  });
}
