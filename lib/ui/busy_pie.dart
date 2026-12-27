import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'settings_rows.dart' show SettingsPie;

/// The app's 14 px clock face, filling round while the work goes on. Still,
/// a quarter full, when the system asks for less motion.
class BusyPie extends StatefulWidget {
  const BusyPie({super.key, this.least = 0});

  /// The smallest wedge it turns from, so that where an empty face would
  /// read as something else, such as a box in a row, it never shows one.
  final double least;

  @override
  State<BusyPie> createState() => _BusyPieState();
}

class _BusyPieState extends State<BusyPie> with SingleTickerProviderStateMixin {
  late final AnimationController _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1600),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _turn.stop();
    } else if (!_turn.isAnimating) {
      unawaited(_turn.repeat());
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return const SettingsPie(fraction: 0.25);
    }
    // Short of full: a full face is the allowance pie's "used up".
    return AnimatedBuilder(
      animation: _turn,
      builder: (context, _) => SettingsPie(
        fraction: widget.least + _turn.value * (0.95 - widget.least),
      ),
    );
  }
}
