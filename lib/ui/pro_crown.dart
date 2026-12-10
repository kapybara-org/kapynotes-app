import 'package:material_ui/material_ui.dart';
import 'package:path_parsing/path_parsing.dart';

import '../core/theme.dart';
import '../sync/account.dart';

/// Whether [account] has Pro Lifetime, which the crown and the gold say.
bool ownsPro(Account account) => account.billing?.entitlements?.isPro ?? false;

/// [line] with its first "Pro" in gold, as the account head says the plan.
TextSpan proInGold(BuildContext context, String line, TextStyle style) {
  final at = line.indexOf('Pro');
  if (at < 0) return TextSpan(text: line, style: style);
  return TextSpan(
    style: style,
    children: [
      TextSpan(text: line.substring(0, at)),
      TextSpan(
        text: 'Pro',
        style: TextStyle(color: context.palette.goldText),
      ),
      TextSpan(text: line.substring(at + 3)),
    ],
  );
}

/// Pro's crown: Hugeicons' crown filled gold, top to bottom, inside a darker
/// gold edge that holds it against white and against black.
class ProCrown extends StatelessWidget {
  const ProCrown({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _CrownPainter(context.palette.goldEdge),
  );
}

class _CrownPainter extends CustomPainter {
  const _CrownPainter(this.edge);

  final Color edge;

  static const _gold = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [Color(0xFFFFDB6E), Color(0xFFF0A80C)],
  );

  static final Path _body = () {
    final proxy = _PathProxy();
    writeSvgPathDataToPath(
      'M16.87 17.5H7.13C6.1 17.5 5.59 17.5 5.2 17.22C4.81 16.95 4.64 16.46 '
      '4.3 15.49L2.05 9.08C1.93 8.72 2.03 8.33 2.29 8.07C2.63 7.74 3.16 7.69 '
      '3.55 7.95L4.78 8.76C6.03 9.57 6.65 9.98 7.28 9.83C7.91 9.69 8.28 9.04 '
      '9.03 7.75L11.24 3.93C11.4 3.67 11.69 3.5 12 3.5C12.31 3.5 12.6 3.67 '
      '12.76 3.93L14.97 7.75C15.72 9.04 16.09 9.69 16.72 9.83C17.35 9.98 '
      '17.97 9.57 19.22 8.76L20.45 7.95C20.84 7.69 21.37 7.74 21.71 8.07C21.98 '
      '8.33 22.07 8.72 21.95 9.08L19.7 15.49C19.36 16.46 19.19 16.95 18.8 '
      '17.22C18.41 17.5 17.9 17.5 16.87 17.5Z',
      proxy,
    );
    return proxy.path;
  }();

  @override
  void paint(Canvas canvas, Size size) {
    // The crown and its base span 21 by 19 of the 24-unit grid, from (1.5,
    // 2.5); they are drawn as wide as the box and centred down it.
    final scale = size.width / 21;
    canvas.save();
    canvas.translate(0, (size.height - 19 * scale) / 2);
    canvas.scale(scale);
    canvas.translate(-1.5, -2.5);
    final shader = _gold.createShader(const Rect.fromLTRB(1.5, 3, 22.5, 21));
    canvas.drawPath(_body, Paint()..shader = shader);
    canvas.drawPath(
      _body,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..strokeJoin = StrokeJoin.round
        ..color = edge,
    );
    canvas.drawLine(
      const Offset(5, 20.5),
      const Offset(19, 20.5),
      Paint()
        ..shader = shader
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CrownPainter old) => old.edge != edge;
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

/// [child], a round face [extent] across, with the crown at its top right
/// when [pro]: a small badge cut out of the face, so it never touches the
/// sync dot at the bottom right and needs no colour behind it.
class CrownedFace extends StatelessWidget {
  const CrownedFace({
    super.key,
    required this.extent,
    required this.pro,
    required this.child,
  });

  final double extent;
  final bool pro;
  final Widget child;

  /// The badge's width for a face [extent] across.
  static double badgeFor(double extent) =>
      (extent * 0.42).roundToDouble().clamp(15, double.infinity);

  @override
  Widget build(BuildContext context) {
    if (!pro) return child;
    final badge = badgeFor(extent);
    final center = Offset(
      extent + badge * 0.22 - badge / 2,
      -badge * 0.26 + badge / 2,
    );
    return Stack(
      clipBehavior: Clip.none,
      children: [
        ClipPath(clipper: _Bite(center, badge / 2), child: child),
        Positioned(
          key: const ValueKey('pro-crown'),
          left: center.dx - badge * 0.41,
          top: center.dy - badge * 0.41,
          child: ProCrown(size: badge * 0.82),
        ),
      ],
    );
  }
}

class _Bite extends CustomClipper<Path> {
  const _Bite(this.center, this.radius);

  final Offset center;
  final double radius;

  @override
  Path getClip(Size size) => Path.combine(
    PathOperation.difference,
    Path()..addRect(Offset.zero & size),
    Path()..addOval(Rect.fromCircle(center: center, radius: radius)),
  );

  @override
  bool shouldReclip(_Bite old) => old.center != center || old.radius != radius;
}
