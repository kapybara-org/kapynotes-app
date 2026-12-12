import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ui/context_menu.dart';
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:kapy_notes/ui/spaces_rail.dart';
import 'package:kapy_notes/ui/window_pane.dart';
import 'package:material_ui/material_ui.dart';

import 'golden_test.dart' show goldenFolders, goldenNotes, pumpForGolden;
import 'test_fonts.dart';

void main() {
  setUpAll(loadTestFonts);

  for (final size in const [Size(1280, 800), Size(400, 800)]) {
    for (final brightness in Brightness.values) {
      testWidgets(
        "a note row's menu opens inside the notes list and its Move to "
        'folder… list beside it, inside the window, and neither covers the '
        'row, ${size.width.toInt()} wide, ${brightness.name}',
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
            expect(
              tester.getRect(find.byKey(const ValueKey('kapy-context-menu'))),
              menu,
              reason: '$reason: the menu stays open under its list',
            );
            expect(
              (Offset.zero & size).intersect(picker),
              picker,
              reason: reason,
            );
            // Beside the menu, or where the window has no room for both,
            // over it but never in its place.
            expect(
              math.max(picker.left - menu.left, menu.right - picker.right),
              size.width < 500
                  ? greaterThanOrEqualTo(PopoverAtSpot.besidePeek)
                  : greaterThanOrEqualTo(menu.width),
              reason: '$reason: the list $picker beside the menu $menu',
            );
            expect(picker.overlaps(row), isFalse, reason: reason);
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            await tester.pumpAndSettle();
            expect(find.byKey(const ValueKey('folder-picker')), findsNothing);
            await tester.sendKeyEvent(LogicalKeyboardKey.escape);
            await tester.pumpAndSettle();
            expect(
              find.byKey(const ValueKey('kapy-context-menu')),
              findsNothing,
              reason: '$reason: esc came back to the menu, and esc closes it',
            );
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

  testWidgets("at 400 wide the page's More menu and its Move to folder… list, "
      "and a right-click in the note, keep off the spaces rail (KAP-743)", (
    tester,
  ) async {
    await pumpForGolden(
      tester,
      size: const Size(400, 800),
      brightness: Brightness.light,
      platform: TargetPlatform.linux,
    );
    goldenFolders.create('Work');
    await tester.pumpAndSettle();
    // The rail stands in the inset pane, in from the window's edge.
    final rail = tester.getRect(find.byType(SpacesRail));
    expect(rail.left, WindowPane.inset);

    await tester.tap(find.byKey(const ValueKey('page-more')));
    await tester.pumpAndSettle();
    final menu = tester.getRect(
      find.byKey(const ValueKey('kapy-context-menu')),
    );
    expect(menu.left, greaterThanOrEqualTo(rail.right));
    await tester.tap(find.byKey(const ValueKey('page-more-folder')));
    await tester.pumpAndSettle();
    final picker = tester.getRect(find.byKey(const ValueKey('folder-picker')));
    expect(picker.left, greaterThanOrEqualTo(rail.right), reason: '$picker');
    expect(picker.right, lessThanOrEqualTo(400));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    for (final x in [120.0, 200.0, 260.0, 300.0, 380.0]) {
      await tester.tapAt(
        Offset(x, 300),
        buttons: kSecondaryButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      final shown = find.byKey(const ValueKey('kapy-context-menu'));
      if (shown.evaluate().isEmpty) continue;
      final box = tester.getRect(shown);
      expect(
        box.left,
        greaterThanOrEqualTo(rail.right),
        reason: 'a click at x $x opened $box',
      );
      expect(box.right, lessThanOrEqualTo(400));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
    }
  });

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
