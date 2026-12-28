import 'package:flutter_test/flutter_test.dart';
import 'package:hugeicons/hugeicons.dart' show HugeIcon;
import 'package:kapy_notes/core/window_chrome.dart';
import 'package:kapy_notes/ui/chrome_capsule.dart' show ChromeCapsule;
import 'package:kapy_notes/ui/window_pane.dart';
import 'package:material_ui/material_ui.dart';

/// The room the Mac's close, minimise and zoom buttons take, where macOS
/// draws them over the window, and 8 more all round: nothing of ours may
/// come into it.
Rect windowButtonsKeepClear() {
  final middle = WindowChrome.rowMiddle.value;
  return Rect.fromLTRB(
    WindowChrome.buttonsLeft,
    middle - WindowChrome.buttonSize / 2,
    WindowChrome.buttonsEnd,
    middle + WindowChrome.buttonSize / 2,
  ).inflate(8);
}

/// Every word, icon, picture, button, field and card edge on screen.
final _ours = find.byWidgetPredicate(
  (widget) =>
      widget is RichText ||
      widget is EditableText ||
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
Rect? shownRect(RenderBox box) {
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

/// Expects nothing of ours on screen, or only in [within] where given, to
/// come within 8 of the Mac's window buttons, and at least [atLeast] things
/// looked at.
void expectClearOfWindowButtons(
  WidgetTester tester,
  String where, {
  Finder? within,
  int atLeast = 11,
}) {
  final keepClear = windowButtonsKeepClear();
  final ours = within == null
      ? _ours
      : find.descendant(of: within, matching: _ours);
  var looked = 0;
  for (final element in ours.evaluate()) {
    final box = element.renderObject;
    if (box is! RenderBox || !box.attached || !box.hasSize) continue;
    if (box.size.isEmpty) continue;
    final rect = shownRect(box);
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
  expect(looked, greaterThanOrEqualTo(atLeast), reason: 'on screen, $where');
}
