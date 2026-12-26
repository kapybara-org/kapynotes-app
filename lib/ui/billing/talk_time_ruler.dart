import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';

/// The shortest and longest talk time sold, and the step between lengths.
const int talkMinMinutes = 30;
const int talkMaxMinutes = 600;
const int talkStepMinutes = 30;

/// Picks a length of talk time by sliding a ruler under a fixed mark: a tick
/// each half hour, a taller one with its label each hour, snapping to the
/// half hour nearest the mark.
///
/// A soft click at each step and a firmer one at either end. A finger drags
/// and flings it; on a computer it takes a drag, the scroll wheel and the
/// arrow keys. A screen reader meets one adjustable control that moves half
/// an hour a swipe, and reads [describe] of the length.
///
/// Its labels grow with the text size up to twice their size, and the ticks
/// spread with them, so each half hour stays as easy to land on.
class TalkTimeRuler extends StatefulWidget {
  const TalkTimeRuler({
    super.key,
    required this.minutes,
    required this.onChanged,
    required this.describe,
    this.enabled = true,
  });

  final int minutes;
  final ValueChanged<int> onChanged;

  /// What a screen reader says for a length: "2 hours 30 minutes, $7.49".
  final String Function(int minutes) describe;

  /// Locked while a payment is under way, so the length shown is the one
  /// being paid for.
  final bool enabled;

  /// The room between two half hours at the usual text size.
  static const double baseSpacing = 30;

  /// How far the labels and the spacing grow with the text size.
  static double scaleOf(BuildContext context) =>
      (MediaQuery.textScalerOf(context).scale(13) / 13).clamp(1.0, 2.0);

  /// How tall the ruler is at [scale].
  static double heightAt(double scale) => 62 + 17 * scale + 10;

  @override
  State<TalkTimeRuler> createState() => _TalkTimeRulerState();
}

class _StepIntent extends Intent {
  const _StepIntent(this.by);
  final int by;
}

