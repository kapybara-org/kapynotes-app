import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'settings_rows.dart' show SettingsPie;

/// The app's 14 px clock face, filling round while the work goes on. Still,
/// a quarter full, when the system asks for less motion.
///
/// It fills in [steps] a cycle, one every [step], repainting only itself:
/// the work it waits on can go on for minutes on battery, and drawn smoothly
/// the face would ask for every frame the screen shows, up to 120 a second.
class BusyPie extends StatefulWidget {
  const BusyPie({super.key, this.least = 0});

  /// The smallest wedge it turns from, so that where an empty face would
  /// read as something else, such as a box in a row, it never shows one.
  final double least;

  static const int steps = 8;
  static const Duration step = Duration(milliseconds: 200);

  @override
  State<BusyPie> createState() => _BusyPieState();
}

class _BusyPieState extends State<BusyPie> {
  Timer? _stepper;
  int _at = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _stepper?.cancel();
      _stepper = null;
    } else {
      _stepper ??= Timer.periodic(
        BusyPie.step,
        (_) => setState(() => _at = (_at + 1) % BusyPie.steps),
      );
    }
  }

  @override
  void dispose() {
    _stepper?.cancel();
    super.dispose();
  }

  // Short of full: a full face is the allowance pie's "used up".
  double get _fraction =>
      widget.least + _at / (BusyPie.steps - 1) * (0.95 - widget.least);

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return const SettingsPie(fraction: 0.25);
    }
    return RepaintBoundary(child: SettingsPie(fraction: _fraction));
  }
}
