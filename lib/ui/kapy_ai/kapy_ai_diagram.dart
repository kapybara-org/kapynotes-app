import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/answer_markdown.dart';
import '../../core/theme.dart';

/// A diagram an answer wrote as arrows (`:::diagram`, lines of
/// `A -> B: words` and `A: words`), drawn by the app as boxes and arrows.
///
/// Steps in order, each with one arrow in and one out, run left to right
/// and wrap onto the next row where the answer is too narrow. Anything else
/// lays out top to bottom in layers, each box below everything that points
/// to it. A step's own words (`Rossio: 9:11 AM`) are its box's second line,
/// the first step's too. So are the words on an arrow, under the box it
/// points to ("Rossio → Sintra: 9:50 AM" is Sintra over 9:50 AM), after the
/// step's own; a box that several arrows with different words point to
/// lists each, after where it comes from. Every name and word can be
/// selected and copied.
///
/// While the answer is still writing it, it is a frame of a fixed height,
/// which fills in once the diagram is whole.
class KapyAiDiagram extends StatelessWidget {
  const KapyAiDiagram(this.diagram, {super.key});

  final AnswerDiagram diagram;

  /// How tall the frame is while the diagram is being written: one row of
  /// boxes with a second line.
  static const double openHeight = 50;

  /// Past this a box's words wrap.
  static const double widestBox = 220;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (diagram.open) {
      return Container(
        key: const ValueKey('kapy-ai-diagram-open'),
        height: openHeight,
        decoration: BoxDecoration(
          color: palette.codePanel,
          border: Border.all(color: palette.controlBorder),
          borderRadius: BorderRadius.circular(10),
        ),
      );
    }
    final shape = DiagramShape.of(diagram.links, notes: diagram.notes);
    Widget box(int node) => _Box(
      key: ValueKey('kapy-ai-diagram-box-$node'),
      name: shape.names[node],
      note: shape.notes[node],
    );
    final arrow = CustomPaint(
      size: const Size(22, 12),
      painter: _ArrowPainter(palette.textTertiary),
    );
    final Widget drawing;
    if (shape.chain case final chain?) {
      drawing = Wrap(
        key: const ValueKey('kapy-ai-diagram-chain'),
        spacing: 6,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final (i, node) in chain.indexed)
            if (i == 0)
              box(node)
            else
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  arrow,
                  Flexible(child: box(node)),
                ],
              ),
        ],
      );
    } else {
      final order = shape.order;
      drawing = _Layers(
        key: const ValueKey('kapy-ai-diagram-layers'),
        layers: [for (final node in order) shape.layers[node]],
        edges: [
          for (final (from, to) in shape.edges)
            (order.indexOf(from), order.indexOf(to)),
        ],
        color: palette.textTertiary,
        children: [for (final node in order) box(node)],
      );
    }
    return Semantics(
      container: true,
      label: shape.spoken,
      excludeSemantics: true,
      child: Align(alignment: AlignmentDirectional.centerStart, child: drawing),
    );
  }
}

/// What a diagram's arrows make: its boxes, the arrows between them, and
/// how they lay out.
@immutable
class DiagramShape {
  const DiagramShape._({
    required this.names,
    required this.notes,
    required this.edges,
    required this.chain,
    required this.layers,
    required this.order,
    required this.spoken,
  });

