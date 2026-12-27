import 'package:material_ui/material_ui.dart';

/// The finger, drawn over the app for the recording: a simulator's own
/// recording shows no touches, and the test's swipes don't come from it.
class Touches extends StatefulWidget {
  const Touches({super.key, required this.child});

  final Widget child;

  @override
  State<Touches> createState() => _TouchesState();
}

class _TouchesState extends State<Touches> {
  final _down = <int, Offset>{};

  void _put(PointerEvent event) =>
      setState(() => _down[event.pointer] = event.localPosition);

  void _lift(PointerEvent event) => setState(() => _down.remove(event.pointer));

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _put,
      onPointerMove: _put,
      onPointerUp: _lift,
      onPointerCancel: _lift,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          for (final at in _down.values)
            Positioned(
              left: at.dx - 22,
              top: at.dy - 22,
              child: const IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color(0x55000000),
                    border: Border.fromBorderSide(
                      BorderSide(color: Color(0xCCFFFFFF), width: 2),
                    ),
                  ),
                  child: SizedBox.square(dimension: 44),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
