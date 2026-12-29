import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// [child] scrolled from its start, fading out at each edge where more of it
/// lies beyond, and not at all when all of it shows. Words cut by a card's
/// edge then read as going on, not as half a line.
class FadingScroll extends StatefulWidget {
  const FadingScroll({
    super.key,
    this.padding,
    this.fadeKey,
    required this.child,
  });

  final EdgeInsetsGeometry? padding;

  /// Keys the fade while it shows.
  final Key? fadeKey;

  final Widget child;

  /// How far the fade runs in from an edge with more beyond it.
  static const double band = 24;

  @override
  State<FadingScroll> createState() => _FadingScrollState();
}

class _FadingScrollState extends State<FadingScroll> {
  double _before = 0;
  double _after = 0;

  bool _measure(int depth, ScrollMetrics metrics) {
    if (depth != 0) return false;
    final before = metrics.pixels - metrics.minScrollExtent;
    final after = metrics.maxScrollExtent - metrics.pixels;
    if (before != _before || after != _after) {
      setState(() {
        _before = before;
        _after = after;
      });
    }
    return false;
  }

  Shader _fade(Rect bounds) {
    const clear = Color(0x00FFFFFF);
    const solid = Color(0xFFFFFFFF);
    final limit = math.min(FadingScroll.band, bounds.height / 2);
    final start = math.min(_before, limit) / bounds.height;
    final end = math.min(_after, limit) / bounds.height;
    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [if (start > 0) clear, solid, solid, if (end > 0) clear],
      stops: [if (start > 0) 0, start, 1 - end, if (end > 0) 1],
    ).createShader(bounds);
  }

  final _scrollKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final scroll = SingleChildScrollView(
      key: _scrollKey,
      padding: widget.padding,
      child: widget.child,
    );
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (note) => _measure(note.depth, note.metrics),
      child: NotificationListener<ScrollNotification>(
        onNotification: (note) => _measure(note.depth, note.metrics),
        child: _before <= 0 && _after <= 0
            ? scroll
            : ShaderMask(
                key: widget.fadeKey,
                blendMode: BlendMode.dstIn,
                shaderCallback: _fade,
                child: scroll,
              ),
      ),
    );
  }
}
