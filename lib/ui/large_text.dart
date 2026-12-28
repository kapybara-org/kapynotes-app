import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

/// What the person's text size does to type larger than body text: it grows
/// by no more than body text grows, the way Dynamic Type grows a large title
/// less than body. Null at the normal size or smaller, so the type is left
/// as it is.
TextScaler? displayTextScaler(BuildContext context) {
  final device = MediaQuery.textScalerOf(context);
  return device.scale(_DisplayTextScaler.body) <= _DisplayTextScaler.body
      ? null
      : _DisplayTextScaler(device);
}

final class _DisplayTextScaler extends TextScaler {
  const _DisplayTextScaler(this.device);

  static const body = 17.0;

  final TextScaler device;

  @override
  double scale(double fontSize) {
    final full = device.scale(fontSize);
    if (fontSize <= body) return full;
    return math.min(full, fontSize + device.scale(body) - body);
  }

  @override
  double get textScaleFactor => scale(1);

  @override
  bool operator ==(Object other) =>
      other is _DisplayTextScaler && other.device == device;

  @override
  int get hashCode => device.hashCode;
}

/// How wide [text] is set in [style] here: on one line, or with [words],
/// its widest word, the least room it can wrap into without breaking one.
double textWidth(
  BuildContext context,
  String text,
  TextStyle? style, {
  bool words = false,
  TextScaler? scaler,
}) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: DefaultTextStyle.of(context).style.merge(style),
    ),
    textDirection: Directionality.of(context),
    textScaler: scaler ?? MediaQuery.textScalerOf(context),
    locale: Localizations.maybeLocaleOf(context),
  )..layout();
  try {
    return words ? painter.minIntrinsicWidth : painter.maxIntrinsicWidth;
  } finally {
    painter.dispose();
  }
}