class _TalkTimeRulerState extends State<TalkTimeRuler>
    with SingleTickerProviderStateMixin {
  static const int _last = (talkMaxMinutes - talkMinMinutes) ~/ talkStepMinutes;

  late final AnimationController _settle = AnimationController.unbounded(
    vsync: this,
  )..addListener(_onSettle);

  /// Where the mark is along the ruler, in steps: 0 at the shortest length.
  late double _position = _indexOf(widget.minutes).toDouble();
  late int _index = _indexOf(widget.minutes);
  double _spacing = TalkTimeRuler.baseSpacing;
  Timer? _wheelSettle;
  bool _highlight = false;

  /// Where a settle is headed, so a second key press goes on from there.
  int? _goal;
  final _focus = FocusNode(debugLabel: 'Talk time ruler');

  static int _indexOf(int minutes) =>
      ((minutes - talkMinMinutes) ~/ talkStepMinutes).clamp(0, _last);

  static int _minutesAt(int index) => talkMinMinutes + index * talkStepMinutes;

  @override
  void didUpdateWidget(TalkTimeRuler old) {
    super.didUpdateWidget(old);
    final index = _indexOf(widget.minutes);
    if (index != _index) {
      _settle.stop();
      _index = index;
      _position = index.toDouble();
    }
    if (!widget.enabled && old.enabled) _snap(_index);
  }

  @override
  void dispose() {
    _wheelSettle?.cancel();
    _settle.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onSettle() {
    setState(() => _position = _settle.value);
    _report();
  }

  /// Says the length under the mark, once each time it changes.
  void _report() {
    final index = _position.round().clamp(0, _last);
    if (index == _index) return;
    _index = index;
    unawaited(
      index == 0 || index == _last
          ? HapticFeedback.mediumImpact()
          : HapticFeedback.selectionClick(),
    );
    widget.onChanged(_minutesAt(index));
  }

  void _moveBy(double steps) {
    setState(
      () => _position = (_position + steps).clamp(0.0, _last.toDouble()),
    );
    _report();
  }

  void _snap(int index) {
    final target = index.clamp(0, _last).toDouble();
    final distance = (target - _position).abs();
    if (distance < 0.001) {
      _settle.stop();
      setState(() => _position = target);
      _report();
      return;
    }
    _goal = target.round();
    _settle.value = _position;
    final millis = (160 + distance * 40).clamp(160, 520).round();
    unawaited(
      _settle.animateTo(
        target,
        duration: Duration(milliseconds: millis),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  void _step(int by) {
    if (!widget.enabled) return;
    final from = _settle.isAnimating ? _goal ?? _index : _index;
    _snap((from + by).clamp(0, _last));
  }

  void _onDragStart(DragStartDetails details) {
    _settle.stop();
    _wheelSettle?.cancel();
  }

  void _onDragUpdate(DragUpdateDetails details) =>
      _moveBy(-details.delta.dx / _spacing);

  void _onDragEnd(DragEndDetails details) {
    // Where a fling would coast to, then the half hour nearest that.
    final velocity = details.velocity.pixelsPerSecond.dx;
    final coast = -velocity * 0.22 / _spacing;
    _snap((_position + coast).round());
  }

  void _onWheel(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || !widget.enabled) return;
    final delta = event.scrollDelta;
    final along = delta.dx.abs() > delta.dy.abs() ? delta.dx : delta.dy;
    if (along == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      _settle.stop();
      _moveBy(along / _spacing);
      _wheelSettle?.cancel();
      _wheelSettle = Timer(const Duration(milliseconds: 140), () {
        if (mounted) _snap(_position.round());
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scale = TalkTimeRuler.scaleOf(context);
    _spacing = TalkTimeRuler.baseSpacing * scale;
    final enabled = widget.enabled;
    final minutes = _minutesAt(_index);
    final ruler = SizedBox(
      height: TalkTimeRuler.heightAt(scale),
      width: double.infinity,
      child: CustomPaint(
        painter: _RulerPainter(
          position: _position,
          spacing: _spacing,
          scale: scale,
          hourTick: palette.textTertiary,
          halfTick: palette.textTertiary.withValues(alpha: 0.45),
          label: palette.textSecondary,
          mark: enabled
              ? Theme.of(context).colorScheme.primary
              : palette.textTertiary,
          focus: _highlight ? palette.focusRing : null,
          textDirection: Directionality.of(context),
        ),
      ),
    );
    return Semantics(
      container: true,
      slider: true,
      enabled: enabled,
      label: 'Talk time',
      value: widget.describe(minutes),
      increasedValue: _index < _last
          ? widget.describe(_minutesAt(_index + 1))
          : null,
      decreasedValue: _index > 0
          ? widget.describe(_minutesAt(_index - 1))
          : null,
      onIncrease: enabled && _index < _last ? () => _step(1) : null,
      onDecrease: enabled && _index > 0 ? () => _step(-1) : null,
      child: ExcludeSemantics(
        child: FocusableActionDetector(
          enabled: enabled,
          focusNode: _focus,
          mouseCursor: enabled ? SystemMouseCursors.grab : MouseCursor.defer,
          onShowFocusHighlight: (value) => setState(() => _highlight = value),
          shortcuts: const {
            SingleActivator(LogicalKeyboardKey.arrowLeft): _StepIntent(-1),
            SingleActivator(LogicalKeyboardKey.arrowRight): _StepIntent(1),
            SingleActivator(LogicalKeyboardKey.arrowDown): _StepIntent(-1),
            SingleActivator(LogicalKeyboardKey.arrowUp): _StepIntent(1),
          },
          actions: {
            _StepIntent: CallbackAction<_StepIntent>(
              onInvoke: (intent) {
                _step(intent.by);
                return null;
              },
            ),
          },
          child: Listener(
            onPointerSignal: _onWheel,
            // Taking hold of it gives it the arrow keys too.
            onPointerDown: (_) {
              if (enabled) _focus.requestFocus();
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              // The ruler moves with the finger from the moment it lands,
              // so a drag of three half hours is three half hours.
              dragStartBehavior: DragStartBehavior.down,
              onHorizontalDragStart: enabled ? _onDragStart : null,
              onHorizontalDragUpdate: enabled ? _onDragUpdate : null,
              onHorizontalDragEnd: enabled ? _onDragEnd : null,
              child: Opacity(opacity: enabled ? 1 : 0.35, child: ruler),
            ),
          ),
        ),
      ),
    );
  }
}

class _RulerPainter extends CustomPainter {
  _RulerPainter({
    required this.position,
    required this.spacing,
    required this.scale,
    required this.hourTick,
    required this.halfTick,
    required this.label,
    required this.mark,
    required this.focus,
    required this.textDirection,
  });

  final double position;
  final double spacing;
  final double scale;
  final Color hourTick;
  final Color halfTick;
  final Color label;
  final Color mark;
  final Color? focus;
  final TextDirection textDirection;

  static const int _count =
      (talkMaxMinutes - talkMinMinutes) ~/ talkStepMinutes + 1;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.width / 2;
    // Fades towards the edges, as the boards draw it: a tick half the
    // width away keeps about a tenth of its ink.
    final fadeOver = centre * 1.11;
    final labelSize = 13 * scale;
    for (var index = 0; index < _count; index++) {
      final x = centre + (index - position) * spacing;
      if (x < -spacing * 2 || x > size.width + spacing * 2) continue;
      final opacity = (1 - (x - centre).abs() / fadeOver).clamp(0.0, 1.0);
      if (opacity == 0) continue;
      final minutes = talkMinMinutes + index * talkStepMinutes;
      final hour = minutes % 60 == 0;
      final top = hour ? 16.0 : 34.0;
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x - 1, top, 2, 52 - top),
        const Radius.circular(1),
      );
      canvas.drawRRect(
        rect,
        Paint()
          ..color = (hour ? hourTick : halfTick).withValues(
            alpha: (hour ? hourTick : halfTick).a * opacity,
          ),
      );
      if (!hour) continue;
      final text = TextPainter(
        text: TextSpan(
          text: '${minutes ~/ 60} h',
          style: chromeStyle(
            size: labelSize,
            line: 17 * scale,
            weight: AppWeight.regular,
            color: label.withValues(alpha: label.a * opacity),
            tabular: true,
          ),
        ),
        textDirection: textDirection,
        textScaler: TextScaler.noScaling,
      )..layout();
      text.paint(canvas, Offset(x - text.width / 2, 62));
      text.dispose();
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(centre, 31), width: 3, height: 50),
        const Radius.circular(2),
      ),
      Paint()..color = mark,
    );
    final ring = focus;
    if (ring != null) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(1),
          const Radius.circular(10),
        ),
        Paint()
          ..color = ring
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(_RulerPainter old) =>
      old.position != position ||
      old.spacing != spacing ||
      old.scale != scale ||
      old.hourTick != hourTick ||
      old.halfTick != halfTick ||
      old.label != label ||
      old.mark != mark ||
      old.focus != focus ||
      old.textDirection != textDirection;
}
