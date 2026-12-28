import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Every piece of text on screen whose letters are cut, each as its words
/// and why: taller or wider than its own box, more lines than it may show,
/// a word broken across two lines, or past a clip above it. "…" at a line's
/// end is no cut, and nor is text scrolled out of sight along a scrolling
/// view; across one, it is.
List<String> cutWords(WidgetTester tester) {
  final cut = <String>[];
  for (final text in tester.allRenderObjects.whereType<RenderParagraph>()) {
    if (!text.attached || !text.hasSize || text.size.isEmpty) continue;
    final words = text.text.toPlainText().trim();
    if (words.isEmpty || _hidden(text)) continue;
    final why = _ownCut(text) ?? _clipped(text);
    if (why != null) cut.add('"$words": $why');
  }
  return cut;
}

bool _hidden(RenderObject text) {
  for (var p = text.parent; p != null; p = p.parent) {
    if ((p is RenderOffstage && p.offstage) ||
        (p is RenderOpacity && p.opacity == 0) ||
        (p is RenderAnimatedOpacity && p.opacity.value == 0)) {
      return true;
    }
  }
  return false;
}

String? _ownCut(RenderParagraph text) {
  final tall = text.getMaxIntrinsicHeight(text.size.width);
  if (tall > text.size.height + 0.5) {
    return 'its box is ${text.size.height.toStringAsFixed(1)} tall, '
        'its words ${tall.toStringAsFixed(1)}';
  }
  if (text.overflow == TextOverflow.ellipsis) return null;
  if (text.didExceedMaxLines) return 'more lines than it may show';
  if (text.overflow != TextOverflow.visible &&
      !text.softWrap &&
      text.getMaxIntrinsicWidth(double.infinity) > text.size.width + 0.5) {
    return 'wider than its box';
  }
  if (text.maxLines == 1) return null;
  final painter = TextPainter(
    text: text.text,
    textDirection: text.textDirection,
    textAlign: text.textAlign,
    textScaler: text.textScaler,
    maxLines: text.maxLines,
    locale: text.locale,
    strutStyle: text.strutStyle,
    textWidthBasis: text.textWidthBasis,
    textHeightBehavior: text.textHeightBehavior,
  )..layout(maxWidth: text.size.width + 0.01);
  final plain = text.text.toPlainText(includeSemanticsLabels: false);
  final breaks = RegExp(r'[\s\-–—/·]');
  try {
    var at = 0;
    while (at < plain.length) {
      final end = painter.getLineBoundary(TextPosition(offset: at)).end;
      if (end <= at) break;
      if (end < plain.length &&
          !breaks.hasMatch(plain[end - 1]) &&
          !breaks.hasMatch(plain[end])) {
        return 'a word broken after "${plain.substring(0, end)}"';
      }
      at = end;
    }
    return null;
  } finally {
    painter.dispose();
  }
}

String? _clipped(RenderParagraph text) {
  final tall = text.getMaxIntrinsicHeight(text.size.width);
  final rect = MatrixUtils.transformRect(
    text.getTransformTo(null),
    Offset.zero &
        Size(
          text.size.width,
          tall > text.size.height ? tall : text.size.height,
        ),
  );
  var across = false;
  for (var p = text.parent; p != null; p = p.parent) {
    if (p is RenderAbstractViewport) {
      if (_scrolls(p) == Axis.horizontal) return null;
      across = true;
    }
    final clips =
        p is RenderAbstractViewport ||
        (p is RenderClipRect && p.clipBehavior != Clip.none) ||
        (p is RenderClipRRect && p.clipBehavior != Clip.none) ||
        (p is RenderClipPath && p.clipBehavior != Clip.none) ||
        (p is RenderStack && p.clipBehavior != Clip.none) ||
        (p is RenderFlex && p.clipBehavior != Clip.none);
    if (!clips || p is! RenderBox || !p.hasSize) continue;
    final box = MatrixUtils.transformRect(
      p.getTransformTo(null),
      Offset.zero & p.size,
    );
    if ((!across && rect.top < box.top - 0.5) ||
        (!across && rect.bottom > box.bottom + 0.5) ||
        rect.left < box.left - 0.5 ||
        rect.right > box.right + 0.5) {
      return 'cut by a ${p.runtimeType} at $box, its words at $rect';
    }
  }
  return null;
}

/// The way [view] scrolls: along its axis, or for a single child, the way
/// the child outgrows it.
Axis _scrolls(RenderAbstractViewport view) {
  if (view is RenderViewportBase) return view.axis;
  var axis = Axis.vertical;
  view.visitChildren((child) {
    if (child is RenderBox &&
        view is RenderBox &&
        child.hasSize &&
        child.size.width > (view as RenderBox).size.width + 0.5) {
      axis = Axis.horizontal;
    }
  });
  return axis;
}
