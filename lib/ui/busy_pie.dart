import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'settings_rows.dart' show SettingsPie;

/// The app's 14 px clock face, filling round while the work goes on. Still,
/// a quarter full, when the system asks for less motion.
class BusyPie extends StatefulWidget {
  const BusyPie({super.key, this.least = 0, this.stepped = false});

  /// The smallest wedge it turns from, so that where an empty face would
  /// read as something else, such as a box in a row, it never shows one.
  final double least;

  /// Fills in [steps] a cycle, one every [step], repainting only itself,
  /// for work that can go on for minutes on battery: drawn smoothly, the
  /// face asks for every frame the screen shows, up to 120 a second.
  final bool stepped;

  static const int steps = 8;
  static const Duration step = Duration(milliseconds: 200);

  @override
  State<BusyPie> createState() => _BusyPieState();
}

class _BusyPieState extends State<BusyPie> with SingleTickerProviderStateMixin {
  late final AnimationController _turn = AnimationController(
    vsync: this,
    duration: BusyPie.step * BusyPie.steps,
  );
  Timer? _stepper;
  int _at = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _follow();
  }

  @override
  void didUpdateWidget(BusyPie oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stepped != widget.stepped) _follow();
  }

  void _follow() {
    final still = MediaQuery.disableAnimationsOf(context);
    if (still || widget.stepped) {
      _turn.stop();
    } else if (!_turn.isAnimating) {
      unawaited(_turn.repeat());
    }
    if (still || !widget.stepped) {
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
    _turn.dispose();
    super.dispose();
  }

  // Short of full: a full face is the allowance pie's "used up".
  double _fraction(double turn) => widget.least + turn * (0.95 - widget.least);

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return const SettingsPie(fraction: 0.25);
    }
    if (widget.stepped) {
      return RepaintBoundary(
        child: SettingsPie(fraction: _fraction(_at / (BusyPie.steps - 1))),
      );
    }
    return AnimatedBuilder(
      animation: _turn,
      builder: (context, _) => SettingsPie(fraction: _fraction(_turn.value)),
    );
  }
}
