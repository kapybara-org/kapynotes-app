import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/toast.dart';
import 'context_menu.dart';
import 'glass_motion.dart';
import 'focus_mode.dart';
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
    this.railHidden = false,
    this.reveal,
    this.onRevealGone,
    this.minSidebarWidth = 150,
    this.maxSidebarWidth = 420,
    this.rowHeight,
  });

  /// The window's row across the top, where it runs across the whole window
  /// ([WindowChrome.rowAcross]): the pane stands under it, and the body
  /// takes the whole window, its row over the pane's top as well, with
  /// [PageStart] saying where the page beside the pane starts. Null keeps
  /// the pane inset from the window's top, beside the body.
  final double? rowHeight;

  /// The spaces, at the pane's left: shown unless [railHidden].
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

  /// Whether the pane with the rail and the list is put away, for Just the
  /// note: the body takes the whole window, in one motion with the pane
  /// sliding out. The list comes back over the body, with the rail, when
  /// [sidebarVisible] or [reveal] says so, and the body never moves for it.
  final bool railHidden;

  /// The pane brought back over the body while [railHidden], at the window's
  /// left edge. Unlike the list opened over the body, it leaves the body as
  /// it is and the keyboard in it.
  final EdgeReveal? reveal;

  /// Told when [reveal] goes while the keyboard was inside the pane, to give
  /// it back to the body.
  final VoidCallback? onRevealGone;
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

  /// Past the pane's edge, how far its shadow reaches: a pane put away slides
  /// that much further, so none of it is left at the window's edge.
  static const double _shadowRoom = 32;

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

  /// How far the pane stands beside the body: 1 as usual, 0 put away for
  /// Focus mode.
  late final _inPlace = GlassSpring(
    GlassMotion.morph,
    value: widget.railHidden ? 0 : 1,
  );

  /// How far the put-away pane has come back over the body.
  late final _over = GlassSpring(GlassMotion.morph, value: _overTarget);

  /// Reduce Motion's fade of the pane as it comes back over the body.
  double _paneFade = 1;

  late final _springs = GlassSpringTicker(this, (seconds) {
    final step = seconds / (GlassMotion.fade.inMicroseconds / 1e6);
    if (_fade < 1) _fade = math.min(1, _fade + step);
    if (_paneFade < 1) _paneFade = math.min(1, _paneFade + step);
    if (_over.value == 0 && _over.target == 0) _listOver = false;
    setState(() {});
  })..keepAwake = () => _fade < 1 || _paneFade < 1;

  /// Whether the window has just come: the list takes its place at once.
  bool _settling = true;

  /// Holds the pane, so a reveal knows whether the keyboard went into it.
  final FocusNode _paneArea = FocusNode(
    debugLabel: 'split-view-pane',
    skipTraversal: true,
    canRequestFocus: false,
  );

  /// Where the body began and how wide the list was the last time the pane
  /// stood beside it, which putting the pane away starts from.
  double _paneEndShown = 0;
  double _listWidthShown = 0;

  /// Whether the put-away pane holds the whole list, from the moment it is
  /// asked back until it has slid away again.
  bool _listOver = false;

  double get _overTarget =>
      widget.railHidden &&
          (widget.sidebarVisible || (widget.reveal?.shown ?? false))
      ? 1
      : 0;

  @override
  void initState() {
    super.initState();
    GlassMotion.afterFirstFrames(() => _settling = false);
    _springs.springs.addAll([_open, _inPlace, _over]);
    _listOver = _over.value > 0;
    _listen(widget.reveal);
  }

  void _listen(EdgeReveal? reveal) {
    reveal
      ?..addListener(_revealChanged)
      ..focused = () => _paneArea.hasFocus;
  }

  void _revealChanged() {
    final reveal = widget.reveal;
    if (reveal != null && !reveal.shown && _paneArea.hasFocus) {
      widget.onRevealGone?.call();
    }
    _moveOver();
  }

  /// Sends the put-away pane over the body or away again, as asked.
  void _moveOver({bool rebuild = true}) {
    final to = _overTarget;
    if (to == _over.target) return;
    if (to > 0) _listOver = true;
    if (_settling || GlassMotion.still(context)) {
      _over.snap(to);
      if (to > 0 && !_settling) _paneFade = 0;
      if (to == 0) _listOver = false;
    } else {
      _over.target = to;
    }
    _springs.wake();
    if (rebuild) setState(() {});
  }

  @override
  void didUpdateWidget(SplitView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.reveal != oldWidget.reveal) {
      oldWidget.reveal?.removeListener(_revealChanged);
      _listen(widget.reveal);
    }
    if (widget.railHidden != oldWidget.railHidden) {
      final to = widget.railHidden ? 0.0 : 1.0;
      // Coming back, the list is already as wide as it will be, so the pane
      // and the body move as one.
      if (!widget.railHidden) _open.snap(widget.sidebarVisible ? 1 : 0);
      if (_settling || GlassMotion.still(context)) {
        _inPlace.snap(to);
      } else {
        _inPlace.target = to;
      }
      _springs.wake();
    }
    _moveOver(rebuild: false);
    if (widget.railHidden) {
      // The list over the put-away pane comes and goes with it.
      _open.snap(widget.sidebarVisible ? 1 : 0);
    } else if (widget.sidebarVisible != oldWidget.sidebarVisible) {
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
    widget.reveal?.removeListener(_revealChanged);
    _springs.dispose();
    _overlayFocus.dispose();
    _paneArea.dispose();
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
    left: widget.railHidden ? 0 : WindowPane.inset + widget.railWidth,
    child: _panes(context),
  );

  Widget _panes(BuildContext context) {
    final palette = context.palette;
    final overlay = widget.overlay;
    const inset = WindowPane.inset;
    final rowHeight = widget.rowHeight;
    final top = rowHeight ?? inset;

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
        final hidden = widget.railHidden;
        final shown = widget.sidebarVisible;
        final beside = shown && !overlay && !hidden;
        // Over the page it may pass its mark a little; beside, where the
        // page gives way to it, it stops there.
        final open = overlay
            ? math.max(0.0, _open.value)
            : _open.value.clamp(0.0, 1.0);
        final listHeight = math.max(
          constraints.maxHeight - top - inset,
          SplitView.minSidebarHeight,
        );
        final besideEnd =
            inset +
            widget.railWidth +
            (overlay || _dragging && !beside
                ? 0
                : _dragging
                ? width
                : width * open);
        final listWidth = hidden
            ? (_listOver ? width : _listWidthShown)
            : _dragging
            ? width
            : width * open;
        if (!hidden) {
          _paneEndShown = besideEnd;
          _listWidthShown = listWidth;
        }
        final inPlace = _inPlace.value.clamp(0.0, 1.0);
        final paneEnd = (hidden ? _paneEndShown : besideEnd) * inPlace;
        // Where the pane's end comes to rest once the springs settle.
        final settledEnd =
            (hidden
                ? _paneEndShown
                : inset +
                      widget.railWidth +
                      (overlay || _dragging && !beside
                          ? 0
                          : _dragging
                          ? width
                          : width * _open.target.clamp(0.0, 1.0))) *
            _inPlace.target.clamp(0.0, 1.0);
        // How much of the pane is in the window: all of it beside the body,
        // and while it is put away, as much as has slid back over the body.
        final there = math.max(inPlace, _over.value.clamp(0.0, 1.0));
        final away =
            (1 - there) * (inset + widget.railWidth + listWidth + _shadowRoom);
        final gone = hidden && there == 0;
        final asleep = hidden && _over.target == 0;
        widget.reveal?.extent = inset + widget.railWidth + width;

        Widget pane = WindowPane(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: widget.railWidth, child: widget.rail),
              SizedBox(
                width: listWidth,
                child: ExcludeFocus(
                  excluding: hidden ? !_listOver : !shown,
                  child: ClipRect(
                    child: OverflowBox(
                      alignment: Alignment.topLeft,
                      minWidth: width,
                      maxWidth: width,
                      minHeight: listHeight,
                      maxHeight: listHeight,
                      child:
                          overlay &&
                              !shown &&
                              open == 0 &&
                              !(hidden && _listOver)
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
        pane = Focus(focusNode: _paneArea, child: pane);
        var body = widget.body;
        if (rowHeight != null) {
          // The body's row is above the pane now, but Tab still takes the
          // rail and the list first, then the page with its row.
          body = FocusTraversalOrder(
            order: const NumericFocusOrder(1),
            child: FocusTraversalGroup(
              child: PageStart(
                start: paneEnd,
                settled: settledEnd,
                child: body,
              ),
            ),
          );
          pane = FocusTraversalOrder(
            order: const NumericFocusOrder(0),
            child: FocusTraversalGroup(child: pane),
          );
        }

        final panes = Stack(
          children: [
            Positioned.fill(
              child: Padding(
                padding: EdgeInsets.only(left: rowHeight == null ? paneEnd : 0),
                child: ExcludeFocus(excluding: overlay && shown, child: body),
              ),
            ),
            // A row across the window stays clear of the scrim, as the pane
            // stands under it, so its New and its way to the list still work.
            if (overlay && shown)
              Positioned.fill(
                top: rowHeight ?? 0,
                child: ModalBarrier(
                  key: const ValueKey('sidebar-overlay-barrier'),
                  color: palette.scrim,
                  onDismiss: widget.onHide,
                ),
              ),
            Positioned(
              left: inset,
              top: top,
              bottom: inset,
              child: Offstage(
                offstage: gone,
                child: TickerMode(
                  enabled: !gone,
                  child: IgnorePointer(
                    ignoring: asleep,
                    child: ExcludeFocus(
                      excluding: asleep,
                      child: Transform.translate(
                        offset: Offset(-away, 0),
                        child: GlassFade(
                          opacity: hidden
                              ? Curves.easeOut.transform(_paneFade)
                              : 1,
                          child: ToastClearance.beside(child: pane),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (beside)
              Positioned(
                left: paneEnd - 7.5,
                top: top + WindowPane.radius,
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
        return rowHeight == null
            ? panes
            : FocusTraversalGroup(
                policy: OrderedTraversalPolicy(),
                child: panes,
              );
      },
    );
  }
}

/// Where the page starts beside the pane, from the window's left, in a body
/// that takes the whole window under [SplitView.rowHeight]: the row runs
/// across from the window's left, and what is under it keeps to the page
/// with [PastPane].
class PageStart extends InheritedWidget {
  const PageStart({
    super.key,
    required this.start,
    double? settled,
    required super.child,
  }) : settled = settled ?? start;

  final double start;

  /// Where [start] comes to rest while the pane springs open or shut: what
  /// is laid out by the page's width once it has settled decides by this.
  final double settled;

  /// Zero where the body stands beside the pane.
  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PageStart>()?.start ?? 0;

  /// Where the page will start once the pane has settled ([settled]).
  static double settledOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PageStart>()?.settled ?? 0;

  @override
  bool updateShouldNotify(PageStart oldWidget) =>
      start != oldWidget.start || settled != oldWidget.settled;
}

/// [child] kept to the page, clear of the pane, in a body under the row.
class PastPane extends StatelessWidget {
  const PastPane({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(left: PageStart.of(context)),
    child: child,
  );
}
