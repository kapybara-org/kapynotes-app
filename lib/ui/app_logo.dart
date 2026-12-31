import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// The approved marks the app draws itself (KAP-1099), each one of the icon
/// masters in `assets/branding/`: a vector read once, kept, and drawn at
/// whatever size it is placed.
enum BrandMark {
  /// The tile: the first screens, About, and anything from 48 points up.
  tile('assets/branding/app-tile.svg'),

  /// The tile's own small crop, with a larger head, a lower waterline and no
  /// ripples: the notebooks' lockup and every placement under 48 points.
  tile32('assets/branding/app-tile-32.svg'),

  /// Kapy without a tile, on a light surface.
  rail('assets/branding/app-rail.svg'),

  /// Kapy without a tile and with a pale edge, on a dark surface.
  onBlack('assets/branding/app-on-black.svg');

  const BrandMark(this.asset);

  final String asset;

  static final Map<BrandMark, PictureInfo> _pictures = {};
  static Future<void>? _reading;

  PictureInfo? get _picture => _pictures[this];

  /// Back to before anything was read.
  @visibleForTesting
  static void debugForget() {
    for (final picture in _pictures.values) {
      picture.picture.dispose();
    }
    _pictures.clear();
    _reading = null;
  }

  /// Reads every mark, once. The app waits for it before its first frame, so
  /// a mark draws on the frame it first appears in. A read that fails is
  /// reported, and the next mark that needs it tries again.
  static Future<void> ready() => _reading ??= _read();

  // Read as text rather than through the SVG loader's own asset cache,
  // which keeps a failed read and would hand it back to every retry.
  static Future<void> _read() async {
    try {
      await Future.wait([
        for (final mark in values)
          if (mark._picture == null)
            rootBundle
                .loadString(mark.asset, cache: false)
                .then((svg) => vg.loadPicture(SvgStringLoader(svg), null))
                .then((picture) => _pictures[mark] = picture),
      ]);
    } catch (error, stack) {
      _reading = null;
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stack,
          library: 'kapy notes',
          context: ErrorDescription('reading the Kapy Notes mark'),
        ),
      );
    }
  }
}

/// The Kapy Notes tile, the mark wherever it stands for the app.
class AppLogo extends StatelessWidget {
  const AppLogo({
    super.key,
    required this.size,
    this.excludeFromSemantics = false,
  });

  final double size;
  final bool excludeFromSemantics;

  /// The sizes the Notebooks sidebar and About draw it at.
  static const sidebarSize = 30.0;
  static const aboutSize = 56.0;

  /// Chosen by the size it is placed at, before the display's scale: the
  /// small crop is drawn for small places rather than the tile shrunk.
  BrandMark get mark => size < 48 ? BrandMark.tile32 : BrandMark.tile;

  @override
  Widget build(BuildContext context) => _Mark(
    mark: mark,
    size: size,
    label: excludeFromSemantics ? null : AppWordmark.name,
  );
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

/// Kapy without a tile, in full colour as on Home: the spaces rail's top and
/// the recording control. [onDark] gives the head a pale edge for a dark
/// surface.
class KapyMark extends StatelessWidget {
  const KapyMark({
    super.key,
    required this.size,
    required this.onDark,
    this.excludeFromSemantics = false,
  });

  final double size;
  final bool onDark;
  final bool excludeFromSemantics;

  BrandMark get mark => onDark ? BrandMark.onBlack : BrandMark.rail;

  @override
  Widget build(BuildContext context) => _Mark(
    mark: mark,
    size: size,
    label: excludeFromSemantics ? null : AppWordmark.name,
  );
}

class _Mark extends StatefulWidget {
  const _Mark({required this.mark, required this.size, required this.label});

  final BrandMark mark;
  final double size;
  final String? label;

  @override
  State<_Mark> createState() => _MarkState();
}

class _MarkState extends State<_Mark> {
  @override
  void initState() {
    super.initState();
    _awaitPicture();
  }

  @override
  void didUpdateWidget(_Mark oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mark != widget.mark) _awaitPicture();
  }

  /// Only when the app drew before the marks were read, or reading failed.
  void _awaitPicture() {
    if (widget.mark._picture != null) return;
    unawaited(
      BrandMark.ready().then((_) {
        if (mounted) setState(() {});
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final picture = widget.mark._picture;
    final mark = SizedBox.square(
      dimension: widget.size,
      child: picture == null
          ? null
          : CustomPaint(painter: _MarkPainter(picture)),
    );
    return switch (widget.label) {
      final label? => Semantics(label: label, image: true, child: mark),
      null => ExcludeSemantics(child: mark),
    };
  }
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.picture);

  final PictureInfo picture;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(
        size.width / picture.size.width,
        size.height / picture.size.height,
      )
      ..drawPicture(picture.picture)
      ..restore();
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.picture != picture;
}