/// How tall one line of [style] is here.
double lineHeight(BuildContext context, TextStyle? style) {
  final painter = TextPainter(
    text: TextSpan(
      text: 'Kp',
      style: DefaultTextStyle.of(context).style.merge(style),
    ),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  try {
    return painter.height;
  } finally {
    painter.dispose();
  }
}

/// The room across that the theme's filled buttons keep around their words.
EdgeInsets filledButtonPadding(BuildContext context) =>
    (FilledButtonTheme.of(context).style?.padding?.resolve(const {}) ??
            const EdgeInsets.symmetric(horizontal: 24))
        .resolve(Directionality.of(context));

/// The room across that the theme's text buttons keep around their words.
EdgeInsets textButtonPadding(BuildContext context) =>
    (TextButtonTheme.of(context).style?.padding?.resolve(const {}) ??
            const EdgeInsets.symmetric(horizontal: 12))
        .resolve(Directionality.of(context));

/// Whether the person's text size is larger than the normal one: then words
/// wrap onto as many lines as they need, rather than stopping at "…".
bool textEnlarged(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(14) > 14;

/// Whether the person's text size is one of the accessibility sizes, past
/// iOS's largest standard one (about 135%): then what sits beside words goes
/// under them.
bool accessibilityTextSize(BuildContext context) =>
    MediaQuery.textScalerOf(context).scale(17) > 17 * 1.35;

/// The person's text size for [text] in [style], made smaller only as far
/// as its widest word needs to fit [width]: at the accessibility sizes one
/// long word can be wider than a narrow screen, and it shrinks rather than
/// breaks.
TextScaler wholeWordScaler(
  BuildContext context,
  String text,
  TextStyle? style,
  double width, {
  TextScaler? scaler,
}) {
  final device = scaler ?? MediaQuery.textScalerOf(context);
  if (!width.isFinite) return device;
  var by = 1.0;
  var fitted = device;
  for (var tries = 0; tries < 6; tries++) {
    final widest = textWidth(context, text, style, words: true, scaler: fitted);
    if (widest <= width) break;
    by *= width / widest * 0.99;
    fitted = _ShrunkTextScaler(device, by);
  }
  return fitted;
}

final class _ShrunkTextScaler extends TextScaler {
  const _ShrunkTextScaler(this.device, this.by);

  final TextScaler device;
  final double by;

  @override
  double scale(double fontSize) => device.scale(fontSize) * by;

  @override
  double get textScaleFactor => scale(1);

  @override
  bool operator ==(Object other) =>
      other is _ShrunkTextScaler && other.device == device && other.by == by;

  @override
  int get hashCode => Object.hash(device, by);
}

/// [text] as a [Text] that, at the accessibility sizes, shrinks only as far
/// as its widest word needs to fit its width (see [wholeWordScaler]), and
/// is a plain [Text] at every other size.
class WholeWordText extends StatelessWidget {
  const WholeWordText(
    this.text, {
    super.key,
    this.style,
    this.textAlign,
    this.textScaler,
  });

  final String text;
  final TextStyle? style;
  final TextAlign? textAlign;
  final TextScaler? textScaler;

  @override
  Widget build(BuildContext context) {
    if (!accessibilityTextSize(context)) {
      return Text(
        text,
        style: style,
        textAlign: textAlign,
        textScaler: textScaler,
      );
    }
    final device = textScaler ?? MediaQuery.textScalerOf(context);
    return _WordFit(
      text: text,
      style: DefaultTextStyle.of(context).style.merge(style),
      scaler: device,
      direction: Directionality.of(context),
      builder: (context, constraints) => Text(
        text,
        style: style,
        textAlign: textAlign,
        textScaler: wholeWordScaler(
          context,
          text,
          style,
          constraints.maxWidth,
          scaler: device,
        ),
      ),
    );
  }
}

/// A [LayoutBuilder] for [WholeWordText] that can still answer how large
/// its words are, so it sits in a row or a dialog that measures them first.
class _WordFit extends ConstrainedLayoutBuilder<BoxConstraints> {
  const _WordFit({
    required this.text,
    required this.style,
    required this.scaler,
    required this.direction,
    required super.builder,
  });

  final String text;
  final TextStyle style;
  final TextScaler scaler;
  final TextDirection direction;

  @override
  _RenderWordFit createRenderObject(BuildContext context) =>
      _RenderWordFit(text, style, scaler, direction);

  @override
  void updateRenderObject(BuildContext context, _RenderWordFit renderObject) {
    renderObject
      ..text = text
      ..style = style
      ..scaler = scaler
      ..direction = direction;
  }
}

class _RenderWordFit extends RenderBox
    with
        RenderObjectWithChildMixin<RenderBox>,
        RenderObjectWithLayoutCallbackMixin,
        RenderAbstractLayoutBuilderMixin<BoxConstraints, RenderBox> {
  _RenderWordFit(this._text, this._style, this._scaler, this._direction);

  String _text;
  set text(String value) {
    if (value == _text) return;
    _text = value;
    markNeedsLayout();
  }

  TextStyle _style;
  set style(TextStyle value) {
    if (value == _style) return;
    _style = value;
    markNeedsLayout();
  }

  TextScaler _scaler;
  set scaler(TextScaler value) {
    if (value == _scaler) return;
    _scaler = value;
    markNeedsLayout();
  }

  TextDirection _direction;
  set direction(TextDirection value) {
    if (value == _direction) return;
    _direction = value;
    markNeedsLayout();
  }

  /// The words laid out as [WholeWordText] sets them in [width].
  T _measure<T>(double width, T Function(TextPainter painter) read) {
    TextPainter paint(TextScaler scaler) => TextPainter(
      text: TextSpan(text: _text, style: _style),
      textDirection: _direction,
      textScaler: scaler,
    )..layout(maxWidth: width);
    var by = 1.0;
    var painter = paint(_scaler);
    for (var tries = 0; tries < 6; tries++) {
      final widest = painter.minIntrinsicWidth;
      if (!width.isFinite || widest <= width) break;
      by *= width / widest * 0.99;
      painter.dispose();
      painter = paint(_ShrunkTextScaler(_scaler, by));
    }
    try {
      return read(painter);
    } finally {
      painter.dispose();
    }
  }

  @override
  double computeMinIntrinsicWidth(double height) =>
      _measure(double.infinity, (painter) => painter.minIntrinsicWidth);

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _measure(double.infinity, (painter) => painter.maxIntrinsicWidth);

  @override
  double computeMinIntrinsicHeight(double width) =>
      _measure(width, (painter) => painter.height);

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.constrain(
    _measure(constraints.maxWidth, (painter) => painter.size),
  );

  @override
  void performLayout() {
    runLayoutCallback();
    if (child case final child?) {
      child.layout(constraints, parentUsesSize: true);
      size = constraints.constrain(child.size);
    } else {
      size = constraints.smallest;
    }
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      child?.getDistanceToActualBaseline(baseline);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      child?.hitTest(result, position: position) ?? false;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child case final child?) context.paintChild(child, offset);
  }
}

/// [height] tall at the normal text size, as the [SizedBox] it stands in
/// for; once text is enlarged, at least [height] and as tall as [child]
/// needs.
class AtLeastHeight extends StatelessWidget {
  const AtLeastHeight({super.key, required this.height, required this.child});

  final double height;
  final Widget child;

  @override
  Widget build(BuildContext context) => textEnlarged(context)
      ? ConstrainedBox(
          constraints: BoxConstraints(minHeight: height),
          child: child,
        )
      : SizedBox(height: height, child: child);
}
