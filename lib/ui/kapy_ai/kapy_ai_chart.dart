import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/answer_markdown.dart';
import '../../core/theme.dart';

/// A chart an answer wrote as a table of labels and numbers
/// (`:::chart bar|line|pie Title`), drawn by the app in quiet greys, with
/// the largest number a shade darker than the rest. Every label and number
/// is words, so it can be selected and copied, and a screen reader hears the
/// title and each label with its number.
///
/// While the answer is still writing it ([AnswerChart.open]) it is a frame
/// of a fixed height under its title, which fills in once the chart is
/// whole, so rows arriving never move what is below.
class KapyAiChart extends StatelessWidget {
  const KapyAiChart(this.chart, {super.key});

  final AnswerChart chart;

  /// How tall the frame is while the chart is being written.
  static const double openHeight = 160;

  /// How tall a pie's drawing is.
  static const double plotHeight = 140;

  /// How tall a line chart's drawing is: short, since it starts from zero
  /// and its points mostly sit high.
  static const double linePlotHeight = 96;

  /// How far the lighter marks stand from the ground they are drawn on, at
  /// least, in the dark.
  static const double markContrast = 3;

  /// The signs a header or a title can give for a column of amounts.
  static final _currency = RegExp(r'[₹$€£¥₩₽₺₫₦₱]');

  /// The `i`th number as the answer wrote it, or as the app writes it where
  /// that isn't known, with the currency sign the header or title shows when
  /// the number has none of its own.
  String amount(int i) {
    final written = chart.written.elementAtOrNull(i)?.trim() ?? '';
    final shown = written.isEmpty ? answerNumber(chart.values[i]) : written;
    if (shown.contains(_currency) || shown.contains('%')) return shown;
    final said = {
      for (final match in _currency.allMatches(
        [chart.header.elementAtOrNull(1) ?? '', chart.title].join(' '),
      ))
        match[0]!,
    };
    return said.length == 1 ? '${said.single}$shown' : shown;
  }

  /// What a screen reader says for it: the title, then each label and its
  /// number.
  String get spoken => [
    if (chart.title.isNotEmpty) chart.title,
    for (final (i, label) in chart.labels.indexed)
      '${plainInline(label)}, ${amount(i)}',
  ].join('. ');

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final titleStyle = ladder(
      TextRole.title.inColor(palette.textHeading, line: 22),
      AppWeight.medium,
    )!;
    final title = chart.title.isEmpty
        ? null
        : Text(plainInline(chart.title), style: titleStyle);
    if (chart.open) {
      return Column(
        key: const ValueKey('kapy-ai-chart-open'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // The title can come on the line after the marker; its room is
          // kept from the start.
          SizedBox(
            height: (titleStyle.height ?? 1) * (titleStyle.fontSize ?? 15),
            child: title ?? const SizedBox(),
          ),
          const SizedBox(height: 8),
          Container(
            height: openHeight,
            decoration: BoxDecoration(
              color: palette.codePanel,
              border: Border.all(color: palette.controlBorder),
              borderRadius: BorderRadius.circular(AppRadii.group),
            ),
          ),
        ],
      );
    }
    final strong = palette.textTertiary;
    final soft = palette.brightness == Brightness.dark
        ? standingOut(
            palette.textDivider,
            toward: strong,
            on: [
              palette.sidebarBackground,
              palette.editorBackground,
              palette.cardBackground,
            ],
          )
        : palette.textDivider;
    final drawing = switch (chart.kind) {
      AnswerChartKind.bar => _Bars(this, strong: strong, soft: soft),
      AnswerChartKind.line => _Line(this, strong: strong, soft: soft),
      AnswerChartKind.pie => _Pie(this, strong: strong, soft: soft),
    };
    return Semantics(
      container: true,
      label: spoken,
      excludeSemantics: true,
      child: Column(
        key: ValueKey('kapy-ai-chart-${chart.kind.name}'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null) ...[title, const SizedBox(height: 8)],
          drawing,
        ],
      ),
    );
  }
}

