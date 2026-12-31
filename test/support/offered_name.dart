import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// The "New notebook “…”" words inside [offer], as laid out: how many lines
/// they take, whether any were cut, and that none of them is clipped by the
/// row.
({int lines, bool cut}) offeredName(WidgetTester tester, Finder offer) {
  final words = find.descendant(
    of: offer,
    matching: find.textContaining('New notebook', findRichText: true),
  );
  final paragraph = tester.renderObject<RenderParagraph>(words.first);
  final row = tester.getRect(offer);
  final box = tester.getRect(words.first);
  expect(box.top, greaterThanOrEqualTo(row.top), reason: 'clipped above');
  expect(box.bottom, lessThanOrEqualTo(row.bottom), reason: 'clipped below');
  final lineBoxes = paragraph.getBoxesForSelection(
    TextSelection(
      baseOffset: 0,
      extentOffset: paragraph.text.toPlainText().length,
    ),
  );
  return (
    lines: {for (final each in lineBoxes) each.top}.length,
    cut: paragraph.didExceedMaxLines,
  );
}
