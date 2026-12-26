import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/toast.dart';
import 'context_menu.dart';
import 'glass_motion.dart';
import 'window_pane.dart';

/// The rail with the notes list, in one pane inset from the window's edges,
/// and the page: side by side, with the pane's edge to drag, where the window
/// has room for both, and the list over the page where it has not (Liquid
/// Glass, Final M1).
///
/// The width is owned by the caller so it can be persisted. A drag moves the
/// edge here and reports where it ended, so each frame of it lays the panes
/// out again without rebuilding them or writing the width.
class SplitView extends StatefulWidget {
  const SplitView({
    super.key,
    required this.rail,
    required this.railWidth,
    required this.sidebar,
    required this.body,
    required this.sidebarWidth,
    required this.onWidthChanged,
    required this.onHide,
    required this.sidebarVisible,
    this.overlay = false,
    this.minSidebarWidth = 150,
    this.maxSidebarWidth = 420,
  });

  /// The spaces, at the pane's left, always shown.
  final Widget rail;
  final double railWidth;
  final Widget sidebar;
  final Widget body;
  final double sidebarWidth;
  final ValueChanged<double> onWidthChanged;
  final VoidCallback onHide;
  final bool sidebarVisible;

  /// Whether the sidebar opens over the body rather than beside it, for a
  /// window with no room for both. The body keeps its whole width, dimmed
  /// behind the sidebar, which takes the keyboard from it, and a click on it or
  /// Escape hides the sidebar again through [onHide]. Nothing of the sidebar is
  /// built while it is hidden.
  final bool overlay;
  final double minSidebarWidth;
  final double maxSidebarWidth;

  /// The shortest the sidebar beside the body is laid out. A phone on its side
  /// with the keyboard up leaves less, and the sidebar is cut off at the
  /// bottom rather than squeezed.
  static const double minSidebarHeight = 240;

  @override
  State<SplitView> createState() => _SplitViewState();
}

