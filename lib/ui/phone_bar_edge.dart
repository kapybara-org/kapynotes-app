import 'package:material_ui/material_ui.dart';

class PhoneBarRoom extends InheritedWidget {
  const PhoneBarRoom({super.key, required this.height, required super.child});

  final double height;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PhoneBarRoom>()?.height ?? 0;

  @override
  bool updateShouldNotify(PhoneBarRoom old) => height != old.height;
}

class PhoneBarEdge extends StatelessWidget {
  const PhoneBarEdge({super.key, required this.ground});

  final Color ground;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            ground.withValues(alpha: 0),
            ground.withValues(alpha: 0.54),
            ground.withValues(alpha: 0.74),
          ],
          stops: const [0, 0.32, 1],
        ),
      ),
    ),
  );
}
