import 'package:flutter/foundation.dart' show FlutterExceptionHandler;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:material_ui/material_ui.dart';

/// A screen somebody reads a page on: its size in points, the system its app
/// runs on, and the text size they set.
class TextScreen {
  const TextScreen(this.size, this.platform, this.scale);

  final Size size;
  final TargetPlatform platform;
  final double scale;

  bool get phone =>
      platform == TargetPlatform.iOS || platform == TargetPlatform.android;

  String get name =>
      '${platform.name} ${size.width.round()}x${size.height.round()} at '
      '${(scale * 100).round()}%';

  @override
  String toString() => name;
}

/// iOS's largest text, Accessibility 5: body text at 53 points for 17.
const iosLargest = 53 / 17;

/// Android's largest font size: twice the normal size. Android 14 grows big
/// type less than that, so as a single scale this is its worst case.
const androidLargest = 2.0;

/// Phones 320, 375 and 430 points wide, at the normal size, 130%, 200%,
/// and the largest each system can set. 320 is the first iPhone SE, which
/// runs iOS 15, and an iPad's narrowest window beside another app.
final phoneScreens = [
  for (final size in const [
    Size(320, 568),
    Size(375, 667),
    Size(430, 932),
  ]) ...[
    for (final scale in const [1.0, 1.3, 2.0])
      TextScreen(size, TargetPlatform.iOS, scale),
    TextScreen(size, TargetPlatform.iOS, iosLargest),
    TextScreen(size, TargetPlatform.android, androidLargest),
  ],
];

/// A computer's two narrow windows, the smallest the app allows and its
/// default width, at 130% and 200% text.
final computerScreens = [
  for (final size in const [Size(400, 520), Size(600, 720)])
    for (final scale in const [1.3, 2.0])
      TextScreen(size, TargetPlatform.windows, scale),
];

/// Puts the test on [screen], in [brightness].
void useScreen(
  WidgetTester tester,
  TextScreen screen, {
  Brightness brightness = Brightness.light,
}) {
  AppPlatform.debugTargetPlatformOverride = screen.platform;
  addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
  tester.view
    ..physicalSize = screen.size
    ..devicePixelRatio = 1;
  tester.view.display.size = screen.size;
  addTearDown(tester.view.display.reset);
  addTearDown(tester.view.reset);
  tester.platformDispatcher
    ..textScaleFactorTestValue = screen.scale
    ..platformBrightnessTestValue = brightness;
  addTearDown(tester.platformDispatcher.clearAllTestValues);
}

/// Collects the overflows the framework reports until [stop]: each is a
/// stripe on screen and words cut under it.
class Overflows {
  Overflows() : _original = FlutterError.onError {
    addTearDown(stop);
    FlutterError.onError = (details) {
      final text = details.toString();
      if (!text.contains('overflowed by')) return _original?.call(details);
      final amount = RegExp(
        r'overflowed by [\d.]+ pixels',
      ).firstMatch(text)?[0];
      final site = RegExp(r'lib/[\w/]+\.dart:\d+:\d+').firstMatch(text)?[0];
      found.add('$amount at $site');
    };
  }

  final FlutterExceptionHandler? _original;
  final found = <String>{};

  /// Gives the framework its own handler back, as the test binding needs
  /// before a failed expectation, and says what was found.
  Set<String> stop() {
    FlutterError.onError = _original;
    return found;
  }
}

