import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:window_manager/window_manager.dart';

import '../core/theme.dart';
import '../core/window_chrome.dart';

/// Windows' minimise, maximise and close, drawn by the app at the window's
/// top right, flush with its edges, where the hidden title bar had them
/// (WindowChrome.drawsCaption). Resting on maximise offers Windows 11's Snap
/// Layouts: the runner's CaptionButtons (windows/runner/caption_buttons.cpp)
/// is told where it is, answers for it, and says when the pointer is on it.
class CaptionButtons extends StatefulWidget {
  const CaptionButtons({super.key});

  static const MethodChannel channel = MethodChannel('kapynotes/caption');

  @override
  State<CaptionButtons> createState() => _CaptionButtonsState();
}

class _CaptionButtonsState extends State<CaptionButtons> with WindowListener {
  final GlobalKey _maximize = GlobalKey();
  bool _maximized = false;

  /// Whether the pointer is on maximise, which the runner says, since it
  /// takes the pointer there for Snap Layouts.
  bool _maximizeLit = false;
  Rect? _told;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
    CaptionButtons.channel.setMethodCallHandler((call) async {
      if (call.method == 'maximizeHover' && mounted) {
        setState(() => _maximizeLit = call.arguments == true);
      }
    });
    unawaited(_readMaximized());
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    CaptionButtons.channel.setMethodCallHandler(null);
    unawaited(_tell(null));
    super.dispose();
  }

  Future<void> _readMaximized() async {
    try {
      final maximized = await windowManager.isMaximized();
      if (mounted) setState(() => _maximized = maximized);
    } on MissingPluginException {
      // No window behind a test.
    }
  }

  Future<void> _tell(Rect? rect) async {
    if (rect == _told) return;
    _told = rect;
    try {
      await CaptionButtons.channel.invokeMethod('maximizeButton', {
        'left': rect?.left ?? 0,
        'top': rect?.top ?? 0,
        'width': rect?.width ?? 0,
        'height': rect?.height ?? 0,
      });
    } on MissingPluginException {
      // No runner behind a test.
    }
  }

  @override
  void onWindowMaximize() => setState(() => _maximized = true);

  @override
  void onWindowUnmaximize() => setState(() => _maximized = false);

  @override
  Widget build(BuildContext context) {
    // Held at the window's right edge, maximise moves with its width, and
    // the runner is told again after each change.
    MediaQuery.sizeOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final box = _maximize.currentContext?.findRenderObject() as RenderBox?;
      if (!mounted || box == null || !box.hasSize) return;
      unawaited(_tell(box.localToGlobal(Offset.zero) & box.size));
    });
    return Row(
      key: const ValueKey('caption-buttons'),
      mainAxisSize: MainAxisSize.min,
      children: [
        _CaptionButton(
          key: const ValueKey('caption-minimize'),
          glyph: _Glyph.minimize,
          label: 'Minimise',
          onPressed: () => unawaited(windowManager.minimize()),
        ),
        _CaptionButton(
          key: const ValueKey('caption-maximize'),
          glyph: _maximized ? _Glyph.restore : _Glyph.maximize,
          label: _maximized ? 'Restore' : 'Maximise',
          lit: _maximizeLit,
          onPressed: () => unawaited(
            _maximized ? windowManager.unmaximize() : windowManager.maximize(),
          ),
          child: SizedBox.expand(key: _maximize),
        ),
        _CaptionButton(
          key: const ValueKey('caption-close'),
          glyph: _Glyph.close,
          label: 'Close',
          onPressed: () => unawaited(windowManager.close()),
        ),
      ],
    );
  }
}

enum _Glyph { minimize, maximize, restore, close }

class _CaptionButton extends StatefulWidget {
  const _CaptionButton({
    super.key,
    required this.glyph,
    required this.label,
    required this.onPressed,
    this.lit = false,
    this.child,
  });

  final _Glyph glyph;
  final String label;
  final VoidCallback onPressed;

  /// Lit from outside, as maximise is while the runner has the pointer.
  final bool lit;
  final Widget? child;

  @override
  State<_CaptionButton> createState() => _CaptionButtonState();
}

class _CaptionButtonState extends State<_CaptionButton> {
  bool _hovered = false;
  bool _pressed = false;

  /// Windows 11's own close red, and white on it.
  static const _closeRed = Color(0xFFC42B1C);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final lit = _hovered || widget.lit;
    final close = widget.glyph == _Glyph.close;
    final fill = !lit
        ? null
        : close
        ? (_pressed ? _closeRed.withValues(alpha: 0.9) : _closeRed)
        : (_pressed
              ? palette.textPrimary.withValues(alpha: 0.06)
              : palette.hoverWash);
    final ink = lit && close ? Colors.white : palette.textPrimary;
    return Semantics(
      button: true,
      label: widget.label,
      excludeSemantics: true,
      onTap: widget.onPressed,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = _pressed = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: () {
            setState(() => _pressed = false);
            widget.onPressed();
          },
          child: Container(
            width: WindowChrome.captionButtonWidth,
            height: WindowChrome.captionHeight,
            color: fill,
            child: Stack(
              fit: StackFit.expand,
              children: [
                CustomPaint(painter: _GlyphPainter(widget.glyph, ink)),
                ?widget.child,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Windows' 10 px caption glyphs, drawn in one physical-pixel-crisp line.
class _GlyphPainter extends CustomPainter {
  const _GlyphPainter(this.glyph, this.color);

  final _Glyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final box = Rect.fromCenter(
      center: size.center(Offset.zero),
      width: 10,
      height: 10,
    );
    switch (glyph) {
      case _Glyph.minimize:
        canvas.drawLine(
          Offset(box.left, box.center.dy + 0.5),
          Offset(box.right, box.center.dy + 0.5),
          paint,
        );
      case _Glyph.maximize:
        canvas.drawRRect(
          RRect.fromRectAndRadius(box.deflate(0.5), const Radius.circular(1)),
          paint,
        );
      case _Glyph.restore:
        final front = Rect.fromLTWH(box.left, box.top + 2, 8, 8).deflate(0.5);
        canvas
          ..drawRRect(
            RRect.fromRectAndRadius(front, const Radius.circular(1)),
            paint,
          )
          ..drawPath(
            Path()
              ..moveTo(box.left + 2.5, box.top + 2)
              ..lineTo(box.left + 2.5, box.top + 0.5)
              ..lineTo(box.right - 0.5, box.top + 0.5)
              ..lineTo(box.right - 0.5, box.bottom - 2.5)
              ..lineTo(box.right - 2, box.bottom - 2.5),
            paint,
          );
      case _Glyph.close:
        canvas
          ..drawLine(box.topLeft, box.bottomRight, paint)
          ..drawLine(box.topRight, box.bottomLeft, paint);
    }
  }

  @override
  bool shouldRepaint(_GlyphPainter old) =>
      old.glyph != glyph || old.color != color;
}