/// How far [a] and [b] stand apart, as WCAG measures it: 1 to 21.
double contrastOf(Color a, Color b) {
  final x = a.computeLuminance();
  final y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// [mark] moved [toward] another of the palette's inks, in whole steps,
/// only as far as it takes to stand at [KapyAiChart.markContrast] from each
/// ground in [on].
@visibleForTesting
Color standingOut(
  Color mark, {
  required Color toward,
  required List<Color> on,
}) {
  for (var step = 0; step <= 20; step++) {
    final shade = Color.lerp(mark, toward, step / 20)!;
    if (on.every(
      (ground) => contrastOf(shade, ground) >= KapyAiChart.markContrast,
    )) {
      return shade;
    }
  }
  return toward;
}

/// A label's words, a step quieter than the answer.
TextStyle _labelStyle(CalcPalette palette) =>
    TextRole.body.inColor(palette.textSecondary, line: 16);

/// A number's, in the answer's ink and lined up.
TextStyle _amountStyle(CalcPalette palette) =>
    TextRole.body.inColor(palette.textPrimary, line: 16, tabular: true);

double _widest(BuildContext context, Iterable<String> words, TextStyle style) {
  final scaler = MediaQuery.textScalerOf(context);
  var most = 0.0;
  for (final word in words) {
    final painter = TextPainter(
      text: TextSpan(text: word, style: style),
      textDirection: TextDirection.ltr,
      textScaler: scaler,
      maxLines: 1,
    )..layout();
    most = math.max(most, painter.width);
    painter.dispose();
  }
  return most.ceilToDouble();
}

/// Bars across: the label, the bar, and its number just after it.
class _Bars extends StatelessWidget {
  const _Bars(this.chart, {required this.strong, required this.soft});

  final KapyAiChart chart;
  final Color strong;
  final Color soft;

  static const double _gap = 12;
  static const double _longest = 360;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final labelStyle = _labelStyle(palette);
    final amountStyle = _amountStyle(palette);
    final values = chart.chart.values;
    final most = values.fold(0.0, math.max);
    final labels = [for (final label in chart.chart.labels) plainInline(label)];
    final amounts = [for (var i = 0; i < values.length; i++) chart.amount(i)];
    return LayoutBuilder(
      builder: (context, box) {
        final width = box.maxWidth;
        final labelWidth = math.min(
          _widest(context, labels, labelStyle),
          math.max(100.0, width * 0.32),
        );
        final amountWidth = _widest(context, amounts, amountStyle);
        final track = math.max(
          0.0,
          math.min(_longest, width - labelWidth - amountWidth - 2 * _gap),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 8,
          children: [
            for (final (i, value) in values.indexed)
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 26),
                child: Row(
                  children: [
                    SizedBox(
                      width: labelWidth,
                      child: Text(labels[i], style: labelStyle),
                    ),
                    const SizedBox(width: _gap),
                    if (value > 0 && most > 0) ...[
                      Container(
                        key: ValueKey('kapy-ai-chart-bar-$i'),
                        width: math.max(4.0, track * value / most),
                        height: 14,
                        decoration: BoxDecoration(
                          color: value == most ? strong : soft,
                          borderRadius: BorderRadius.circular(AppRadii.small),
                        ),
                      ),
                      const SizedBox(width: _gap),
                    ],
                    Flexible(child: Text(amounts[i], style: amountStyle)),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// A line through each number in order, its labels under it, and its
/// numbers over the points where there is room for them, and otherwise over
/// the largest and the last.
class _Line extends StatelessWidget {
  const _Line(this.chart, {required this.strong, required this.soft});

  final KapyAiChart chart;
  final Color strong;
  final Color soft;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final values = chart.chart.values;
    final labels = [for (final label in chart.chart.labels) plainInline(label)];
    final amounts = [for (var i = 0; i < values.length; i++) chart.amount(i)];
    final labelStyle = TextRole.secondary.inColor(
      palette.textSecondary,
      line: 16,
    );
    final amountStyle = TextRole.secondary.inColor(
      palette.textPrimary,
      line: 16,
      tabular: true,
    );
    final most = values.fold(-double.infinity, math.max);
    final mostAt = values.indexOf(most);
    return LayoutBuilder(
      builder: (context, box) {
        final n = values.length;
        final column = box.maxWidth / math.max(1, n);
        final amountRoom = _widest(context, amounts, amountStyle) + 8;
        final labelRoom = _widest(context, labels, labelStyle) + 8;
        final everyAmount = column >= amountRoom;
        final step = math.max(1, (labelRoom / column).ceil());
        final points = _LinePainter.points(
          values,
          Size(box.maxWidth, KapyAiChart.linePlotHeight),
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: KapyAiChart.linePlotHeight,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: CustomPaint(
                      key: const ValueKey('kapy-ai-chart-line-plot'),
                      painter: _LinePainter(
                        values,
                        line: strong,
                        dot: soft,
                        most: strong,
                        base: palette.separator,
                      ),
                    ),
                  ),
                  for (var i = 0; i < n; i++)
                    if (everyAmount || i == mostAt || i == n - 1)
                      Positioned(
                        left: (points[i].dx - amountRoom / 2).clamp(
                          0.0,
                          math.max(0.0, box.maxWidth - amountRoom),
                        ),
                        width: amountRoom,
                        top: points[i].dy - 24,
                        child: Text(
                          amounts[i],
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.visible,
                          style: amountStyle,
                        ),
                      ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                for (var i = 0; i < n; i++)
                  Expanded(
                    child: Text(
                      i % step == 0 || (i == n - 1 && (n - 1) % step != 0)
                          ? labels[i]
                          : '',
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.visible,
                      style: labelStyle,
                    ),
                  ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _LinePainter extends CustomPainter {
  const _LinePainter(
    this.values, {
    required this.line,
    required this.dot,
    required this.most,
    required this.base,
  });

  final List<double> values;
  final Color line;
  final Color dot;
  final Color most;
  final Color base;

  /// Room over the highest point for its number.
  static const double _top = 26;
  static const double _bottom = 6;

  /// Where each of [values] sits in [size]: across, the middle of its own
  /// column, so it is over its label; up, from zero or the lowest number.
  static List<Offset> points(List<double> values, Size size) {
    if (values.isEmpty) return const [];
    final high = values.fold(0.0, math.max);
    final low = values.fold(0.0, math.min);
    final span = high - low == 0 ? 1.0 : high - low;
    final column = size.width / values.length;
    final room = size.height - _top - _bottom;
    return [
      for (final (i, value) in values.indexed)
        Offset(column * (i + 0.5), _top + room * (1 - (value - low) / span)),
    ];
  }

  @override
  void paint(Canvas canvas, Size size) {
    final at = points(values, size);
    if (at.isEmpty) return;
    final high = values.fold(0.0, math.max);
    final low = values.fold(0.0, math.min);
    final span = high - low == 0 ? 1.0 : high - low;
    final zero = _top + (size.height - _top - _bottom) * (1 - (0 - low) / span);
    canvas.drawLine(
      Offset(0, zero),
      Offset(size.width, zero),
      Paint()
        ..color = base
        ..strokeWidth = 1,
    );
    final path = Path()..moveTo(at.first.dx, at.first.dy);
    for (final point in at.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = line
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
    final largest = values.fold(-double.infinity, math.max);
    for (final (i, point) in at.indexed) {
      final top = values[i] == largest;
      canvas.drawCircle(point, top ? 4.5 : 3.5, Paint()..color = line);
      if (!top) canvas.drawCircle(point, 2, Paint()..color = dot);
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) =>
      !listEquals(old.values, values) ||
      old.line != line ||
      old.dot != dot ||
      old.most != most ||
      old.base != base;
}

/// A ring cut into each number's share, the largest darkest, and beside it
/// (under it, where narrow) each label with its number and its share.
class _Pie extends StatelessWidget {
  const _Pie(this.chart, {required this.strong, required this.soft});

  final KapyAiChart chart;
  final Color strong;
  final Color soft;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final values = chart.chart.values;
    final total = values.fold(0.0, (sum, v) => v > 0 ? sum + v : sum);
    final order = [for (var i = 0; i < values.length; i++) i]
      ..sort((a, b) => values[b].compareTo(values[a]));
    final shades = List<Color>.filled(values.length, soft);
    for (final (rank, i) in order.indexed) {
      shades[i] = values.length < 2
          ? strong
          : Color.lerp(strong, soft, rank / (values.length - 1))!;
    }
    final percent = !chart.chart.written.any((w) => w.contains('%'));
    final labelStyle = _labelStyle(palette);
    final amountStyle = _amountStyle(palette);
    final shareStyle = TextRole.body.inColor(
      palette.textTertiary,
      line: 16,
      tabular: true,
    );
    final legend = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        for (final (i, label) in chart.chart.labels.indexed)
          Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              Container(
                key: ValueKey('kapy-ai-chart-slice-$i'),
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: shades[i],
                  borderRadius: BorderRadius.circular(AppRadii.mini),
                ),
              ),
              Flexible(child: Text(plainInline(label), style: labelStyle)),
              Text(chart.amount(i), style: amountStyle),
              if (percent && total > 0 && values[i] > 0)
                Text(
                  '${(values[i] * 100 / total).round()}%',
                  style: shareStyle,
                ),
            ],
          ),
      ],
    );
    final ring = SizedBox.square(
      dimension: KapyAiChart.plotHeight,
      child: CustomPaint(
        key: const ValueKey('kapy-ai-chart-pie-ring'),
        painter: _PiePainter(values, shades),
      ),
    );
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth < 300
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 12,
              children: [ring, legend],
            )
          : Row(
              spacing: 20,
              children: [
                ring,
                Flexible(child: legend),
              ],
            ),
    );
  }
}

class _PiePainter extends CustomPainter {
  const _PiePainter(this.values, this.shades);

  final List<double> values;
  final List<Color> shades;

  static const double _thickness = 26;

  /// The space between two shares, along the ring's middle.
  static const double _gap = 2;

  @override
  void paint(Canvas canvas, Size size) {
    final total = values.fold(0.0, (sum, v) => v > 0 ? sum + v : sum);
    if (total <= 0) return;
    final radius = size.shortestSide / 2 - _thickness / 2;
    final rect = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: radius,
    );
    final shares = values.where((v) => v > 0).length;
    final gap = shares < 2 ? 0.0 : _gap / radius;
    var start = -math.pi / 2;
    for (final (i, value) in values.indexed) {
      if (value <= 0) continue;
      final sweep = value / total * 2 * math.pi;
      if (sweep > gap) {
        canvas.drawArc(
          rect,
          start + gap / 2,
          sweep - gap,
          false,
          Paint()
            ..color = shades[i]
            ..style = PaintingStyle.stroke
            ..strokeWidth = _thickness,
        );
      }
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_PiePainter old) =>
      !listEquals(old.values, values) || !listEquals(old.shades, shades);
}