  /// [links], at most [answerDiagramLinksMax] of them, as boxes and arrows,
  /// with each step's own words in [notes] by its name.
  factory DiagramShape.of(
    List<AnswerLink> links, {
    Map<String, String> notes = const {},
  }) {
    final kept = links.take(answerDiagramLinksMax).toList();
    final names = <String>[];
    final index = <String, int>{};
    int node(String name) => index.putIfAbsent(name, () {
      names.add(name);
      return names.length - 1;
    });
    final edges = [
      for (final link in kept) (node(link.from.trim()), node(link.to.trim())),
    ];
    final n = names.length;
    final ins = List.generate(n, (_) => <int>[]);
    final outs = List.generate(n, (_) => <int>[]);
    for (final (from, to) in edges) {
      outs[from].add(to);
      ins[to].add(from);
    }

    // The second line of each box: its own words, then the words on the
    // arrows into it.
    final seconds = List<String?>.filled(n, null);
    for (var to = 0; to < n; to++) {
      final own = notes[names[to]]?.trim();
      final said = [
        for (final (i, link) in kept.indexed)
          if (edges[i].$2 == to && link.label != null && link.label != own)
            (edges[i].$1, link.label!),
      ];
      final words = {for (final (_, label) in said) label};
      final lines = [
        if (own != null && own.isNotEmpty) own,
        if (words.length == 1)
          words.single
        else
          for (final (from, label) in said)
            '${plainInline(names[from])}: $label',
      ];
      if (lines.isNotEmpty) seconds[to] = lines.join('\n');
    }

    // Steps in order: one start, each one in and one out, all reached.
    List<int>? chain;
    if (edges.length == n - 1 &&
        ins.every((i) => i.length <= 1) &&
        outs.every((o) => o.length <= 1)) {
      final starts = [
        for (var i = 0; i < n; i++)
          if (ins[i].isEmpty) i,
      ];
      if (starts.length == 1) {
        final walk = [starts.single];
        while (outs[walk.last].isNotEmpty && walk.length <= n) {
          walk.add(outs[walk.last].single);
        }
        if (walk.length == n) chain = walk;
      }
    }

    // Layers: an arrow that closes a loop is set aside, then each box sits
    // one below the lowest box pointing to it.
    final back = <(int, int)>{};
    final state = List.filled(n, 0);
    void visit(int from) {
      state[from] = 1;
      for (final to in outs[from]) {
        if (state[to] == 1) {
          back.add((from, to));
        } else if (state[to] == 0) {
          visit(to);
        }
      }
      state[from] = 2;
    }

    for (var i = 0; i < n; i++) {
      if (state[i] == 0 && ins[i].isEmpty) visit(i);
    }
    for (var i = 0; i < n; i++) {
      if (state[i] == 0) visit(i);
    }
    final forward = [
      for (final edge in edges)
        if (!back.contains(edge) && edge.$1 != edge.$2) edge,
    ];
    final layers = List.filled(n, 0);
    for (var pass = 0; pass < n; pass++) {
      var moved = false;
      for (final (from, to) in forward) {
        if (layers[to] < layers[from] + 1) {
          layers[to] = layers[from] + 1;
          moved = true;
        }
      }
      if (!moved) break;
    }

    // Within a layer, each box under the boxes that point to it.
    final place = List.filled(n, 0.0);
    final order = <int>[];
    final deepest = layers.fold(0, math.max);
    for (var layer = 0; layer <= deepest; layer++) {
      final row = [
        for (var i = 0; i < n; i++)
          if (layers[i] == layer) i,
      ];
      double under(int node) {
        final above = [
          for (final (from, to) in forward)
            if (to == node) place[from],
        ];
        return above.isEmpty
            ? node.toDouble() / math.max(1, n)
            : above.reduce((a, b) => a + b) / above.length;
      }

      final keys = {for (final node in row) node: under(node)};
      row.sort((a, b) {
        final by = keys[a]!.compareTo(keys[b]!);
        return by != 0 ? by : a.compareTo(b);
      });
      for (final (i, node) in row.indexed) {
        place[node] = row.length == 1 ? 0.5 : i / (row.length - 1);
      }
      order.addAll(row);
    }

    String step(int node) =>
        [plainInline(names[node]), ...?seconds[node]?.split('\n')].join(', ');
    final spoken = chain != null
        ? chain.map(step).join(', then ')
        : [
            for (final link in kept)
              [
                '${plainInline(link.from.trim())} to '
                    '${plainInline(link.to.trim())}',
                if (link.label != null) link.label,
              ].join(', '),
            for (var i = 0; i < n; i++)
              if (notes[names[i]]?.trim() case final own? when own.isNotEmpty)
                '${plainInline(names[i])}, $own',
          ].join('. ');
    return DiagramShape._(
      names: names,
      notes: seconds,
      edges: edges,
      chain: chain,
      layers: layers,
      order: order,
      spoken: spoken,
    );
  }

