import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../data/folders.dart';
import 'notes_list.dart' show listCardEdge;

/// A notebook drawn as a book: its colour, a spine down the left, the page
/// edge down the right, and its pattern or Kapy on the face. Big, it carries
/// the name at its foot; [small], it is the mark at the start of a row. With
/// [stacked], another book shows behind it, for a notebook that holds
/// notebooks.
class NotebookCover extends StatelessWidget {
  const NotebookCover({
    super.key,
    required this.look,
    required this.width,
    this.height,
    this.name,
    this.small = false,
    this.stacked = false,
    this.patternStep,
    this.nameField,
  });

  final NotebookLook look;
  final double width;

  /// Null for [width] times 1.29 small, or 1.2 big.
  final double? height;

  /// The name on the face, or null for none.
  final String? name;

  /// A field in the name's place, while it is being named.
  final Widget? nameField;
  final bool small;
  final bool stacked;

  /// How far apart a pattern's marks are; null for the size's own.
  final double? patternStep;

  static const Map<String, String> kapyAssets = {
    'peek': 'assets/mascot/kapy_cursor_peek.webp',
    'sleeping': 'assets/mascot/kapy_sleeping.webp',
    'standing': 'assets/mascot/kapy_standing.webp',
  };

  /// Reads Kapy's drawings, which the covers, the sidebar's foot, the empty
  /// chat and the recaps draw, so each shows on its first frame rather than a
  /// moment after.
  static Future<void> ready(BuildContext context) => Future.wait([
    for (final asset in kapyAssets.values)
      precacheImage(AssetImage(asset), context),
  ]);

  static Color faceOf(NotebookLook look) =>
      Color(notebookColours[look.colour]!.face);
  static Color spineOf(NotebookLook look) =>
      Color(notebookColours[look.colour]!.spine);

  static Color _mix(Color a, Color b, double t) => Color.lerp(a, b, t)!;

  static Color _shade(Color c, double k) => Color.fromARGB(
    255,
    (c.r * 255 * k).round(),
    (c.g * 255 * k).round(),
    (c.b * 255 * k).round(),
  );

  BorderRadius get _radius => small
      ? const BorderRadius.horizontal(
          left: Radius.circular(2.5),
          right: Radius.circular(6),
        )
      : const BorderRadius.horizontal(
          left: Radius.circular(4),
          right: Radius.circular(11),
        );

