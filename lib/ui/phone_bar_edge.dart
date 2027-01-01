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
  const PhoneBarEdge({
    super.key,
    required this.ground,
    this.navigation = false,
  });

  static const shoulder = 16.0;
  final Color ground;
  final bool navigation;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: LayoutBuilder(
      builder: (context, constraints) => DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: navigation
                ? [
                    ground.withValues(alpha: 0),
                    ground.withValues(alpha: 0.90),
                    ground.withValues(alpha: 0.94),
                    ground.withValues(alpha: 0.86),
                  ]
                : [
                    ground.withValues(alpha: 0),
                    ground.withValues(alpha: 0.54),
                    ground.withValues(alpha: 0.74),
                  ],
            stops: navigation
                ? [
                    0,
                    shoulder / constraints.maxHeight,
                    (shoulder + 24) / constraints.maxHeight,
                    1,
                  ]
                : const [0, 0.32, 1],
          ),
        ),
      ),
    ),
  );
}
