import 'package:material_ui/material_ui.dart';

class KapyCallInset extends InheritedWidget {
  const KapyCallInset({
    super.key,
    required this.system,
    required this.extra,
    required super.child,
  });

  final double system;
  final double extra;
  double get top => system + extra;
  static const height = 60.0;
  static const gap = 6.0;
  static const margin = 12.0;
  static const maxWidth = 440.0;
  static const space = height + 2 * gap;

  static KapyCallInset? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<KapyCallInset>();

  @override
  bool updateShouldNotify(KapyCallInset oldWidget) =>
      system != oldWidget.system || extra != oldWidget.extra;
}