class _SplitViewState extends State<SplitView>
    with SingleTickerProviderStateMixin {
  /// The least of the body the sidebar leaves beside it.
  static const double _minBodyWidth = 320;

  /// The least of the body an open overlay leaves in view, for the click that
  /// closes it to land on.
  static const double _minBodyInView = 48;

  bool _hovering = false;

  final FocusNode _overlayFocus = FocusNode(
    debugLabel: 'sidebar-overlay',
    skipTraversal: true,
  );

  /// Where the divider is while it is being dragged.
  double? _dragWidth;

  bool get _dragging => _dragWidth != null;

  /// How far open the notes list is: it springs open and shut as glass
  /// does (glass-motion.md), beside the page or over it.
  late final _open = GlassSpring(
    GlassMotion.morph,
    value: widget.sidebarVisible ? 1 : 0,
  );

  /// Reduce Motion's fade of the list as it comes, 0 to 1.
  double _fade = 1;

  late final _springs = GlassSpringTicker(this, (seconds) {
    if (_fade < 1) {
      _fade = math.min(
        1,
        _fade + seconds / (GlassMotion.fade.inMicroseconds / 1e6),
      );
    }
    setState(() {});
  })..keepAwake = () => _fade < 1;

  /// Whether the window has just come: the list takes its place at once.
  bool _settling = true;

  @override
  void initState() {
    super.initState();
    GlassMotion.afterFirstFrames(() => _settling = false);
    _springs.springs.add(_open);
  }

  @override
  void didUpdateWidget(SplitView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.sidebarVisible != oldWidget.sidebarVisible) {
      final to = widget.sidebarVisible ? 1.0 : 0.0;
      if (_settling) {
        _open.snap(to);
      } else {
        if (GlassMotion.still(context)) {
          _open.snap(to);
          if (widget.sidebarVisible) _fade = 0;
        } else {
          _open.target = to;
        }
        _springs.wake();
      }
    }
    if (!widget.overlay || !widget.sidebarVisible) return;
    if (oldWidget.overlay && oldWidget.sidebarVisible) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _overlayFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _springs.dispose();
    _overlayFocus.dispose();
    super.dispose();
  }

  void _endDrag() {
    final width = _dragWidth;
    if (width == null) return;
    setState(() => _dragWidth = null);
    widget.onWidthChanged(width);
  }

  @override
  Widget build(BuildContext context) => KapyMenuPane(
    left: WindowPane.inset + widget.railWidth,
    child: _panes(context),
  );

  Widget _panes(BuildContext context) {
    final palette = context.palette;
    final overlay = widget.overlay;
    const inset = WindowPane.inset;

    return LayoutBuilder(
      builder: (context, constraints) {
        final room =
            constraints.maxWidth -
            widget.railWidth -
            inset -
            (overlay ? _minBodyInView : _minBodyWidth);
        double clamped(double value) => value.clamp(
          widget.minSidebarWidth,
          room.clamp(widget.minSidebarWidth, widget.maxSidebarWidth),
        );
        final width = clamped(_dragWidth ?? widget.sidebarWidth);
        final shown = widget.sidebarVisible;
        final beside = shown && !overlay;
        // Over the page it may pass its mark a little; beside, where the
        // page gives way to it, it stops there.
        final open = overlay
            ? math.max(0.0, _open.value)
            : _open.value.clamp(0.0, 1.0);
        final listHeight = math.max(
          constraints.maxHeight - 2 * inset,
          SplitView.minSidebarHeight,
        );
        final paneEnd =
            inset +
            widget.railWidth +
            (overlay || _dragging && !beside
                ? 0
                : _dragging
                ? width
                : width * open);

        Widget pane = WindowPane(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: widget.railWidth, child: widget.rail),
              SizedBox(
                width: _dragging ? width : width * open,
                child: ExcludeFocus(
                  excluding: !shown,
                  child: ClipRect(
                    child: OverflowBox(
                      alignment: Alignment.topLeft,
                      minWidth: width,
                      maxWidth: width,
                      minHeight: listHeight,
                      maxHeight: listHeight,
                      child: overlay && !shown && open == 0
                          ? const SizedBox.shrink()
                          : GlassFade(
                              opacity: Curves.easeOut.transform(_fade),
                              child: widget.sidebar,
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
        if (overlay && shown) {
          pane = Actions(
            actions: {
              DismissIntent: CallbackAction<DismissIntent>(
                onInvoke: (_) => widget.onHide(),
              ),
            },
            child: Focus(focusNode: _overlayFocus, child: pane),
          );
        }

        return Stack(
          children: [
            Positioned.fill(
              child: Padding(
                padding: EdgeInsets.only(left: paneEnd),
                child: ExcludeFocus(
                  excluding: overlay && shown,
                  child: widget.body,
                ),
              ),
            ),
            if (overlay && shown)
              Positioned.fill(
                child: ModalBarrier(
                  key: const ValueKey('sidebar-overlay-barrier'),
                  color: palette.scrim,
                  onDismiss: widget.onHide,
                ),
              ),
            Positioned(
              left: inset,
              top: inset,
              bottom: inset,
              child: ToastClearance.beside(child: pane),
            ),
            if (beside)
              Positioned(
                left: paneEnd - 7.5,
                top: inset + WindowPane.radius,
                bottom: inset + WindowPane.radius,
                width: 15,
                child: Semantics(
                  button: true,
                  label: 'Resize notes sidebar',
                  hint: 'Drag to resize. Click to hide notes.',
                  child: Tooltip(
                    message: 'Drag to resize. Click to hide notes.',
                    child: MouseRegion(
                      cursor: SystemMouseCursors.resizeLeftRight,
                      onEnter: (_) => setState(() => _hovering = true),
                      onExit: (_) => setState(() => _hovering = false),
                      child: GestureDetector(
                        key: const ValueKey('sidebar-divider'),
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.onHide,
                        onHorizontalDragStart: (_) =>
                            setState(() => _dragWidth = width),
                        onHorizontalDragUpdate: (details) => setState(
                          () => _dragWidth = clamped(
                            _dragWidth! + details.delta.dx,
                          ),
                        ),
                        onHorizontalDragEnd: (_) => _endDrag(),
                        onHorizontalDragCancel: _endDrag,
                        child: Center(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 120),
                            width: _dragging || _hovering ? 1.5 : 0.5,
                            decoration: BoxDecoration(
                              color: _dragging || _hovering
                                  ? Theme.of(context).colorScheme.primary
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(
                                AppRadii.pill,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