  @override
  Widget build(BuildContext context) {
    final h = height ?? width * (small ? 1.29 : 1.2);
    final face = faceOf(look);
    final spine = spineOf(look);
    final step = patternStep ?? (small ? 4.0 : 12.0);
    final kapy = look.kapy;
    final pattern = look.pattern;
    final book = Container(
      width: width,
      height: h,
      decoration: BoxDecoration(
        color: face,
        borderRadius: _radius,
        boxShadow: small
            ? const [
                BoxShadow(
                  color: Color(0x2B000000),
                  offset: Offset(0, 1),
                  blurRadius: 1.5,
                ),
                BoxShadow(
                  color: Color(0x1A000000),
                  offset: Offset(0, 3),
                  blurRadius: 6,
                ),
              ]
            : const [
                BoxShadow(
                  color: Color(0x24000000),
                  offset: Offset(0, 1),
                  blurRadius: 2,
                ),
                BoxShadow(
                  color: Color(0x1F000000),
                  offset: Offset(0, 10),
                  blurRadius: 22,
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: _radius,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (pattern != null)
              CustomPaint(
                painter: NotebookPatternPainter(
                  pattern: pattern,
                  colour: look.dark ? const Color(0x40FFFFFF) : spine,
                  step: step,
                ),
              ),
            if (kapy != null) kapyOn(kapy, width, h),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [0, 0.42, 0.7, 1],
                  colors: [
                    Color(0x40FFFFFF),
                    Color(0x00FFFFFF),
                    Color(0x00000000),
                    Color(0x14000000),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: width * (small ? 0.16 : 0.12),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    stops: const [0, 0.45, 0.8, 1],
                    colors: [
                      _mix(spine, const Color(0xFF000000), 0.14),
                      spine,
                      _mix(spine, const Color(0xFFFFFFFF), 0.12),
                      _mix(spine, const Color(0xFF000000), 0.2),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              right: 0,
              top: h * 0.04,
              bottom: h * 0.04,
              width: math.max(2, width * 0.035),
              child: const DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.horizontal(
                    right: Radius.circular(6),
                  ),
                  gradient: LinearGradient(
                    stops: [0, 0.35, 1],
                    colors: [
                      Color(0x14000000),
                      Color(0xFFFFFDF8),
                      Color(0xFFF1EADC),
                    ],
                  ),
                ),
              ),
            ),
            if (name != null || nameField != null)
              Positioned(
                left: width * 0.12 + 9,
                right: 10,
                bottom: 10,
                child:
                    nameField ??
                    Text(
                      name!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: nameStyle(look),
                    ),
              ),
          ],
        ),
      ),
    );
    if (!stacked) return book;
    final inset = small ? 2.0 : 3.0;
    final shift = small ? 2.5 : 4.0;
    return SizedBox(
      width: width + shift,
      height: h,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            left: shift,
            top: inset,
            bottom: inset,
            width: width,
            child: DecoratedBox(
              key: const ValueKey('notebook-cover-behind'),
              decoration: BoxDecoration(
                color: _shade(face, 0.84),
                borderRadius: _radius,
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x1F000000),
                    offset: Offset(0, 1),
                    blurRadius: 2,
                  ),
                ],
              ),
            ),
          ),
          Positioned(left: 0, top: 0, width: width, height: h, child: book),
        ],
      ),
    );
  }

  /// The words on a cover: dark on a light one, white on a dark one.
  static TextStyle nameStyle(NotebookLook look) =>
      chromeStyle(
        size: 14,
        line: 18,
        weight: AppWeight.medium,
        color: look.dark ? const Color(0xFFFFFFFF) : const Color(0xFF1C1A17),
      ).copyWith(
        shadows: look.dark
            ? const [
                Shadow(
                  color: Color(0x40000000),
                  offset: Offset(0, 1),
                  blurRadius: 2,
                ),
              ]
            : null,
      );

  /// [kapy]'s drawing on a cover [w] by [h], where it sits on that cover.
  static Widget kapyOn(String kapy, double w, double h) {
    final image = Image.asset(
      kapyAssets[kapy]!,
      fit: BoxFit.contain,
      excludeFromSemantics: true,
      filterQuality: FilterQuality.medium,
    );
    return switch (kapy) {
      'peek' => Positioned(
        right: 0,
        top: h * 0.08,
        height: h * 0.66,
        child: image,
      ),
      'sleeping' => Positioned(
        left: w * 0.1,
        top: h * 0.2,
        width: w * 0.86,
        child: image,
      ),
      _ => Positioned(
        left: w * 0.5 - h * 0.6 * (182 / 256) * 0.46,
        top: h * 0.08,
        height: h * 0.6,
        child: image,
      ),
    };
  }
}

/// A cover's pattern, repeated every [step]: dots, a grid, stripes or
/// waves, in [colour].
class NotebookPatternPainter extends CustomPainter {
  const NotebookPatternPainter({
    required this.pattern,
    required this.colour,
    required this.step,
  });

  final String pattern;
  final Color colour;
  final double step;

  @override
  void paint(Canvas canvas, Size size) {
    final st = step;
    final fill = Paint()..color = colour;
    final line = Paint()
      ..color = colour
      ..style = PaintingStyle.stroke;
    switch (pattern) {
      case 'dots':
        for (var y = 0.0; y < size.height; y += st) {
          for (var x = 0.0; x < size.width; x += st) {
            canvas.drawCircle(Offset(x + st / 2, y + st / 2), st * 0.15, fill);
          }
        }
      case 'grid':
        line.strokeWidth = 1.2;
        for (var x = st; x < size.width + st; x += st) {
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), line);
        }
        for (var y = st; y < size.height + st; y += st) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), line);
        }
      case 'stripes':
        line.strokeWidth = st * 0.3;
        final reach = size.width + size.height;
        for (var d = -size.height; d < reach; d += st) {
          canvas.drawLine(
            Offset(d - 2, size.height + 2),
            Offset(d + size.height + 2, -2),
            line,
          );
        }
      case 'waves':
        line.strokeWidth = 1.1;
        for (var y = 0.0; y < size.height; y += st) {
          final path = Path()..moveTo(0, y + st * 0.6);
          for (var x = 0.0; x < size.width; x += st * 2) {
            path
              ..relativeQuadraticBezierTo(st / 2, -st * 0.3, st, 0)
              ..relativeQuadraticBezierTo(st / 2, st * 0.3, st, 0);
          }
          canvas.drawPath(path, line);
        }
    }
  }

  @override
  bool shouldRepaint(NotebookPatternPainter old) =>
      old.pattern != pattern || old.colour != colour || old.step != step;
}