/// Every line of words under [within] that a person cannot read whole: cut
/// by its own box or a clip short of a scrolling view, past its last line,
/// broken in the middle of a word, or never in sight uncovered however each
/// scrolling view under [within] is scrolled.
///
/// Scrolls every vertical view under [scrolling], [within] unless given,
/// from its top to its end, and back to the top.
Future<List<String>> unreadable(
  WidgetTester tester,
  Finder within, {
  Finder? scrolling,
}) async {
  final problems = <String>{};
  final seen = <RenderParagraph, Set<int>>{};
  final all = <RenderParagraph>{};

  void look() {
    for (final p in _paragraphs(tester, within)) {
      all.add(p);
      final words = p.text.toPlainText().trim();
      final own = _ownCut(p);
      if (own != null) problems.add('"$words": $own');
      final lines = _lines(p);
      final toScreen = p.getTransformTo(null);
      for (final (i, line) in lines.indexed) {
        if (line.width < 0.5) {
          seen.putIfAbsent(p, () => {}).add(i);
          continue;
        }
        final rect = MatrixUtils.transformRect(
          toScreen,
          Rect.fromLTWH(
            line.left,
            line.baseline - line.ascent,
            line.width,
            line.ascent + line.descent,
          ),
        );
        final clip = _clippedBy(p, rect, tester);
        if (clip == 'across') {
          problems.add('"$words": line ${i + 1} cut across its view');
          continue;
        }
        if (clip != null) continue;
        final hits = tester.hitTestOnBinding(rect.center);
        // A text field's hint sits under its own field, which takes the tap.
        if (hits.path.any((entry) => entry.target == p) ||
            (hits.path.isNotEmpty &&
                hits.path.first.target is RenderEditable)) {
          seen.putIfAbsent(p, () => {}).add(i);
        }
      }
    }
  }

  look();
  final views = tester
      .stateList<ScrollableState>(
        find.descendant(
          of: scrolling ?? within,
          matching: find.byType(Scrollable),
        ),
      )
      .where((s) => axisDirectionToAxis(s.axisDirection) == Axis.vertical)
      .toList();
  for (final view in views) {
    final position = view.position;
    if (!position.hasContentDimensions) continue;
    final step = position.viewportDimension * 0.35;
    if (step <= 0) continue;
    for (
      var at = position.minScrollExtent;
      at < position.maxScrollExtent + step;
      at += step
    ) {
      position.jumpTo(
        at.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
      await tester.pump();
      look();
    }
    position.jumpTo(position.minScrollExtent);
    await tester.pump();
  }
  for (final p in all) {
    if (!p.attached) continue;
    final count = _lines(p).length;
    final whole = seen[p] ?? const {};
    final missing = [
      for (var i = 0; i < count; i++)
        if (!whole.contains(i)) i + 1,
    ];
    if (missing.isNotEmpty) {
      problems.add(
        '"${p.text.toPlainText().trim()}": line ${missing.join(', ')} of '
        '$count never seen whole and uncovered',
      );
    }
  }
  return problems.toList()..sort();
}

Iterable<RenderParagraph> _paragraphs(
  WidgetTester tester,
  Finder within,
) sync* {
  for (final element
      in find
          .descendant(of: within, matching: find.byType(RichText))
          .evaluate()) {
    final p = element.renderObject;
    if (p is! RenderParagraph || !p.attached || !p.hasSize) continue;
    if (p.text.toPlainText().trim().isEmpty || p.size.isEmpty) continue;
    if (_hidden(p)) continue;
    yield p;
  }
}

bool _hidden(RenderObject o) {
  for (RenderObject? p = o.parent; p != null; p = p.parent) {
    if ((p is RenderOffstage && p.offstage) ||
        (p is RenderOpacity && p.opacity == 0) ||
        (p is RenderAnimatedOpacity && p.opacity.value == 0)) {
      return true;
    }
  }
  return false;
}

/// Why [p]'s words don't fit its own box, if they don't.
String? _ownCut(RenderParagraph p) {
  final tall = p.getMaxIntrinsicHeight(p.size.width);
  if (tall > p.size.height + 0.5) {
    return 'its box is ${p.size.height.toStringAsFixed(1)} tall for '
        '${tall.toStringAsFixed(1)}';
  }
  if (p.didExceedMaxLines) return 'more lines than it may show';
  if (!p.softWrap &&
      p.getMaxIntrinsicWidth(double.infinity) > p.size.width + 0.5) {
    return 'wider than its box';
  }
  final plain = p.text.toPlainText(includeSemanticsLabels: false);
  final painter = TextPainter(
    text: p.text,
    textDirection: p.textDirection,
    textAlign: p.textAlign,
    textScaler: p.textScaler,
    maxLines: p.maxLines,
    locale: p.locale,
    strutStyle: p.strutStyle,
    textWidthBasis: p.textWidthBasis,
    textHeightBehavior: p.textHeightBehavior,
  )..layout(maxWidth: p.size.width + 0.01);
  try {
    var at = 0;
    while (at < plain.length) {
      final end = painter.getLineBoundary(TextPosition(offset: at)).end;
      if (end <= at) break;
      if (end < plain.length) {
        final breaks = RegExp(r'[\s\-–—/·]');
        if (!breaks.hasMatch(plain[end - 1]) && !breaks.hasMatch(plain[end])) {
          return 'a word broken at "${plain.substring(0, end)}|"';
        }
      }
      at = end;
    }
  } finally {
    painter.dispose();
  }
  return null;
}

/// Whether [rect], one line of [p] on screen, is out of sight: 'across' when
/// a clip short of a vertical scrolling view cuts it, which nothing mends;
/// 'along' when such a view, a clip around one, or the screen's edge does,
/// which scrolling can mend.
String? _clippedBy(RenderParagraph p, Rect rect, WidgetTester tester) {
  final screen =
      Offset.zero & tester.view.physicalSize / tester.view.devicePixelRatio;
  if (rect.left < screen.left - 0.5 || rect.right > screen.right + 0.5) {
    return 'across';
  }
  String? along;
  if (rect.top < screen.top - 0.5 || rect.bottom > screen.bottom + 0.5) {
    along = 'along';
  }
  var scrolls = false;
  for (RenderObject? o = p.parent; o != null; o = o.parent) {
    if (o is! RenderBox || !o.hasSize) continue;
    final viewport = o is RenderAbstractViewport;
    final vertical =
        viewport &&
        axisDirectionToAxis((o as dynamic).axisDirection as AxisDirection) ==
            Axis.vertical;
    final clips =
        viewport ||
        (o is RenderClipRect && o.clipBehavior != Clip.none) ||
        (o is RenderClipRRect && o.clipBehavior != Clip.none) ||
        (o is RenderClipPath && o.clipBehavior != Clip.none) ||
        (o is RenderPhysicalShape && o.clipBehavior != Clip.none) ||
        (o is RenderPhysicalModel && o.clipBehavior != Clip.none) ||
        (o is RenderStack && o.clipBehavior != Clip.none) ||
        (o is RenderFlex && o.clipBehavior != Clip.none);
    if (clips) {
      final box = MatrixUtils.transformRect(
        o.getTransformTo(null),
        Offset.zero & o.size,
      );
      if (rect.left < box.left - 0.5 || rect.right > box.right + 0.5) {
        return 'across';
      }
      if (rect.top < box.top - 0.5 || rect.bottom > box.bottom + 0.5) {
        if (!vertical && !scrolls) return 'across';
        along = 'along';
      }
    }
    if (vertical) scrolls = true;
  }
  return along;
}

/// [p]'s lines, laid out as it lays them out.
List<LineMetrics> _lines(RenderParagraph p) {
  final painter = _painter(p)
    ..layout(minWidth: p.size.width, maxWidth: p.size.width + 0.01);
  try {
    return painter.computeLineMetrics();
  } finally {
    painter.dispose();
  }
}

TextPainter _painter(RenderParagraph p) => TextPainter(
  text: p.text,
  textDirection: p.textDirection,
  textAlign: p.textAlign,
  textScaler: p.textScaler,
  maxLines: p.maxLines,
  ellipsis: p.overflow == TextOverflow.ellipsis ? '\u2026' : null,
  locale: p.locale,
  strutStyle: p.strutStyle,
  textWidthBasis: p.textWidthBasis,
  textHeightBehavior: p.textHeightBehavior,
);
