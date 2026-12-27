import 'package:material_ui/material_ui.dart';
import 'package:path_parsing/path_parsing.dart';

import '../core/theme.dart';

/// The single in-app rendering of the Kapy Notes brand mark.
class AppLogo extends StatelessWidget {
  const AppLogo({
    super.key,
    required this.size,
    this.excludeFromSemantics = false,
  });

  static const assetPath = 'assets/branding/kapy_notes_logo.png';

  final double size;
  final bool excludeFromSemantics;

  /// The sizes the Notebooks sidebar and About draw it at.
  static const sidebarSize = 30.0;
  static const aboutSize = 56.0;

  /// Reads the mark at those sizes, so each draws it on its first frame
  /// rather than a moment after. Each is a cache entry of its own.
  static Future<void> ready(BuildContext context) {
    final scale = MediaQuery.devicePixelRatioOf(context);
    return Future.wait([
      for (final size in const [sidebarSize, aboutSize])
        precacheImage(
          ResizeImage(
            const AssetImage(assetPath),
            width: (size * scale).ceil(),
            height: (size * scale).ceil(),
          ),
          context,
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    // Decoded at the size it is drawn. The asset is 512 px square and this
    // mark is at most a few dozen points, so a full decode would keep a
    // megabyte of pixels resident for the life of the header to paint a few
    // hundred of them. Rounded up so the sampler never upscales.
    final pixels = (size * MediaQuery.devicePixelRatioOf(context)).ceil();
    return Image.asset(
      assetPath,
      width: size,
      height: size,
      cacheWidth: pixels,
      cacheHeight: pixels,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.medium,
      isAntiAlias: true,
      excludeFromSemantics: excludeFromSemantics,
      semanticLabel: excludeFromSemantics ? null : 'Kapy Notes',
    );
  }
}

/// Horizontal brand lockup used when there is room for the full product name.
class AppWordmark extends StatelessWidget {
  const AppWordmark({
    super.key,
    required this.markSize,
    required this.fontSize,
    this.spacing = 8,
    this.textColor,
    this.excludeFromSemantics = false,
    this.mark,
  });

  static const name = 'Kapy Notes';

  final double markSize;
  final double fontSize;
  final double spacing;
  final Color? textColor;
  final bool excludeFromSemantics;

  /// Replaces only the fixed-size mark while preserving the lockup geometry.
  final Widget? mark;

  @override
  Widget build(BuildContext context) {
    final lockup = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (mark == null)
          AppLogo(size: markSize, excludeFromSemantics: true)
        else
          SizedBox.square(dimension: markSize, child: mark),
        SizedBox(width: spacing),
        Text(
          name,
          maxLines: 1,
          style: TextStyle(
            color: textColor ?? context.palette.textPrimary,
            fontSize: fontSize,
            fontWeight: AppWeight.font(AppWeight.regular),
            fontVariations: AppWeight.wght(AppWeight.regular),
            height: 1,
            letterSpacing: -0.2,
          ),
        ),
      ],
    );

    if (excludeFromSemantics) return ExcludeSemantics(child: lockup);
    return Semantics(
      label: name,
      image: true,
      child: ExcludeSemantics(child: lockup),
    );
  }
}

/// The mark alone, without its tile: the capybara head with its eyes and
/// folded corner cut out, in one colour. The spaces rail carries it on top
/// in the theme's accent (KAP-1008, A · Quiet rail). Decoration only: a
/// screen reader skips it.
class KapyMark extends StatelessWidget {
  const KapyMark({super.key, required this.width, required this.color});

  /// Across; the height follows the head's own proportion.
  final double width;
  final Color color;

  static const double _aspect = 57.5 / 76;

  static final Path _path = () {
    final proxy = _MarkPath();
    writeSvgPathDataToPath(
      'M12 48A20 20 0 0 1 21.5 30.978A6.5 6.5 0 0 1 33.766 28L66.234 28'
      'A6.5 6.5 0 0 1 78.5 30.978A20 20 0 0 1 88 48L88 60.2L71 60.2'
      'A4.8 4.8 0 0 0 66.2 65L66.2 82L32 82A20 20 0 0 1 12 62Z'
      'M71 63.8L86.2 63.8L69.8 80.2L69.8 65A1.2 1.2 0 0 1 71 63.8Z'
      'M33.8 52A4.2 5.8 0 0 0 38 57.8A4.2 5.8 0 1 0 33.8 52Z'
      'M57.8 52A4.2 5.8 0 0 0 62 57.8A4.2 5.8 0 1 0 57.8 52Z',
      proxy,
    );
    return proxy.path..fillType = PathFillType.evenOdd;
  }();

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(
      size: Size(width, (width * _aspect).roundToDouble()),
      painter: _MarkPainter(color),
    ),
  );
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / 76, size.height / 57.5)
      ..translate(-12, -24.5)
      ..drawPath(KapyMark._path, Paint()..color = color)
      ..restore();
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.color != color;
}

class _MarkPath extends PathProxy {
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