/// A notebook's cover as a computer's flat mark (KAP-1008): its colour,
/// the darker band of its spine down the left, its pattern, and a hairline
/// edge so a pale cover holds on the sidebar and a dark one on a dark
/// window. [width] 11 at a row's start, 14 on a pin, 24 on a card and 36
/// on a page's title, each 1.29 times as tall; 120 square on the Notebooks
/// page, with its Kapy drawing.
class NotebookMark extends StatelessWidget {
  const NotebookMark({
    super.key,
    required this.look,
    this.width = 11,
    this.height,
  });

  final NotebookLook look;
  final double width;

  /// Null for [width] times 1.29.
  final double? height;

  @override
  Widget build(BuildContext context) {
    final height = this.height ?? (width * 1.29).roundToDouble();
    final small = width < 20;
    final big = width >= 100;
    final radius = BorderRadius.circular(
      big
          ? 10
          : small
          ? AppRadii.mini
          : AppRadii.small,
    );
    final spine = big
        ? 8.0
        : small
        ? 2.0
        : 4.0;
    final pattern = look.pattern;
    final kapy = big ? look.kapy : null;
    return ExcludeSemantics(
      child: Container(
        width: width,
        height: height,
        foregroundDecoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: context.palette.desk.coverEdge),
        ),
        decoration: BoxDecoration(
          color: NotebookCover.faceOf(look),
          borderRadius: radius,
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (pattern != null)
                CustomPaint(
                  painter: NotebookPatternPainter(
                    pattern: pattern,
                    colour: look.dark
                        ? const Color(0x40FFFFFF)
                        : NotebookCover.spineOf(look),
                    step: big
                        ? 12
                        : small
                        ? 3
                        : 6,
                  ),
                ),
              if (kapy != null) NotebookCover.kapyOn(kapy, width, height),
              Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: spine,
                  height: double.infinity,
                  child: const ColoredBox(color: AppCovers.spine),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The look a notebook shows: its own, or for one never given one a light
/// colour picked from its id, the same on every device.
NotebookLook lookOf(Folder folder) =>
    folder.look ??
    NotebookLook.fallback(folder.id.codeUnits.fold(0, (a, b) => a * 31 + b));

/// The first light colour no notebook in [tree] wears, for a new one, so
/// neighbours differ; past them all, one by how many there are.
NotebookLook nextLook(FolderTree tree) {
  final used = {for (final folder in tree.folders) lookOf(folder).colour};
  for (final colour in notebookColours.keys) {
    if (!notebookDarkColours.contains(colour) && !used.contains(colour)) {
      return NotebookLook(colour);
    }
  }
  return NotebookLook.fallback(tree.folders.length);
}

/// A notebook as a card, on Home's Pinned ahead of the pinned notes or over
/// the notes of the notebook it sits in: its cover, its name and how many
/// notes it holds. A tap opens it and a hold offers its menu.
class NotebookCard extends StatelessWidget {
  const NotebookCard({
    super.key,
    required this.folder,
    required this.count,
    required this.inside,
    required this.onPressed,
    this.onHold,
  });

  final Folder folder;
  final int count;

  /// Whether it holds notebooks of its own.
  final bool inside;
  final VoidCallback onPressed;

  /// A hold, with where the card is.
  final ValueChanged<Rect>? onHold;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final words = count == 1 ? '1 note' : '$count notes';
    return Semantics(
      button: true,
      label: '${folder.name}, notebook, $words',
      excludeSemantics: true,
      onTap: onPressed,
      onLongPress: onHold == null ? null : () => _hold(context),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onPressed,
        onLongPress: onHold == null ? null : () => _hold(context),
        child: Container(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
          decoration: BoxDecoration(
            color: palette.cardBackground,
            borderRadius: BorderRadius.circular(AppRadii.card),
            boxShadow: listCardEdge(palette),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              NotebookCover(
                look: lookOf(folder),
                width: 30,
                small: true,
                stacked: inside,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      folder.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: chromeStyle(
                        size: 16,
                        line: 20,
                        weight: AppWeight.medium,
                        color: palette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      words,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: chromeStyle(
                        size: 13,
                        line: 18,
                        weight: AppWeight.regular,
                        color: palette.textSecondary,
                        tabular: true,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _hold(BuildContext context) {
    final box = context.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      onHold?.call(box.localToGlobal(Offset.zero) & box.size);
    }
  }
}
