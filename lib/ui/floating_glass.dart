import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/system_transparency.dart';
import '../core/theme.dart';

/// How a control that floats over the page is drawn.
enum GlassLook {
  /// iOS, iPadOS and macOS 26 and later: the page blurred through a tint,
  /// with a lit rim.
  glass,

  /// Everywhere else, and under Reduce Transparency: today's solid colours.
  solid,

  /// Increase Contrast: solid, with a clear outline and full-strength labels.
  outlined;

  static GlassLook of(BuildContext context) {
    if (context.palette.increasedContrast) return outlined;
    return AppPlatform.hasLiquidGlass && !SystemTransparency.reducedOf(context)
        ? glass
        : solid;
  }
}

/// What a floating capsule is: in the phone's bar (Liquid Glass P1), or
/// over a desktop or iPad page (Final M1, M4).
enum GlassRole {
  /// The capsule that holds the tabs, or a group of the window's toolbar
  /// row.
  bar,

  /// What grows out of the row or opens over the page, thicker so what it
  /// holds reads over the note: the date's navigator, its month, When.
  thick,

  /// A panel read at length over the page, nearly opaque: Quick find.
  read,

  /// The open tab, inside [bar].
  selected,

  /// The one main action, the +.
  accent,
}

/// A capsule that floats over the page, as [GlassLook] and [GlassRole] draw
/// it: Paper's Liquid Glass Read me (aBJ7), board P1 (a2RA, a5AL) and the
/// Final Mac set (M1, M4). With a [radius] it is a card rather than a
/// capsule.
///
/// The glass blurs only the page under it, sharing one read of it with
/// every other glass in the same [BackdropGroup].
class FloatingGlass extends StatelessWidget {
  const FloatingGlass({
    super.key,
    required this.role,
    required this.look,
    required this.child,
    this.radius,
  });

  final GlassRole role;
  final GlassLook look;
  final Widget child;

  /// The corners' radius; null for a capsule's round ends.
  final double? radius;

  @override
  Widget build(BuildContext context) {
    final glass = _Glass.of(context.palette, role, look);
    Widget result = CustomPaint(
      painter: _CapsulePainter(glass, radius: radius, outside: false),
      child: child,
    );
    if (glass.saturation case final saturation?) {
      result = BackdropFilter.grouped(
        filterConfig: ImageFilterConfig.compose(
          outer: ImageFilterConfig(ColorFilter.matrix(_saturate(saturation))),
          inner: const ImageFilterConfig.blur(
            sigmaX: _blur,
            sigmaY: _blur,
            bounded: true,
          ),
        ),
        child: result,
      );
    }
    return CustomPaint(
      painter: _CapsulePainter(glass, radius: radius, outside: true),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius ?? 1000),
        child: result,
      ),
    );
  }

  /// The Read me's blur, 22: CSS's radius is the Gaussian's deviation.
  static const double _blur = 22;

  /// A colour matrix that strengthens colour by [amount], as CSS's
  /// saturate() does.
  static List<double> _saturate(double amount) {
    final r = 0.213 * (1 - amount);
    final g = 0.715 * (1 - amount);
    final b = 0.072 * (1 - amount);
    return [
      r + amount, g, b, 0, 0, //
      r, g + amount, b, 0, 0, //
      r, g, b + amount, 0, 0, //
      0, 0, 0, 1, 0,
    ];
  }
}

/// One capsule's paint: its fill, the shadows it casts outside its edge, and
/// the light along the inside of its rim, as CSS box shadows describe them.
@immutable
class _Glass {
  const _Glass({
    required this.fill,
    this.drops = const [],
    this.ring,
    this.rims = const [],
    this.outline,
    this.saturation,
  });

  /// One colour, or a gradient from the top down.
  final List<Color> fill;

  /// Shadows outside the capsule, never under it.
  final List<BoxShadow> drops;

  /// A half-point line just outside the edge.
  final Color? ring;

  /// Inset shadows: light along the rim inside the edge.
  final List<BoxShadow> rims;

  /// Increase Contrast's 1.5 pt line just inside the edge.
  final Color? outline;

  /// How much the blurred page's colour is strengthened, for glass; null
  /// for a solid capsule, which blurs nothing.
  final double? saturation;

