import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Takes touches in a larger area than it lays out.
///
/// A control drawn small can have the 44 pt target a finger needs without
/// taking any room in its row: [reach] is how far past the child's edges a
/// touch still lands on it. A negative side takes that much back, so two
/// neighbours can share the space between them without either one stealing the
/// other's taps. The area stays inside whatever the parents lay out, so the
/// parents have to be at least that tall and wide.
class TouchReach extends SingleChildRenderObjectWidget {
  const TouchReach({super.key, required this.reach, required super.child});

  final EdgeInsets reach;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderTouchReach(reach);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderTouchReach renderObject,
  ) => renderObject.reach = reach;
}

class RenderTouchReach extends RenderProxyBox {
  RenderTouchReach(this._reach);

  EdgeInsets _reach;

  set reach(EdgeInsets value) {
    _reach = value;
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null ||
        !_reach.inflateRect(Offset.zero & size).contains(position)) {
      return false;
    }
    return child.hitTest(
      result,
      position: size.contains(position) ? position : size.center(Offset.zero),
    );
  }
}