  /// Each box's name, in the order the arrows first name it.
  final List<String> names;

  /// Each box's second line, or null.
  final List<String?> notes;

  /// The arrows, from and to, as indexes into [names].
  final List<(int, int)> edges;

  /// The boxes in order when the arrows are steps one after another, or
  /// null.
  final List<int>? chain;

  /// Each box's layer from the top, for a diagram that isn't a [chain].
  final List<int> layers;

  /// The boxes layer by layer, and left to right within each.
  final List<int> order;

  /// What a screen reader says: each arrow, where from, where to and its
  /// words.
  final String spoken;
}

class _Box extends StatelessWidget {
  const _Box({super.key, required this.name, required this.note});

  final String name;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      constraints: const BoxConstraints(maxWidth: KapyAiDiagram.widestBox),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: palette.codePanel,
        border: Border.all(color: palette.controlBorder),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: 2,
        children: [
          Text(
            plainInline(name),
            textAlign: TextAlign.center,
            style: ladder(
              TextRole.body.inColor(palette.textPrimary, line: 16),
              AppWeight.medium,
            ),
          ),
          if (note case final note?)
            Text(
              note,
              textAlign: TextAlign.center,
              style: TextRole.secondary.inColor(palette.textTertiary, line: 16),
            ),
        ],
      ),
    );
  }
}

/// The arrow between two steps, Paper's 22 by 12.
class _ArrowPainter extends CustomPainter {
  const _ArrowPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final y = size.height / 2;
    canvas
      ..drawLine(Offset(1, y), Offset(size.width - 2, y), paint)
      ..drawPath(
        Path()
          ..moveTo(size.width - 7, y - 4.5)
          ..lineTo(size.width - 2, y)
          ..lineTo(size.width - 7, y + 4.5),
        paint,
      );
  }

  @override
  bool shouldRepaint(_ArrowPainter old) => old.color != color;
}

/// Boxes in layers top to bottom, each layer's centred and wrapping onto
/// another row when it is wider than the answer, with an arrow drawn from
/// each box to each it points to.
class _Layers extends MultiChildRenderObjectWidget {
  const _Layers({
    super.key,
    required this.layers,
    required this.edges,
    required this.color,
    required super.children,
  });

  /// Each child's layer, in order: the children come layer by layer.
  final List<int> layers;
  final List<(int, int)> edges;
  final Color color;

  @override
  _RenderLayers createRenderObject(BuildContext context) =>
      _RenderLayers(layers: layers, edges: edges, color: color);

  @override
  void updateRenderObject(BuildContext context, _RenderLayers renderObject) {
    renderObject
      ..layers = layers
      ..edges = edges
      ..color = color;
  }
}

class _LayersParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderLayers extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _LayersParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _LayersParentData> {
  _RenderLayers({
    required List<int> layers,
    required List<(int, int)> edges,
    required Color color,
  }) : _layers = layers,
       _edges = edges,
       _color = color;

  static const double _across = 12;
  static const double _rowGap = 12;
  static const double _layerGap = 28;

  List<int> _layers;
  set layers(List<int> value) {
    if (listEquals(value, _layers)) return;
    _layers = value;
    markNeedsLayout();
  }

  List<(int, int)> _edges;
  set edges(List<(int, int)> value) {
    if (listEquals(value, _edges)) return;
    _edges = value;
    markNeedsPaint();
  }

