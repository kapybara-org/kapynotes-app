import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/window_chrome.dart';
import '../core/toast.dart';
import 'glass_motion.dart';
import 'split_view.dart' show PageStart;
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
///
/// A null [panel] is shut. The pane springs open and shut as glass does
/// (glass-motion.md), keeping the panel it last had while it goes, and
/// leaves [child] alone once it has gone.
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
    this.hidesUnder = false,
    this.paneHidden = false,
  });

  final Widget? panel;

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

  /// Over the page, whether the page paints nothing under the pane and its
  /// margins, so none of it shows around a pane that leaves it undimmed.
  final bool hidesUnder;

  /// Whether the pane keeps its place but draws nothing, while what it holds
  /// shows elsewhere: Kapy AI made large, over the window.
  final bool paneHidden;

  /// Whether a pane stands beside the page that holds [context], between it
  /// and the window's right edge.
  static bool besideOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PaneBeside>() != null;

  /// How much narrower the page that holds [context] has still to get while
  /// a pane springs open beside it, so what fits the page can fit its
  /// settled width at once rather than step by step; 0 otherwise.
  static double stillToGive(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PaneComing>()?.width ?? 0;

  /// How much of the right of the page that holds [context] a pane lying
  /// over it covers, with its margin, as it stands now; 0 where none does.
  static double coveredOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PaneOver>()?.right ?? 0;

  /// How much of the right of the page that holds [context] an open pane
  /// lying over it under the first line of a row across the window covers,
  /// with its margin, once it has slid in: what a second line of the row
  /// loses to it. 0 where none does.
  static double coveredUnderRowOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PaneOver>()?.underRow ?? 0;

  /// Tells every pane over the page that holds [context] how much of the
  /// window's top a row across it needs clear of them: [height] where the
  /// row's second line holds what can't go anywhere else, as the way to
  /// the list, and 0 where its first line is all it needs. A pane under the
  /// row then starts under that much of it (KAP-1038).
  static void keepRowClear(BuildContext context, double height) {
    final kept = <ValueNotifier<double>>[];
    context.visitAncestorElements((element) {
      if (element.widget case _RowKept(:final notifier)) kept.add(notifier);
      return true;
    });
    if (kept.every((notifier) => notifier.value == height)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final notifier in kept) {
        notifier.value = height;
      }
    });
  }

  /// Whether what [context] holds lies over the page, on the floating card's
  /// well, rather than in a column of its own.
  static bool floats(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Floating>() != null;

  /// Whether what [context] holds lies over the whole page, in its place,
  /// in a window too narrow for a card beside any of it.
  static bool fills(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Floating>()?.fills ?? false;
  @override
  State<SidePanelDock> createState() => _SidePanelDockState();
}

class _SidePanelDockState extends State<SidePanelDock>
    with SingleTickerProviderStateMixin {
  double? _dragWidth;
  bool _hovering = false;

  /// The panel shown, kept while the pane shuts.
  late Widget? _panel = widget.panel;

  /// How far open the pane is, 0 to 1.
  late final _open = GlassSpring(
    GlassMotion.morph,
    value: widget.panel == null ? 0 : 1,
  );

  /// Reduce Motion's fade of the panel as it comes, 0 to 1.
  double _fade = 1;

  late final _springs = GlassSpringTicker(this, (seconds) {
    if (_fade < 1) {
      _fade = math.min(
        1,
        _fade + seconds / (GlassMotion.fade.inMicroseconds / 1e6),
      );
    }
    setState(() {
      if (widget.panel == null && _open.settled) _panel = null;
    });
  })..keepAwake = () => _fade < 1;

  /// Whether the window has just come: a pane open at once takes its place.
  bool _settling = true;

  /// How much of the window's top the row across it needs kept clear of a
  /// pane under it: see [SidePanelDock.keepRowClear].
  final _rowKept = ValueNotifier<double>(0);

  @override
  void initState() {
    super.initState();
    _rowKept.addListener(_rowKeptChanged);
    GlassMotion.afterFirstFrames(() => _settling = false);
    _springs.springs.add(_open);
  }

  @override
  void didUpdateWidget(SidePanelDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    final panel = widget.panel;
    final opens = panel != null;
    if (opens) _panel = panel;
    if (opens == (oldWidget.panel != null)) return;
    if (_settling) {
      _open.snap(opens ? 1 : 0);
      if (!opens) _panel = null;
      return;
    }
    if (GlassMotion.still(context)) {
      _open.snap(opens ? 1 : 0);
      if (opens) _fade = 0;
      if (!opens) _panel = null;
    } else {
      _open.target = opens ? 1 : 0;
    }
    _springs.wake();
  }

  void _rowKeptChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _rowKept.dispose();
    _springs.dispose();
    super.dispose();
  }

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
    final panel = _panel;
    if (panel == null) return widget.child;
    final faded = GlassFade(
      opacity: Curves.easeOut.transform(_fade),
      child: panel,
    );
    if (widget.beside) {
      final width = _dragWidth ?? widget.width;
      // Beside the page, which gives way to it, it stops at its mark.
      final open = _dragWidth != null ? 1.0 : _open.value.clamp(0.0, 1.0);
      final onWidthChanged = widget.onWidthChanged;
      final active = _dragWidth != null || _hovering;
      return Stack(
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _PaneBeside(
                  child: _PaneComing(
                    width: widget.panel == null ? 0 : width * (1 - open),
                    child: widget.child,
                  ),
                ),
              ),
              ToastClearance.beside(
                child: SizedBox(
                  width: width * open,
                  // Cut to what has opened while it opens, and open, with
                  // its shadow.
                  child: ClipRect(
                    clipBehavior: open < 1 ? Clip.hardEdge : Clip.none,
                    child: OverflowBox(
                      alignment: Alignment.centerLeft,
                      minWidth: width,
                      maxWidth: width,
                      child: Container(
                        width: width,
                        padding: EdgeInsets.fromLTRB(
                          0,
                          WindowChrome.captionHeight + WindowPane.inset,
                          WindowPane.inset,
                          WindowPane.inset,
                        ),
                        child: _PaneHidden(
                          hidden: widget.paneHidden,
                          child: WindowPane(child: faded),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (onWidthChanged != null && open == 1 && widget.panel != null)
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
      builder: (context, box) {
        final fullWidth = math.min(
          widget.width - WindowPane.inset,
          math.max(0.0, box.maxWidth - 2 * WindowPane.inset),
        );
        final fills = fullWidth >= box.maxWidth - 2 * WindowPane.inset;
        // Under a row across the window, a pane over the page stands beside
        // the rail, never under it. One that leaves the page under it
        // showing, as Kapy AI's or the calendar's does, starts level with
        // the rail's top, under the row, so the row stays whole above it;
        // so does one that would reach under a Mac's window buttons. One
        // that hides the page under it, as a task's does, otherwise keeps
        // the window's top, and the row's part under it goes with the page.
        final acrossRow = WindowChrome.rowAcross;
        final paneWidth = acrossRow
            ? math.max(
                0.0,
                math.min(
                  fullWidth,
                  box.maxWidth - WindowPane.inset - PageStart.of(context),
                ),
              )
            : fullWidth;
        final underRow =
            acrossRow &&
            (!widget.hidesUnder ||
                WindowChrome.overlaysContent &&
                    !WindowChrome.fullScreen.value &&
                    MediaQuery.sizeOf(context).width -
                            WindowPane.inset -
                            paneWidth <
                        WindowChrome.trafficLightsWidth);
        // Where the pane stands now, sliding in or out, from the right.
        final slid =
            (1 - math.max(0.0, _open.value)) * (paneWidth + WindowPane.inset);
        final covered = math.max(0.0, paneWidth + WindowPane.inset - slid);
        final top = underRow
            ? math.max(
                AppControlMetrics.scaleBar(context, WindowChrome.rowHeight),
                _rowKept.value,
              )
            : WindowChrome.captionHeight + WindowPane.inset;
        final page = _PaneOver(
          right: math.max(
            underRow ? 0.0 : covered,
            SidePanelDock.coveredOf(context),
          ),
          underRow: math.max(
            underRow && widget.panel != null
                ? paneWidth + WindowPane.inset
                : 0.0,
            SidePanelDock.coveredUnderRowOf(context),
          ),
          child: _RowKept(notifier: _rowKept, child: widget.child),
        );
        return Stack(
          fit: StackFit.expand,
          children: [
            if (widget.hidesUnder && underRow)
              ClipPath(
                clipper: _CutUnder(right: covered, top: top),
                child: page,
              )
            else if (widget.hidesUnder)
              ClipRect(clipper: RightCut(covered), child: page)
            else
              page,
            if (onDismiss != null)
              Positioned.fill(
                top: underRow ? top : 0,
                child: IgnorePointer(
                  ignoring: widget.panel == null,
                  child: ModalBarrier(
                    key: const ValueKey('side-panel-barrier'),
                    color: palette.scrim.withValues(
                      alpha: palette.scrim.a * _open.value.clamp(0.0, 1.0),
                    ),
                    onDismiss: onDismiss,
                  ),
                ),
              ),
            Positioned(
              top: top,
              right: WindowPane.inset,
              bottom: WindowPane.inset,
              width: paneWidth,
              // Over the page, it slides in from the window's edge, and may
              // pass its mark a little.
              child: Transform.translate(
                offset: Offset(slid, 0),
                child: ToastClearance.beside(
                  child: _PaneHidden(
                    hidden: widget.paneHidden,
                    child: WindowPane(
                      key: widget.overlayKey,
                      child: _Floating(fills: fills, child: faded),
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

/// All of what it clips but the last [right] of its width, so a page under
/// a panel at its right edge paints nothing there and takes no click.
class RightCut extends CustomClipper<Rect> {
  const RightCut(this.right);

  final double right;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(0, 0, math.max(0.0, size.width - right), size.height);

  @override
  bool shouldReclip(RightCut oldClipper) => right != oldClipper.right;
}

/// All of what it clips but the last [right] of its width below [top], so
/// a page under a panel that starts under the row paints nothing beside or
/// under it, and keeps its row whole above it.
class _CutUnder extends CustomClipper<Path> {
  const _CutUnder({required this.right, required this.top});

  final double right;
  final double top;

  @override
  Path getClip(Size size) => Path()
    ..fillType = PathFillType.evenOdd
    ..addRect(Offset.zero & size)
    ..addRect(
      Rect.fromLTRB(
        math.max(0.0, size.width - right),
        math.min(top, size.height),
        size.width,
        size.height,
      ),
    );

  @override
  bool shouldReclip(_CutUnder oldClipper) =>
      right != oldClipper.right || top != oldClipper.top;
}

class _PaneBeside extends InheritedWidget {
  const _PaneBeside({required super.child});

  @override
  bool updateShouldNotify(_PaneBeside oldWidget) => false;
}

class _PaneComing extends InheritedWidget {
  const _PaneComing({required this.width, required super.child});

  final double width;

  @override
  bool updateShouldNotify(_PaneComing oldWidget) => width != oldWidget.width;
}

class _PaneOver extends InheritedWidget {
  const _PaneOver({
    required this.right,
    required this.underRow,
    required super.child,
  });

  final double right;
  final double underRow;

  @override
  bool updateShouldNotify(_PaneOver oldWidget) =>
      right != oldWidget.right || underRow != oldWidget.underRow;
}

class _RowKept extends InheritedWidget {
  const _RowKept({required this.notifier, required super.child});

  final ValueNotifier<double> notifier;

  @override
  bool updateShouldNotify(_RowKept oldWidget) => false;
}

class _Floating extends InheritedWidget {
  const _Floating({required this.fills, required super.child});

  final bool fills;

  @override
  bool updateShouldNotify(_Floating oldWidget) => fills != oldWidget.fills;
}

/// A side panel's header: its name in the hand the panels are titled in,
/// where it has one, then its buttons, 28 square, over a hairline, as tall
/// as the page's bar beside it.
class SidePanelHeader extends StatelessWidget {
  const SidePanelHeader({
    super.key,
    this.leading,
    this.title,
    this.titleLines = 1,
    required this.actions,
  });

  /// Before the title: the way back, where the panel lies over the whole
  /// page.
  final Widget? leading;
  final String? title;

  /// How many lines the title may take before it ends in "…": a second for
  /// a name the person gave, the bar growing where larger text needs it.
  final int titleLines;
  final List<Widget> actions;

  /// The header's buttons.
  static const button = (extent: 28.0, radius: 6.0);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final height = AppControlMetrics.scaleBar(context, 52);
    final grows = titleLines > 1;
    return Container(
      height: grows ? null : height,
      constraints: grows ? BoxConstraints(minHeight: height) : null,
      padding: EdgeInsets.fromLTRB(
        leading == null ? 16 : 10,
        grows ? 6 : 0,
        10,
        grows ? 6 : 0,
      ),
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
          if (leading case final leading?) ...[
            leading,
            const SizedBox(width: 4),
          ],
          Expanded(
            child: title == null
                ? const SizedBox.shrink()
                : Semantics(
                    header: true,
                    child: Text(
                      title!,
                      maxLines: titleLines,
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

/// Draws its pane, or, while [hidden], keeps its place and draws and reads
/// out nothing. Never a layer of its own, as an [Opacity] would be, so the
/// page's bar over it still sees the pane's shape as it paints.
class _PaneHidden extends SingleChildRenderObjectWidget {
  const _PaneHidden({required this.hidden, required super.child});

  final bool hidden;

  @override
  _RenderPaneHidden createRenderObject(BuildContext context) =>
      _RenderPaneHidden(hidden);

  @override
  void updateRenderObject(BuildContext context, _RenderPaneHidden pane) =>
      pane.hidden = hidden;
}

class _RenderPaneHidden extends RenderProxyBox {
  _RenderPaneHidden(this._hidden);

  bool _hidden;
  set hidden(bool value) {
    if (value == _hidden) return;
    _hidden = value;
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_hidden) super.paint(context, offset);
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    if (!_hidden) super.visitChildrenForSemantics(visitor);
  }
}
