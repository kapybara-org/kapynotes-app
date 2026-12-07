import 'package:material_ui/material_ui.dart';
import 'package:path_parsing/path_parsing.dart';

/// A line drawing on the design's 24-unit grid, given as SVG path data, drawn
/// with round ends and joins. Settings' tiles and its few small marks are
/// drawn from the same paths the design uses, so they match it line for line.
@immutable
class SettingsGlyph {
  const SettingsGlyph(this.strokes, {this.fills = const [], this.weight = 1.6});

  /// Paths drawn as lines.
  final List<String> strokes;

  /// Paths filled as well as drawn, such as Appearance's half moon.
  final List<String> fills;

  /// Line width on the 24-unit grid.
  final double weight;

  SettingsGlyph withWeight(double weight) =>
      SettingsGlyph(strokes, fills: fills, weight: weight);

  /// A circle as path data, since the drawing takes paths only.
  static String circle(double cx, double cy, double r) =>
      'M${cx - r} ${cy}a$r $r 0 1 0 ${2 * r} 0a$r $r 0 1 0 ${-2 * r} 0z';

  static const back = SettingsGlyph(['m14 7-5 5 5 5'], weight: 1.8);
  static const forward = SettingsGlyph(['m10 7 5 5-5 5'], weight: 1.8);
  static const close = SettingsGlyph(['M7 7l10 10M17 7 7 17'], weight: 1.8);

  /// A row that opens a page one level in.
  static const drill = SettingsGlyph(['m10 7 5 5-5 5']);

  /// A pop-up button: up and down, as macOS draws one.
  static const popUp = SettingsGlyph([
    'm8.5 9.5 3.5-3.5 3.5 3.5M8.5 14.5l3.5 3.5 3.5-3.5',
  ]);

  /// A row that opens a page in the browser.
  static const external = SettingsGlyph(['M8 16 16 8M9.5 8H16v6.5']);

  static final search = SettingsGlyph([circle(11, 11, 6.5), 'm20 20-4-4']);

  /// Chosen, on Android's switch and segmented buttons.
  static const check = SettingsGlyph(['m6 12.5 4 4 8-9'], weight: 2);

  /// Back on Android: an arrow rather than a chevron.
  static const arrowBack = SettingsGlyph(['M19 12H5m6-6-6 6 6 6'], weight: 2);
}

/// [glyph] at [size], in [color].
class SettingsGlyphIcon extends StatelessWidget {
  const SettingsGlyphIcon(
    this.glyph, {
    super.key,
    required this.size,
    required this.color,
  });

  final SettingsGlyph glyph;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _GlyphPainter(glyph, color),
  );
}

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.glyph, this.color);

  final SettingsGlyph glyph;
  final Color color;

  static final Map<String, Path> _parsed = {};

  static Path _path(String data) => _parsed.putIfAbsent(data, () {
    final proxy = _PathProxy();
    writeSvgPathDataToPath(data, proxy);
    return proxy.path;
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24, size.height / 24);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = glyph.weight
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = color;
    for (final data in glyph.fills) {
      final path = _path(data);
      canvas.drawPath(path, Paint()..color = color);
      canvas.drawPath(path, line);
    }
    for (final data in glyph.strokes) {
      canvas.drawPath(_path(data), line);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.glyph != glyph || old.color != color;
}

class _PathProxy extends PathProxy {
  final Path path = Path();

  @override
  void moveTo(double x, double y) => path.moveTo(x, y);

  @override
  void lineTo(double x, double y) => path.lineTo(x, y);

  @override
  void cubicTo(
    double x1,
    double y1,
    double x2,
    double y2,
    double x3,
    double y3,
  ) => path.cubicTo(x1, y1, x2, y2, x3, y3);

  @override
  void close() => path.close();
}