  static _Glass of(CalcPalette palette, GlassRole role, GlassLook look) {
    final dark = palette.brightness == Brightness.dark;
    if (look != GlassLook.glass) {
      final lift = dark ? _darkLift : _solidLift;
      return switch (role) {
        GlassRole.bar => _Glass(
          fill: [palette.cardBackground],
          ring: dark ? const Color(0xB3000000) : const Color(0x1A000000),
          drops: lift,
          outline: look == GlassLook.outlined ? palette.textPrimary : null,
        ),
        GlassRole.thick || GlassRole.read => _Glass(
          fill: [palette.cardBackground],
          ring: dark ? const Color(0xB3000000) : const Color(0x1A000000),
          drops: lift,
          outline: look == GlassLook.outlined ? palette.textPrimary : null,
        ),
        GlassRole.selected => _Glass(fill: [palette.controlBackground]),
        GlassRole.accent => _Glass(
          fill: [palette.accentFill],
          ring: dark ? const Color(0xB3000000) : const Color(0x1A000000),
          drops: lift,
        ),
      };
    }
    return switch ((role, dark)) {
      (GlassRole.bar, false) => const _Glass(
        fill: [Color(0xBDFFFFFF), Color(0x8FFAFAFA)],
        rims: [
          BoxShadow(offset: Offset(1, 1), color: Color(0xF2FFFFFF)),
          BoxShadow(offset: Offset(-1, -1), color: Color(0x73FFFFFF)),
          BoxShadow(blurRadius: 14, color: Color(0x59FFFFFF)),
        ],
        ring: Color(0x1A000000),
        drops: _lightLift,
        saturation: 1.8,
      ),
      (GlassRole.bar, true) => const _Glass(
        fill: [Color(0xA8343434), Color(0x941E1E1E)],
        rims: [
          BoxShadow(offset: Offset(1, 1), color: Color(0x33FFFFFF)),
          BoxShadow(offset: Offset(-1, -1), color: Color(0x12FFFFFF)),
          BoxShadow(blurRadius: 14, color: Color(0x0AFFFFFF)),
        ],
        ring: Color(0xB3000000),
        drops: _darkLift,
        saturation: 1.6,
      ),
      (GlassRole.thick, false) => const _Glass(
        fill: [Color(0xF0FFFFFF), Color(0xE6FCFCFC)],
        rims: [
          BoxShadow(offset: Offset(1, 1), color: Color(0xF2FFFFFF)),
          BoxShadow(offset: Offset(-1, -1), color: Color(0x73FFFFFF)),
          BoxShadow(blurRadius: 14, color: Color(0x59FFFFFF)),
        ],
        ring: Color(0x1A000000),
        drops: _lightLift,
        saturation: 1.8,
      ),
      (GlassRole.thick, true) => const _Glass(
        fill: [Color(0xF2242424), Color(0xED1C1C1C)],
        rims: [
          BoxShadow(offset: Offset(1, 1), color: Color(0x33FFFFFF)),
          BoxShadow(offset: Offset(-1, -1), color: Color(0x12FFFFFF)),
          BoxShadow(blurRadius: 14, color: Color(0x0AFFFFFF)),
        ],
        ring: Color(0xB3000000),
        drops: _darkLift,
        saturation: 1.6,
      ),
      (GlassRole.read, false) => const _Glass(
        fill: [Color(0xFAFFFFFF), Color(0xF5FFFFFF)],
        rims: [
          BoxShadow(offset: Offset(1, 1), color: Color(0xF2FFFFFF)),
          BoxShadow(offset: Offset(-1, -1), color: Color(0x73FFFFFF)),
          BoxShadow(blurRadius: 14, color: Color(0x59FFFFFF)),
        ],
        ring: Color(0x1A000000),
        drops: _lightLift,
        saturation: 1.8,
      ),
      (GlassRole.read, true) => const _Glass(
        fill: [Color(0xFA1C1C1C), Color(0xF71A1A1A)],
        rims: [
          BoxShadow(offset: Offset(1, 1), color: Color(0x33FFFFFF)),
          BoxShadow(offset: Offset(-1, -1), color: Color(0x12FFFFFF)),
          BoxShadow(blurRadius: 14, color: Color(0x0AFFFFFF)),
        ],
        ring: Color(0xB3000000),
        drops: _darkLift,
        saturation: 1.6,
      ),
      (GlassRole.selected, false) => const _Glass(
        fill: [Color(0xE6FFFFFF)],
        ring: Color(0x0F000000),
        drops: [
          BoxShadow(
            offset: Offset(0, 1),
            blurRadius: 3,
            color: Color(0x1A000000),
          ),
        ],
      ),
      (GlassRole.selected, true) => const _Glass(
        fill: [Color(0x24FFFFFF)],
        rims: [BoxShadow(offset: Offset(0, 1), color: Color(0x1AFFFFFF))],
        drops: [
          BoxShadow(
            offset: Offset(0, 1),
            blurRadius: 3,
            color: Color(0x4D000000),
          ),
        ],
      ),
      (GlassRole.accent, false) => const _Glass(
        fill: [Color(0xF7BD5A22), Color(0xF7B0521C)],
        rims: [
          BoxShadow(offset: Offset(1, 1), color: Color(0xE6FFD6BA)),
          BoxShadow(offset: Offset(-1, -1), color: Color(0x59FFBE96)),
        ],
        ring: Color(0x40963C0A),
        drops: _lightLift,
        saturation: 1.8,
      ),
      (GlassRole.accent, true) => const _Glass(
        fill: [Color(0xF5C05815), Color(0xF5B24E10)],
        rims: [
          BoxShadow(offset: Offset(1, 1), color: Color(0x8CFFC8A0)),
          BoxShadow(offset: Offset(-1, -1), color: Color(0x33FFAA78)),
        ],
        ring: Color(0x99000000),
        drops: _darkLift,
        saturation: 1.6,
      ),
    };
  }