  Color _color;
  set color(Color value) {
    if (value == _color) return;
    _color = value;
    markNeedsPaint();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _LayersParentData) {
      child.parentData = _LayersParentData();
    }
  }

  /// Where each child goes for [constraints], given its size, and the size
  /// of the whole.
  (List<Offset>, Size) _arrange(
    BoxConstraints constraints,
    Size Function(RenderBox child, BoxConstraints constraints) sizeOf,
  ) {
    final most = constraints.hasBoundedWidth
        ? constraints.maxWidth
        : double.infinity;
    final loose = BoxConstraints(
      maxWidth: math.min(KapyAiDiagram.widestBox, most),
    );
    final sizes = <Size>[];
    for (var child = firstChild; child != null; child = childAfter(child)) {
      sizes.add(sizeOf(child, loose));
    }
    final rows = <List<int>>[];
    for (var i = 0; i < sizes.length; i++) {
      final row = rows.lastOrNull;
      final sameLayer = row != null && _layers[row.first] == _layers[i];
      final width = row == null
          ? 0.0
          : row.fold(-_across, (sum, j) => sum + _across + sizes[j].width);
      if (sameLayer && width + _across + sizes[i].width <= most) {
        row.add(i);
      } else {
        rows.add([i]);
      }
    }
    final widths = [
      for (final row in rows)
        row.fold(-_across, (sum, j) => sum + _across + sizes[j].width),
    ];
    final wide = math.min(most, widths.fold(0.0, math.max));
    final offsets = List.filled(sizes.length, Offset.zero);
    var y = 0.0;
    for (final (r, row) in rows.indexed) {
      if (r > 0) {
        y += _layers[row.first] == _layers[rows[r - 1].first]
            ? _rowGap
            : _layerGap;
      }
      final tall = row.fold(0.0, (most, j) => math.max(most, sizes[j].height));
      var x = math.max(0.0, (wide - widths[r]) / 2);
      for (final j in row) {
        offsets[j] = Offset(x, y + (tall - sizes[j].height) / 2);
        x += sizes[j].width + _across;
      }
      y += tall;
    }
    return (offsets, constraints.constrain(Size(wide, y)));
  }

  @override
  void performLayout() {
    final (offsets, whole) = _arrange(constraints, (child, loose) {
      child.layout(loose, parentUsesSize: true);
      return child.size;
    });
    var i = 0;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      (child.parentData! as _LayersParentData).offset = offsets[i++];
    }
    size = whole;
  }

  @override
  Size computeDryLayout(covariant BoxConstraints constraints) =>
      _arrange(constraints, (child, loose) => child.getDryLayout(loose)).$2;

  @override
  double computeMinIntrinsicWidth(double height) {
    var most = 0.0;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      most = math.max(
        most,
        math.min(
          KapyAiDiagram.widestBox,
          child.getMinIntrinsicWidth(double.infinity),
        ),
      );
    }
    return most;
  }

  @override
  double computeMaxIntrinsicWidth(double height) => _arrange(
    const BoxConstraints(),
    (child, loose) => child.getDryLayout(loose),
  ).$2.width;

  @override
  double computeMinIntrinsicHeight(double width) =>
      getDryLayout(BoxConstraints(maxWidth: width)).height;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      getDryLayout(BoxConstraints(maxWidth: width)).height;

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) {
    final boxes = <Rect>[];
    for (var child = firstChild; child != null; child = childAfter(child)) {
      final at = (child.parentData! as _LayersParentData).offset;
      boxes.add((offset + at) & child.size);
    }
    final paint = Paint()
      ..color = _color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final (from, to) in _edges) {
      if (from == to || from < 0 || to < 0) continue;
      final a = boxes[from];
      final b = boxes[to];
      final (Offset start, Offset end) = b.top >= a.bottom
          ? (a.bottomCenter, b.topCenter)
          : b.bottom <= a.top
          ? (a.topCenter, b.bottomCenter)
          : b.left >= a.right
          ? (a.centerRight, b.centerLeft)
          : (a.centerLeft, b.centerRight);
      final line = end - start;
      if (line.distance < 8) continue;
      final along = line / line.distance;
      final across = Offset(-along.dy, along.dx);
      final tail = start + along * 3;
      final head = end - along * 3;
      context.canvas
        ..drawLine(tail, head, paint)
        ..drawPath(
          Path()
            ..moveTo(
              (head - along * 5 + across * 4.5).dx,
              (head - along * 5 + across * 4.5).dy,
            )
            ..lineTo(head.dx, head.dy)
            ..lineTo(
              (head - along * 5 - across * 4.5).dx,
              (head - along * 5 - across * 4.5).dy,
            ),
          paint,
        );
    }
    defaultPaint(context, offset);
  }
}
