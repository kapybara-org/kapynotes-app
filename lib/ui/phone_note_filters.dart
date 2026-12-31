import 'package:flutter/gestures.dart' show Drag, DragStartDetails;
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

class PhoneNoteFilters extends StatefulWidget {
  const PhoneNoteFilters({
    super.key,
    required this.titleButton,
    required this.builder,
    this.selection,
  });

  final bool titleButton;
  final Widget? selection;
  final Widget Function(PhoneNoteFiltersState filters) builder;

  static PhoneNoteFiltersState? maybeOf(BuildContext context) =>
      context.findAncestorStateOfType<PhoneNoteFiltersState>();

  @override
  State<PhoneNoteFilters> createState() => PhoneNoteFiltersState();
}

class PhoneNoteFiltersState extends State<PhoneNoteFilters>
    with SingleTickerProviderStateMixin {
  late final _amount = AnimationController(vsync: this);
  late final _scroll = _FilterScrollController(this);
  final _row = GlobalKey();
  Drag? _barDrag;

  @override
  void dispose() {
    _scroll.dispose();
    _amount.dispose();
    super.dispose();
  }

  void _settle(bool open) {
    final target = open ? 1.0 : 0.0;
    if (MediaQuery.disableAnimationsOf(context)) {
      _amount.value = target;
    } else {
      _amount.animateTo(
        target,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void toggle() => _settle(_amount.value < .5);

  double _drag(double delta) {
    if (delta > 0 && _amount.value == 1) return 0;
    final extent = _row.currentContext?.size?.height ?? 44;
    final height = _amount.value * extent + delta;
    _amount.value = height / extent;
    if (widget.selection != null && delta < 0) return delta;
    return height < 0 ? height : 0;
  }

  Animation<double> get amount => _amount.view;

  Widget reveal(Widget controls) => GestureDetector(
    excludeFromSemantics: true,
    onVerticalDragStart: (details) {
      if (_scroll.positions.length == 1) {
        _barDrag = _scroll.position.drag(details, () => _barDrag = null);
      }
    },
    onVerticalDragUpdate: (details) => _barDrag?.update(details),
    onVerticalDragEnd: (details) => _barDrag?.end(details),
    onVerticalDragCancel: () => _barDrag?.cancel(),
    child: LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: constraints.maxWidth * .65),
            child: AnimatedSize(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 150),
              alignment: Alignment.centerLeft,
              curve: Curves.easeOutCubic,
              child: widget.selection == null
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(left: 20),
                      child: widget.selection,
                    ),
            ),
          ),
          Expanded(
            child: AnimatedBuilder(
              animation: _amount,
              child: KeyedSubtree(key: _row, child: controls),
              builder: (context, child) => _amount.value == 0
                  ? const SizedBox.shrink()
                  : ClipRect(
                      child: Align(
                        alignment: Alignment.bottomLeft,
                        heightFactor: _amount.value,
                        child: widget.selection == null
                            ? child
                            : FadeTransition(opacity: _amount, child: child),
                      ),
                    ),
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) =>
      PrimaryScrollController(controller: _scroll, child: widget.builder(this));
}

class _FilterScrollController extends ScrollController {
  _FilterScrollController(this.filters);

  final PhoneNoteFiltersState filters;

  @override
  ScrollPosition createScrollPosition(
    ScrollPhysics physics,
    ScrollContext context,
    ScrollPosition? oldPosition,
  ) => _FilterPosition(
    filters: filters,
    physics: const AlwaysScrollableScrollPhysics().applyTo(physics),
    context: context,
    oldPosition: oldPosition,
  );
}

class _FilterPosition extends ScrollPositionWithSingleContext {
  _FilterPosition({
    required this.filters,
    required super.physics,
    required super.context,
    super.oldPosition,
  });

  final PhoneNoteFiltersState filters;
  bool _fromTop = false;
  bool _pulling = false;

  @override
  Drag drag(DragStartDetails details, VoidCallback dragCancelCallback) {
    _fromTop = pixels <= minScrollExtent;
    return super.drag(details, dragCancelCallback);
  }

  @override
  void applyUserOffset(double delta) {
    if (delta > 0
        ? _fromTop && pixels == minScrollExtent
        : filters._amount.value > 0) {
      _pulling = true;
      delta = filters._drag(delta);
      if (delta >= 0) return;
    }
    super.applyUserOffset(delta);
  }

  @override
  void goBallistic(double velocity) {
    if (_pulling) {
      _pulling = false;
      final amount = filters._amount.value;
      if (amount > 0 && amount < 1) {
        filters._settle(velocity.abs() > 400 ? velocity < 0 : amount >= .5);
      }
      if (amount > 0) velocity = 0;
    }
    super.goBallistic(velocity);
  }

  @override
  void dispose() {
    final amount = filters._amount.value;
    if (_pulling && amount > 0 && amount < 1) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (filters.mounted) filters._settle(amount >= .5);
      });
    }
    super.dispose();
  }
}

class PhoneFilterTitle extends StatelessWidget {
  const PhoneFilterTitle({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final filters = PhoneNoteFilters.maybeOf(context);
    if (filters == null || !filters.widget.titleButton) return child;
    return ListenableBuilder(
      listenable: filters._amount,
      child: child,
      builder: (context, child) {
        final open = filters._amount.value >= .5;
        return Semantics(
          button: true,
          expanded: open,
          hint: open ? 'Hide filters' : 'Show filters',
          child: GestureDetector(
            key: const ValueKey('phone-filter-title'),
            behavior: HitTestBehavior.opaque,
            onTap: filters.toggle,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  Flexible(child: child!),
                  KapyIcon(
                    open
                        ? KapyIcons.chevronUpRounded
                        : KapyIcons.chevronDownRounded,
                    size: 14,
                    color: context.palette.textQuiet,
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