  static const _lightLift = [
    BoxShadow(offset: Offset(0, 10), blurRadius: 28, color: Color(0x1A000000)),
    BoxShadow(offset: Offset(0, 1), blurRadius: 3, color: Color(0x0F000000)),
  ];

  static const _darkLift = [
    BoxShadow(offset: Offset(0, 12), blurRadius: 32, color: Color(0x80000000)),
    BoxShadow(offset: Offset(0, 1), blurRadius: 3, color: Color(0x66000000)),
  ];

  /// Reduce Transparency's lift in the light (Read me, aJIY).
  static const _solidLift = [
    BoxShadow(offset: Offset(0, 8), blurRadius: 24, color: Color(0x1F000000)),
  ];

  @override
  bool operator ==(Object other) =>
      other is _Glass &&
      listEquals(other.fill, fill) &&
      listEquals(other.drops, drops) &&
      other.ring == ring &&
      listEquals(other.rims, rims) &&
      other.outline == outline &&
      other.saturation == saturation;

  @override
  int get hashCode => Object.hash(
    Object.hashAll(fill),
    Object.hashAll(drops),
    ring,
    Object.hashAll(rims),
    outline,
    saturation,
  );
}

/// Paints a capsule's [_Glass]: with [outside], the shadows and ring round
/// it, kept off the capsule so none shows through the glass; otherwise its
/// fill, its rim light and its outline, under what it holds. With a
/// [radius], a card's corners rather than round ends.
class _CapsulePainter extends CustomPainter {
  const _CapsulePainter(this.glass, {this.radius, required this.outside});

  final _Glass glass;
  final double? radius;
  final bool outside;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final shape = RRect.fromRectAndRadius(
      bounds,
      Radius.circular(radius ?? size.shortestSide / 2),
    );
    canvas.save();
    if (outside) {
      canvas.clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(bounds.inflate(64))
          ..addRRect(shape),
      );
      for (final drop in glass.drops) {
        canvas.drawRRect(shape.shift(drop.offset), _shadowPaint(drop));
      }
      if (glass.ring case final ring?) {
        canvas.drawRRect(shape.inflate(0.5), Paint()..color = ring);
      }
    } else {
      canvas.clipRRect(shape);
      final fill = Paint();
      if (glass.fill.length == 1) {
        fill.color = glass.fill.single;
      } else {
        fill.shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: glass.fill,
        ).createShader(bounds);
      }
      canvas.drawRRect(shape, fill);
      for (final rim in glass.rims) {
        canvas.drawPath(
          Path()
            ..fillType = PathFillType.evenOdd
            ..addRect(bounds.inflate(32))
            ..addRRect(shape.shift(rim.offset)),
          _shadowPaint(rim),
        );
      }
      if (glass.outline case final outline?) {
        canvas.drawRRect(
          shape.deflate(0.75),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = outline,
        );
      }
    }
    canvas.restore();
  }

  static Paint _shadowPaint(BoxShadow shadow) {
    final paint = Paint()..color = shadow.color;
    if (shadow.blurRadius > 0) {
      paint.maskFilter = MaskFilter.blur(
        BlurStyle.normal,
        shadow.blurRadius / 2,
      );
    }
    return paint;
  }

  @override
  bool shouldRepaint(_CapsulePainter old) =>
      old.glass != glass || old.radius != radius || old.outside != outside;
}
