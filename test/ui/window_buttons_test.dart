import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart' show HugeIcon;
import 'package:kapy_notes/core/window_chrome.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/ui/chrome_capsule.dart' show ChromeCapsule;
import 'package:kapy_notes/ui/split_view.dart' show PageStart;
import 'package:kapy_notes/ui/window_pane.dart';
import 'package:material_ui/material_ui.dart';

import '../golden_test.dart' show goldenPrefs, pumpForGolden;
import '../test_fonts.dart';
import 'calendar_harness.dart';

/// The room the Mac's close, minimise and zoom buttons take, where macOS
/// draws them over the window, and 8 more all round: nothing of ours may
/// come into it.
Rect _keepClear() {
  final middle = WindowChrome.rowMiddle.value;
  return Rect.fromLTRB(
    WindowChrome.buttonsLeft,
    middle - WindowChrome.buttonSize / 2,
    WindowChrome.buttonsEnd,
    middle + WindowChrome.buttonSize / 2,
  ).inflate(8);
}

/// Every word, icon, picture, button and card edge on screen.
final _ours = find.byWidgetPredicate(
  (widget) =>
      widget is RichText ||
      widget is HugeIcon ||
      widget is RawImage ||
      widget is WindowPane ||
      widget is ChromeCapsule ||
      widget is ButtonStyleButton ||
      widget is InkWell,
);

/// Where [box] shows on screen: inside every clip above it, such as a
/// scrolling list's, which lays out more than it shows. Null where none of
/// it shows.
Rect? _shown(RenderBox box) {
  var rect = MatrixUtils.transformRect(
    box.getTransformTo(null),
    Offset.zero & box.size,
  );
  RenderObject child = box;
  for (var parent = box.parent; parent != null; parent = parent.parent) {
    final clip = parent.describeApproximatePaintClip(child);
    if (clip != null) {
      rect = rect.intersect(
        MatrixUtils.transformRect(parent.getTransformTo(null), clip),
      );
      if (rect.isEmpty) return null;
    }
    child = parent;
  }
  return rect;
}

void _expectClear(WidgetTester tester, String where) {
  final keepClear = _keepClear();
  var looked = 0;
  for (final element in _ours.evaluate()) {
    final box = element.renderObject;
    if (box is! RenderBox || !box.attached || !box.hasSize) continue;
    if (box.size.isEmpty) continue;
    final rect = _shown(box);
    if (rect == null) continue;
    looked++;
    expect(
      rect.overlaps(keepClear),
      isFalse,
      reason:
          '${switch (element.widget) {
            final RichText words => words.text.toPlainText(),
            final other => other.toStringShort(),
          }} at $rect comes within 8 of '
          "the window's buttons, $keepClear, $where",
    );
  }
  expect(looked, greaterThan(10), reason: 'the page is on screen, $where');
}

void main() {
  setUpAll(loadTestFonts);

  for (final space in const [
    'notes',
    'notebooks',
    'tasks',
    'calendar',
    'drawings',
  ]) {
    for (final scale in const [1.0, 1.5, 2.0]) {
      for (final (name, window) in const [
        ('a wide window', Size(1280, 800)),
        ('the smallest window', Size(400, 520)),
      ]) {
        testWidgets('on a Mac, nothing of ours comes within 8 of the window '
            'buttons in $space, the list open or hidden, at ${scale}x text '
            'in $name', (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final source = await boardSource(tester);
          await pumpForGolden(
            tester,
            size: window,
            brightness: Brightness.dark,
            platform: TargetPlatform.macOS,
            withTasks: true,
            calendars: source,
          );
          await tester.pumpAndSettle();
          // The buttons sit on the row's middle line, lower as it grows.
          expect(
            WindowChrome.rowMiddle.value,
            moreOrLessEquals(WindowChrome.buttonsMiddle * scale.clamp(1, 1.4)),
          );
          final item = find.byKey(ValueKey('rail-$space'));
          if (!goldenPrefs.sidebarVisible) {
            goldenPrefs.toggleSidebar();
            await tester.pumpAndSettle();
          }
          await tester.tap(item);
          await tester.pumpAndSettle();
          for (final shown in [true, false]) {
            if (goldenPrefs.sidebarVisible != shown) {
              goldenPrefs.toggleSidebar();
              await tester.pumpAndSettle();
            }
            _expectClear(tester, 'with the list ${shown ? 'open' : 'hidden'}');
            if (space == 'notes') {
              expect(
                find.byKey(const ValueKey('day-strip-date')),
                findsOneWidget,
                reason: 'the date is on screen to be looked at',
              );
            }
          }
        });
      }
    }
  }

  // The date leads the row after the way to the list and New (Sanjay, 27
  // Dec): over the list's pane while it is open, short of the note's edge
  // so the tabs still start over the note, and shorter as the list
  // narrows. Where even its shortest form passes the note's edge, it still
  // leads, and the tabs give way past it (KAP-1058).
  for (final scale in const [1.0, 1.5, 2.0]) {
    testWidgets('on a Mac the date over the list keeps 8 from the window '
        'buttons and short of the note, at every width of the list, at '
        '${scale}x text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpForGolden(
        tester,
        size: const Size(1280, 800),
        brightness: Brightness.dark,
        platform: TargetPlatform.macOS,
      );
      await tester.pumpAndSettle();
      final date = find.byKey(const ValueKey('day-strip-date'));
      final forms = <String>{};
      for (
        var width = LayoutPrefs.maxSidebarWidth;
        width >= LayoutPrefs.minSidebarWidth;
        width -= 10
      ) {
        goldenPrefs.sidebarWidth = width;
        await tester.pumpAndSettle();
        _expectClear(tester, 'with the list $width wide');
        expect(date, findsOneWidget);
        final noteEdge = PageStart.of(tester.element(date));
        final rect = tester.getRect(date);
        final tab = tester.getRect(
          find
              .byWidgetPredicate(
                (w) =>
                    w.key is ValueKey<String> &&
                    (w.key! as ValueKey<String>).value.startsWith(
                      'note-tab-',
                    ) &&
                    !(w.key! as ValueKey<String>).value.startsWith(
                      'note-tab-l',
                    ),
              )
              .first,
        );
        final back = find.byKey(const ValueKey('day-strip-back'));
        expect(
          rect.left,
          greaterThan(
            tester.getRect(find.byKey(const ValueKey('page-new'))).right,
          ),
          reason: 'the date leads with the list $width wide',
        );
        expect(
          tab.left,
          greaterThan(rect.right),
          reason: 'the tabs start past the date with the list $width wide',
        );
        if (rect.right <= noteEdge) {
          expect(
            tab.left,
            greaterThanOrEqualTo(noteEdge),
            reason: 'the tabs start over the note with the list $width wide',
          );
        } else {
          forms.add('past the note');
        }
        forms.add(back.evaluate().isEmpty ? 'day' : 'arrows');
        // The arrows never stand without the date between them.
        if (back.evaluate().isNotEmpty) {
          expect(tester.getRect(back).right, lessThanOrEqualTo(rect.left));
          expect(
            tester
                .getRect(find.byKey(const ValueKey('day-strip-forward')))
                .left,
            greaterThanOrEqualTo(rect.right),
          );
        }
      }
      expect(forms, containsAll(['arrows', 'day', 'past the note']));
    });
  }
}
