import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/window_chrome.dart';
import '../core/toast.dart';
import 'window_pane.dart';

/// A panel at the window's right, the one kind of side panel the app has:
/// Kapy AI's, the calendar's, and a list's note beside Tasks. It stands in a
/// [WindowPane] like the sidebar's, inset from the window's edges (Liquid
/// Glass, Final M3).
///
/// Where [beside] holds, it takes a column of its own, and with
/// [onWidthChanged] the pane's edge drags to change its width. Where it
/// doesn't, the pane lies over the page's right side, and with [onDismiss]
/// the page behind it dims and a click on it closes the panel.
///
/// The width is the caller's, so it can be kept. A drag moves the edge here
/// and reports where it ended, as the notes list's divider does.
class SidePanelDock extends StatefulWidget {
  const SidePanelDock({
    super.key,
    required this.panel,
    required this.child,
    required this.width,
    required this.beside,
    this.minWidth,
    this.maxWidth,
    this.onWidthChanged,
    this.resizeLabel,
    this.onDismiss,
    this.overlayKey,
  });

  final Widget panel;

  /// The page.
  final Widget child;
  final double width;
  final bool beside;
  final double? minWidth;
  final double? maxWidth;
  final ValueChanged<double>? onWidthChanged;

  /// What the drag handle is called to a screen reader.
  final String? resizeLabel;
  final VoidCallback? onDismiss;
  final Key? overlayKey;

  /// Whether a pane stands beside the page that holds [context], between it
  /// and the window's right edge.
  static bool besideOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PaneBeside>() != null;

  /// Whether what [context] holds lies over the page, on the floating card's
  /// well, rather than in a column of its own.
  static bool floats(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Floating>() != null;
  @override
  State<SidePanelDock> createState() => _SidePanelDockState();
}

class _SidePanelDockState extends State<SidePanelDock> {
  double? _dragWidth;
  bool _hovering = false;

  double _clamped(double value) => value
      .clamp(widget.minWidth ?? value, widget.maxWidth ?? value)
      .toDouble();

  void _endDrag() {
    final width = _dragWidth;
    if (width == null) return;
    setState(() => _dragWidth = null);
    widget.onWidthChanged?.call(width);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    if (widget.beside) {
      final width = _dragWidth ?? widget.width;
      final onWidthChanged = widget.onWidthChanged;
      final active = _dragWidth != null || _hovering;
      return Stack(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _PaneBeside(child: widget.child)),
              ToastClearance.beside(
                child: Container(
                  width: width,
                  padding: EdgeInsets.fromLTRB(
                    0,
                    WindowChrome.captionHeight + WindowPane.inset,
                    WindowPane.inset,
                    WindowPane.inset,
                  ),
                  child: WindowPane(child: widget.panel),
                ),
              ),
            ],
          ),
          if (onWidthChanged != null)
            Positioned(
              right: width - 7.5,
              top:
                  WindowChrome.captionHeight +
                  WindowPane.inset +
                  WindowPane.radius,
              bottom: WindowPane.inset + WindowPane.radius,
              width: 15,
              child: Semantics(
                label: widget.resizeLabel,
                hint: 'Drag to resize',
                child: MouseRegion(
                  cursor: SystemMouseCursors.resizeLeftRight,
                  onEnter: (_) => setState(() => _hovering = true),
                  onExit: (_) => setState(() => _hovering = false),
                  child: GestureDetector(
                    key: const ValueKey('side-panel-edge'),
                    behavior: HitTestBehavior.opaque,
                    onHorizontalDragStart: (_) =>
                        setState(() => _dragWidth = width),
                    onHorizontalDragUpdate: (details) => setState(
                      () =>
                          _dragWidth = _clamped(_dragWidth! - details.delta.dx),
                    ),
                    onHorizontalDragEnd: (_) => _endDrag(),
                    onHorizontalDragCancel: _endDrag,
                    child: Center(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        width: active ? 1.5 : 0.5,
                        decoration: BoxDecoration(
                          color: active
                              ? Theme.of(context).colorScheme.primary
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(AppRadii.pill),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    }
    final onDismiss = widget.onDismiss;
    // Over a page narrower than the panel and its margins, the panel takes
    // the page's width less the margins, rather than running off its left.
    return LayoutBuilder(
      builder: (context, box) => Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (onDismiss != null)
            Positioned.fill(
              child: ModalBarrier(
                key: const ValueKey('side-panel-barrier'),
                color: palette.scrim,
                onDismiss: onDismiss,
              ),
            ),
          Positioned(
            top: WindowChrome.captionHeight + WindowPane.inset,
            right: WindowPane.inset,
            bottom: WindowPane.inset,
            width: math.min(
              widget.width - WindowPane.inset,
              math.max(0.0, box.maxWidth - 2 * WindowPane.inset),
            ),
            child: ToastClearance.beside(
              child: WindowPane(
                key: widget.overlayKey,
                child: _Floating(child: widget.panel),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PaneBeside extends InheritedWidget {
  const _PaneBeside({required super.child});

  @override
  bool updateShouldNotify(_PaneBeside oldWidget) => false;
}

class _Floating extends InheritedWidget {
  const _Floating({required super.child});

  @override
  bool updateShouldNotify(_Floating oldWidget) => false;
}

/// A side panel's header: its name in the hand the panels are titled in,
/// where it has one, then its buttons, 28 square, over a hairline, as tall
/// as the page's bar beside it.
class SidePanelHeader extends StatelessWidget {
  const SidePanelHeader({super.key, this.title, required this.actions});

  final String? title;
  final List<Widget> actions;

  /// The header's buttons.
  static const button = (extent: 28.0, radius: 6.0);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      height: AppControlMetrics.scaleBar(context, 52),
      padding: const EdgeInsets.only(left: 16, right: 10),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: palette.pageBorder,
            width: AppHairline.of(context),
          ),
        ),
      ),
      child: Row(
        spacing: 2,
        children: [
          Expanded(
            child: title == null
                ? const SizedBox.shrink()
                : Semantics(
                    header: true,
                    child: Text(
                      title!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: handTitle(
                        size: 17,
                        line: 22,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
          ),
          ...actions,
        ],
      ),
    );
  }
}
