import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show SemanticsRole;

import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/popup_keyboard.dart';
import '../core/theme.dart';
import '../core/toast.dart';
import 'floating_glass.dart';
import 'touch_sheet.dart';

/// The quiet desktop menu used by note rows and things embedded in a note.
///
/// Flutter's stock popup grows its width, then its height, then fades each
/// item in. That motion is useful for a Material overflow menu, but a context
/// menu should feel attached to the click that summoned it. This route keeps
/// its final geometry from the first frame and only fades it in quickly.
///
/// [onClosed] is told where the menu sat as it closes, for a list or a field
/// its choice opens to take its place. [preferredGlobalBounds] is the pane
/// the menu, and what it opens, stay inside, and [avoidGlobalBounds] is the
/// row it was opened on, which the menu leaves uncovered.
///
/// A menu and what it opens keep off whatever sits to the left of the
/// [KapyMenuPane] that holds [context], the spaces rail, as they keep inside
/// the window.
///
/// A line whose value is in [submenus] opens a submenu instead of closing
/// the menu: [onSubmenu] opens its list beside the menu, level with that
/// line, while the menu stays open under it, and says whether the menu
/// closes after. A pick or a click outside closes both; esc in the list
/// comes back to the menu.
Future<T?> showKapyContextMenu<T>({
  required BuildContext context,
  required Offset globalPosition,
  required List<PopupMenuEntry<T>> items,
  Rect? preferredGlobalBounds,
  Rect? avoidGlobalBounds,
  bool requestFocus = true,
  bool keepKeyboard = false,
  bool useRootNavigator = false,
  ValueSetter<MenuSpot>? onClosed,
  double minWidth = 144,
  Set<T> submenus = const {},
  Future<bool> Function(T value, MenuSpot beside)? onSubmenu,
}) async {
  assert(items.isNotEmpty);
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  final overlay = navigator.overlay?.context.findRenderObject() as RenderBox?;
  if (overlay == null) return null;

  Rect? preferredBounds;
  if (preferredGlobalBounds case final bounds?) {
    preferredBounds = Rect.fromPoints(
      overlay.globalToLocal(bounds.topLeft),
      overlay.globalToLocal(bounds.bottomRight),
    );
  }

  Rect? avoidBounds;
  if (avoidGlobalBounds case final bounds?) {
    avoidBounds = Rect.fromPoints(
      overlay.globalToLocal(bounds.topLeft),
      overlay.globalToLocal(bounds.bottomRight),
    );
  }

  final pane = KapyMenuPane.boundsOf(context);
  final route = _KapyContextMenuRoute<T>(
    position: overlay.globalToLocal(globalPosition),
    preferredBounds: preferredBounds,
    pane: pane,
    paneLeft: pane == null ? null : overlay.globalToLocal(pane.topLeft).dx,
    avoidBounds: avoidBounds,
    items: items,
    capturedThemes: InheritedTheme.capture(
      from: context,
      to: navigator.context,
    ),
    barrierLabel: MaterialLocalizations.of(context).menuDismissLabel,
    requestFocus: keepKeyboard ? false : requestFocus,
    settings: keepKeyboard ? const KeyboardAccessorySettings() : null,
    minWidth: minWidth,
    submenus: onSubmenu == null ? const {} : submenus,
    onSubmenu: onSubmenu,
  );
  final choice = await navigator.push<T>(route);
  final menu = route.surface.currentContext?.findRenderObject() as RenderBox?;
  if (onClosed != null && menu != null && menu.hasSize) {
    final bounds = menu.localToGlobal(Offset.zero) & menu.size;
    onClosed((
      bounds: bounds,
      corner: Alignment(
        globalPosition.dx > bounds.center.dx ? 1 : -1,
        globalPosition.dy > bounds.center.dy ? 1 : -1,
      ),
      within: preferredGlobalBounds ?? pane,
    ));
  }
  return choice;
}

/// A picker or a field over the window, such as the tag list, with no
/// barrier to see: a click outside closes it unless [barrierDismissible] is
/// false. To a desktop's toasts it is a menu, so a notice stays where it is.
Future<T?> showKapyPopover<T>({
  required BuildContext context,
  required String barrierLabel,
  required RoutePageBuilder pageBuilder,
  bool barrierDismissible = true,
  Duration transitionDuration = Duration.zero,
  RouteTransitionsBuilder? transitionBuilder,
}) => Navigator.of(context, rootNavigator: true).push(
  _KapyPopoverRoute<T>(
    pageBuilder: pageBuilder,
    barrierDismissible: barrierDismissible,
    barrierLabel: barrierLabel,
    transitionDuration: transitionDuration,
    transitionBuilder: transitionBuilder,
  ),
);

class _KapyPopoverRoute<T> extends RawDialogRoute<T> with ToastMenuRoute<T> {
  _KapyPopoverRoute({
    required super.pageBuilder,
    required super.barrierDismissible,
    required super.barrierLabel,
    required super.transitionDuration,
    required super.transitionBuilder,
  }) : super(barrierColor: Colors.transparent);
}

/// The shared compact surface for popup-route and editable-text menus.
class KapyContextMenuSurface extends StatelessWidget {
  const KapyContextMenuSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(4),
    this.minWidth = 144,
  });

  /// A note's row menu at Paper's width: 232 with a pointer (1SUW-0) and 236
  /// on touch (1ZXC-0). Every other menu sizes to its longest line.
  static double get rowMenuWidth => AppPlatform.hasPointer ? 232 : 236;

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double minWidth;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final constraints = BoxConstraints(
      minWidth: minWidth,
      maxWidth: AppPlatform.hasPointer ? 320 : 256,
    );
    final contents = Theme(
      data: Theme.of(context).copyWith(hoverColor: palette.menuHighlight),
      child: Padding(padding: padding, child: child),
    );
    // On a Mac with Liquid Glass a menu is the system's own nearly opaque
    // glass, as its menu bar's menus are. Reduce Transparency, Increase
    // Contrast and every other system keep the solid menu.
    final look = GlassLook.of(context);
    if (look == GlassLook.glass && AppPlatform.isMacOS) {
      return ConstrainedBox(
        constraints: constraints,
        child: IntrinsicWidth(
          child: FloatingGlass(
            key: const ValueKey('context-menu-glass'),
            role: GlassRole.thick,
            look: look,
            radius: AppRadii.menu,
            child: Material(type: MaterialType.transparency, child: contents),
          ),
        ),
      );
    }
    return ConstrainedBox(
      constraints: constraints,
      child: IntrinsicWidth(
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadii.menu),
            boxShadow: palette.menuShadow,
          ),
          child: Material(
            color: palette.menuBackground,
            elevation: 0,
            shadowColor: Colors.transparent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadii.menu),
              side: palette.menuEdge,
            ),
            clipBehavior: Clip.antiAlias,
            child: contents,
          ),
        ),
      ),
    );
  }
}

class _KapyContextMenuRoute<T> extends PopupRoute<T> with ToastMenuRoute<T> {
  _KapyContextMenuRoute({
    required this.position,
    required this.preferredBounds,
    required this.pane,
    required this.paneLeft,
    required this.avoidBounds,
    required this.items,
    required this.capturedThemes,
    required this.barrierLabel,
    required super.requestFocus,
    required super.settings,
    required this.minWidth,
    required this.submenus,
    required this.onSubmenu,
  });

  final Set<T> submenus;
  final Future<bool> Function(T value, MenuSpot beside)? onSubmenu;

  /// Whether a submenu is open beside the menu.
  bool _inSubmenu = false;

  /// The line whose submenu is open, which stays lit while it is.
  final _lit = ValueNotifier<T?>(null);

  @override
  void dispose() {
    _lit.dispose();
    super.dispose();
  }

  final Offset position;
  final double minWidth;
  final Rect? preferredBounds;

  /// The pane the menu keeps off the left of, in global coordinates, and its
  /// left edge in the overlay's.
  final Rect? pane;
  final double? paneLeft;
  final Rect? avoidBounds;
  final List<PopupMenuEntry<T>> items;
  final CapturedThemes capturedThemes;

  /// The menu, which says where it sat as it closes.
  final surface = GlobalKey();

  @override
  final String barrierLabel;

  @override
  bool get barrierDismissible => true;

  @override
  Color? get barrierColor => null;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 90);

  /// A submenu's line pops the menu with its value as any line does; the
  /// menu stays and opens the submenu instead.
  @override
  bool didPop(T? result) {
    final onSubmenu = this.onSubmenu;
    if (onSubmenu == null || result == null || !submenus.contains(result)) {
      return super.didPop(result);
    }
    // The navigator is mid-pop here, so the list opens once it is done.
    if (!_inSubmenu) {
      _inSubmenu = true;
      scheduleMicrotask(() => unawaited(_openSubmenu(result, onSubmenu)));
    }
    return false;
  }

  Future<void> _openSubmenu(
    T value,
    Future<bool> Function(T value, MenuSpot beside) onSubmenu,
  ) async {
    final menu = surface.currentContext?.findRenderObject() as RenderBox?;
    if (!isActive || menu == null || !menu.hasSize) {
      _inSubmenu = false;
      return;
    }
    final bounds = menu.localToGlobal(Offset.zero) & menu.size;
    final line = _lineOf(value);
    final top = line == null ? bounds.top : line.localToGlobal(Offset.zero).dy;
    _lit.value = value;
    final close = await onSubmenu(value, (
      bounds: Rect.fromLTRB(
        bounds.left,
        top - PopoverAtSpot.besideInset,
        bounds.right,
        math.max(bounds.bottom, top - PopoverAtSpot.besideInset + 1),
      ),
      corner: Alignment.topLeft,
      within: pane,
    ));
    _inSubmenu = false;
    final navigator = this.navigator;
    if (!isActive || navigator == null) return;
    if (!close) {
      _lit.value = null;
      if (surface.currentContext case final context? when context.mounted) {
        FocusScope.of(context).requestFocus();
      }
    } else if (isCurrent) {
      navigator.pop();
    } else {
      navigator.removeRoute(this);
    }
  }

  /// The menu's line for [value].
  RenderBox? _lineOf(T value) {
    RenderBox? found;
    void visit(Element element) {
      if (found != null) return;
      if (element.widget case PopupMenuItem<T>(
        value: final each,
      ) when each == value) {
        found = element.findRenderObject() as RenderBox?;
        return;
      }
      element.visitChildElements(visit);
    }

    if (surface.currentContext case final Element element) visit(element);
    return found;
  }

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 65);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final padding = MediaQuery.paddingOf(context);
    final keepKeyboard = settings is KeyboardAccessorySettings;
    final mediaPadding = !keepKeyboard
        ? padding
        : padding.copyWith(
            bottom: math.max(
              padding.bottom,
              MediaQuery.viewInsetsOf(context).bottom,
            ),
          );
    return MediaQuery.removePadding(
      context: context,
      removeTop: true,
      removeRight: true,
      removeBottom: true,
      removeLeft: true,
      child: CustomSingleChildLayout(
        delegate: KapyMenuLayout(
          position: position,
          preferredBounds: preferredBounds,
          paneLeft: paneLeft,
          avoidBounds: avoidBounds,
          mediaPadding: mediaPadding,
        ),
        child: TextFieldTapRegion(
          enabled: keepKeyboard,
          key: surface,
          child: capturedThemes.wrap(
            KapyContextMenuSurface(
              key: const ValueKey('kapy-context-menu'),
              minWidth: minWidth,
              padding:
                  PopupMenuTheme.of(context).menuPadding ??
                  const EdgeInsets.all(4),
              child: Semantics(
                role: SemanticsRole.menu,
                scopesRoute: true,
                namesRoute: true,
                explicitChildNodes: true,
                label: MaterialLocalizations.of(context).popupMenuLabel,
                child: SingleChildScrollView(
                  child: ValueListenableBuilder(
                    valueListenable: _lit,
                    builder: (context, lit, _) => ListBody(
                      children: [
                        for (final item in items)
                          if (submenus.isEmpty || item is! PopupMenuItem<T>)
                            item
                          else
                            ColoredBox(
                              color: item.value == lit
                                  ? context.palette.menuHighlight
                                  : Colors.transparent,
                              child: item,
                            ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => FadeTransition(
    opacity: CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    ),
    child: child,
  );
}

/// Lays a menu out so the pointer rests on none of its items and a stray
/// release chooses nothing.
///
/// It opens down from [position], or up when only that fits, with a corner
/// at the pointer. When it fits neither below nor above, it stays whole
/// inside the window and opens beside the pointer, its left or right edge
/// there, and scrolls only when it is taller than the window. Sideways it
/// opens right, or left when that doesn't fit. A note row's menu hangs left
/// from the click while the notes list, [preferredBounds], holds it, from
/// the right when it doesn't fit on the left, and inside the list when it
/// fits on neither, unless it is beside the pointer, where it keeps clear of
/// the pointer even if that is outside the list. A list narrower than the
/// menu holds its left edge and lets the menu run on to the right, so it
/// never covers what is beside the list on the left.
///
/// A menu given [avoidBounds], the row it was opened on, starts below that
/// row, or ends above it when only that fits, so the row stays in view.
class KapyMenuLayout extends SingleChildLayoutDelegate {
  const KapyMenuLayout({
    required this.position,
    required this.mediaPadding,
    this.preferredBounds,
    this.paneLeft,
    this.avoidBounds,
  });

  static const _preferredGap = 4.0;
  static const _pointerGap = 1.0;
  static const _labelRoom = 280.0;

  final Offset position;
  final Rect? preferredBounds;

  /// The left edge of the pane the menu keeps to, where something beside the
  /// pane on the left, the spaces rail, is not for a menu to cover.
  final double? paneLeft;
  final Rect? avoidBounds;
  final EdgeInsets mediaPadding;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final safe = _keepOffRail(
      _clear(mediaPadding).deflateRect(Offset.zero & constraints.biggest),
      paneLeft,
    );
    final right = safe.right - position.dx - _pointerGap;
    final left = position.dx - safe.left;
    final loose = BoxConstraints.loose(
      constraints.biggest,
    ).deflate(_clear(mediaPadding));
    // Narrower than the room on the side with more, so it can open beside
    // the pointer instead of sliding back over it, but never narrower than
    // the longest label a menu is likely to hold: in a 400 px window, a click
    // near the middle leaves each side too little for "Move to Hidden Notes".
    return loose.copyWith(
      maxWidth: (left > right ? left : right)
          .clamp(
            loose.maxWidth < _labelRoom ? loose.maxWidth : _labelRoom,
            loose.maxWidth,
          )
          .toDouble(),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final safe = _keepOffRail(
      _clear(mediaPadding).deflateRect(Offset.zero & size),
      paneLeft,
    );
    final Offset(:dx, :dy) = position;
    final list = preferredBounds?.intersect(safe);
    final holds =
        list != null && list.width >= childSize.width + _preferredGap * 2;
    final avoid = avoidBounds;
    final below = avoid == null
        ? dy
        : math.max(dy, avoid.bottom + _preferredGap);
    final above = avoid == null ? dy : math.min(dy, avoid.top - _preferredGap);
    final fitsBelow = childSize.height <= safe.bottom - below;
    final fitsAbove = childSize.height <= above - safe.top;
    final beside = !fitsBelow && !fitsAbove;
    final right = beside ? dx + _pointerGap : dx;
    final left = dx - childSize.width;
    final inList =
        holds &&
        (!beside ||
            left >= list.left + _preferredGap ||
            right + childSize.width <= list.right - _preferredGap);
    final fitsLeft = left >= (inList ? list.left + _preferredGap : safe.left);
    final fitsRight =
        right + childSize.width <=
        (inList ? list.right - _preferredGap : safe.right);
    final double x;
    if (inList) {
      x = fitsLeft
          ? left
          : fitsRight
          ? right
          : left.clamp(
              list.left + _preferredGap,
              list.right - childSize.width - _preferredGap,
            );
    } else if (list != null && !holds) {
      final edge = list.left + _preferredGap;
      x = right.clamp(edge, math.max(edge, safe.right - childSize.width));
    } else {
      x = fitsRight ? right : left;
    }
    return Offset(
      x.clamp(safe.left, safe.right - childSize.width).toDouble(),
      (fitsBelow
              ? below
              : fitsAbove
              ? above - childSize.height
              : dy)
          .clamp(safe.top, safe.bottom - childSize.height)
          .toDouble(),
    );
  }

  @override
  bool shouldRelayout(KapyMenuLayout oldDelegate) =>
      position != oldDelegate.position ||
      preferredBounds != oldDelegate.preferredBounds ||
      paneLeft != oldDelegate.paneLeft ||
      avoidBounds != oldDelegate.avoidBounds ||
      mediaPadding != oldDelegate.mediaPadding;
}

/// What a menu, and a list or a field its choice opens, keep clear of: the
/// screen's insets, and 8 more inside the window.
EdgeInsets _clear(EdgeInsets mediaPadding) =>
    mediaPadding + const EdgeInsets.all(8);

/// [safe] with its left edge no further left than 8 inside the pane that
/// starts at [paneLeft], when there is one and the window has room for it.
Rect _keepOffRail(Rect safe, double? paneLeft) {
  if (paneLeft == null) return safe;
  final left = math.max(safe.left, paneLeft + 8);
  return left >= safe.right
      ? safe
      : Rect.fromLTRB(left, safe.top, safe.right, safe.bottom);
}

/// Marks the pane a window's menus keep to: what sits beside it on the left,
/// the spaces rail, stays uncovered by a menu or what it opens. The rail
/// may stand inside it, in its first [left] points.
class KapyMenuPane extends StatefulWidget {
  const KapyMenuPane({super.key, this.left = 0, required this.child});

  final double left;
  final Widget child;

  /// Where the pane holding [context] is on screen, right of the rail; null
  /// outside one.
  static Rect? boundsOf(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<_MenuPaneScope>();
    final box = scope?.pane.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return null;
    final bounds = box.localToGlobal(Offset.zero) & box.size;
    final left = math.min(bounds.left + scope!.left, bounds.right);
    return Rect.fromLTRB(left, bounds.top, bounds.right, bounds.bottom);
  }

  @override
  State<KapyMenuPane> createState() => _KapyMenuPaneState();
}

class _KapyMenuPaneState extends State<KapyMenuPane> {
  final _pane = GlobalKey();

  @override
  Widget build(BuildContext context) => _MenuPaneScope(
    pane: _pane,
    left: widget.left,
    child: KeyedSubtree(key: _pane, child: widget.child),
  );
}

class _MenuPaneScope extends InheritedWidget {
  const _MenuPaneScope({
    required this.pane,
    required this.left,
    required super.child,
  });

  final GlobalKey pane;
  final double left;

  @override
  bool updateShouldNotify(_MenuPaneScope oldWidget) => false;
}

/// Where a menu sat, and the corner it hung from: the one at the point it
/// opened at. A list or a field one of its choices opens hangs from the same
/// corner, so it opens where the menu was. [within] is the pane the menu
/// kept to, which the list or the field keeps to as well.
typedef MenuSpot = ({Rect bounds, Alignment corner, Rect? within});

/// The spot for a list with no menu before it: [point], with the list
/// growing right and down from there.
MenuSpot spotAt(Offset point) =>
    (bounds: point & Size.zero, corner: Alignment.topLeft, within: null);

/// Lays a list or a field out from its [spot], growing away from the spot's
/// corner, and keeps it inside the window as a menu is kept, and inside the
/// spot's pane when the pane is wide enough to hold it.
///
/// With [beside], a list a menu's line opens, such as Move to…, sits beside
/// the menu as a submenu does: level with the spot's top, on the side the
/// menu grew towards, or the other side where only that one has room. Where
/// neither side has room, it keeps to the window's edge on the roomier side
/// and over the menu, narrowed where it must be to leave [besidePeek] of
/// the menu showing, so it never takes the menu's place.
class PopoverAtSpot extends SingleChildLayoutDelegate {
  const PopoverAtSpot(
    this.spot, {
    required this.mediaPadding,
    this.beside = false,
    this.keepWidth = 0,
  });

  final MenuSpot spot;
  final EdgeInsets mediaPadding;
  final bool beside;

  /// The width the list keeps where its side of [spot] has less room than
  /// this: it shifts over the spot instead of narrowing.
  final double keepWidth;

  /// Between a menu's edge and the list beside it, as the View menu keeps.
  static const double _besideGap = 4;

  /// How much of a menu a list beside it leaves showing where the window
  /// is too narrow for both side by side.
  static const double besidePeek = 48;

  /// How far a list beside a menu starts above the line that opened it, so
  /// its first row sits level with that line: a [TagPopover]'s inset.
  static const double besideInset = 6;

  bool get _besideMenu => beside && !spot.bounds.isEmpty;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    if (_besideMenu) {
      final loose = BoxConstraints.loose(
        constraints.biggest,
      ).deflate(_clear(mediaPadding));
      final safe = _keepOffRail(
        _clear(mediaPadding).deflateRect(Offset.zero & constraints.biggest),
        spot.within?.left,
      );
      // Over the menu, the list still leaves [besidePeek] of it showing.
      final room = math.max(
        safe.right - spot.bounds.left - besidePeek,
        spot.bounds.right - besidePeek - safe.left,
      );
      return loose.copyWith(
        maxWidth: room.clamp(0.0, loose.maxWidth).toDouble(),
      );
    }
    final safe = _clear(
      mediaPadding,
    ).deflateRect(Offset.zero & constraints.biggest);
    final point = spot.corner.withinRect(spot.bounds);
    final loose = BoxConstraints.loose(
      constraints.biggest,
    ).deflate(_clear(mediaPadding));
    // The list grows away from the corner it shares with the menu, and only
    // as far as that side has room, so the corner stays put.
    final roomX = spot.corner.x >= 0
        ? point.dx - safe.left
        : safe.right - point.dx;
    final roomY = spot.corner.y >= 0
        ? point.dy - safe.top
        : safe.bottom - point.dy;
    return loose.copyWith(
      maxWidth: math
          .max(roomX, keepWidth)
          .clamp(0.0, loose.maxWidth)
          .toDouble(),
      maxHeight: roomY.clamp(0.0, loose.maxHeight).toDouble(),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final safe = _clear(mediaPadding).deflateRect(Offset.zero & size);
    final (:bounds, :corner, :within) = spot;
    if (_besideMenu) {
      final safe = _keepOffRail(
        _clear(mediaPadding).deflateRect(Offset.zero & size),
        within?.left,
      );
      final right = bounds.right + _besideGap;
      final left = bounds.left - _besideGap - childSize.width;
      final fitsRight = right + childSize.width <= safe.right;
      final fitsLeft = left >= safe.left;
      final towardsRight = corner.x < 0;
      final x = switch ((fitsRight, fitsLeft)) {
        (true, true) => towardsRight ? right : left,
        (true, false) => right,
        (false, true) => left,
        (false, false) =>
          safe.right - bounds.right >= bounds.left - safe.left
              ? safe.right - childSize.width
              : safe.left,
      };
      return Offset(
        x.clamp(safe.left, math.max(safe.left, safe.right - childSize.width)),
        bounds.top.clamp(
          safe.top,
          math.max(safe.top, safe.bottom - childSize.height),
        ),
      );
    }
    final at = corner.withinRect(bounds) - corner.alongSize(childSize);
    final holds = within != null && within.width >= childSize.width;
    final left = math.max(safe.left, within?.left ?? safe.left);
    final right = holds ? math.min(safe.right, within.right) : safe.right;
    return Offset(
      at.dx.clamp(left, math.max(left, right - childSize.width)).toDouble(),
      at.dy.clamp(safe.top, safe.bottom - childSize.height).toDouble(),
    );
  }

  @override
  bool shouldRelayout(PopoverAtSpot oldDelegate) =>
      spot != oldDelegate.spot ||
      mediaPadding != oldDelegate.mediaPadding ||
      beside != oldDelegate.beside ||
      keepWidth != oldDelegate.keepWidth;
}

/// One line of a note's actions menu, wherever it opens: a note's row in the
/// list, or the page's More button.
class KapyMenuAction {
  const KapyMenuAction({
    required this.value,
    required this.label,
    this.icon,
    this.hint,
    this.destructive = false,
    this.enabled = true,
    this.checked,
    this.submenu = false,
  });

  final String value;
  final String label;

  /// The line's mark; none where every line would carry the same one.
  final KapyIconData? icon;
  final String? hint;
  final bool destructive;
  final bool enabled;

  /// Set for a line that turns something on or off, such as Skip pauses:
  /// a tick at its end while it is on.
  final bool? checked;

  /// Set for a line that opens a list of its own beside the menu, such as
  /// Move to…, which [showKapyContextMenu] keeps open under it.
  final bool submenu;
}

/// The values of [actions]' lines that open a submenu, for
/// [showKapyContextMenu]'s submenus.
Set<String> submenusOf(Iterable<KapyMenuAction> actions) => {
  for (final action in actions)
    if (action.submenu) action.value,
};

/// A note's actions menu: a heading that names what it acts on, where that
/// isn't plain, then its groups, each set off from the next by a rule.
typedef KapyMenu = ({String? heading, List<List<KapyMenuAction>> groups});

/// [menu]'s lines for [showKapyContextMenu]: its heading, then its groups
/// with a hairline between each, 4 above and below it. [key] names a line by
/// its action's value, and [height] is each line's: 28 with a pointer
/// (KAP-1008), and taller on a phone to tap.
List<PopupMenuEntry<String>> kapyMenuItems(
  KapyMenu menu, {
  required String Function(String value) key,
  double? height,
}) {
  final groups = [
    for (final group in menu.groups)
      if (group.isNotEmpty) group,
  ];
  return [
    if (menu.heading case final heading?) _KapyMenuHeading(heading),
    for (final (index, group) in groups.indexed) ...[
      if (index > 0) const PopupMenuDivider(height: 9),
      for (final action in group)
        PopupMenuItem(
          key: ValueKey(key(action.value)),
          value: action.value,
          height: height ?? AppControlMetrics.menuRow(touch: 32),
          padding: KapyMenuActionRow.inset,
          child: KapyMenuActionRow(action, touch: false),
        ),
    ],
  ];
}

class KapyMenuSheetHeader extends StatelessWidget {
  const KapyMenuSheetHeader(this.title, {super.key, this.leading});

  final String title;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final label = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: AppTypeScale.body,
        fontWeight: AppWeight.font(AppWeight.regular),
        fontVariations: AppWeight.wght(AppWeight.regular),
        color: palette.textPrimary,
      ),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!inTouchCard(context))
          Center(
            child: Container(
              width: 34,
              height: 4,
              decoration: BoxDecoration(
                color: palette.controlBorder,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
          child: leading == null
              ? label
              : Row(
                  spacing: 10,
                  children: [
                    leading!,
                    Expanded(child: label),
                  ],
                ),
        ),
      ],
    );
  }
}

/// [menu] as a sheet from the bottom, for a touch screen: [title], what it
/// acts on unless the menu names its own, over every line of it. [key] names
/// a line by its action's value, and [useRootNavigator] lays it over the
/// whole window, a phone's bar too. [rowHeight] sets each line's height
/// where a long menu must fit. Returns the value of the line tapped.
Future<String?> showKapyMenuSheet(
  BuildContext context,
  KapyMenu menu, {
  required String title,
  required String Function(String value) key,
  Widget? titleLeading,
  bool useRootNavigator = false,
  double? rowHeight,
}) => showTouchSheet<String>(
  context,
  useRootNavigator: useRootNavigator,
  builder: (sheetContext) {
    final palette = sheetContext.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.surfaceBackground,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppRadii.surface),
        ),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                KapyMenuSheetHeader(
                  menu.heading ?? title,
                  leading: titleLeading,
                ),
                for (final action in menu.groups.expand((group) => group))
                  InkWell(
                    key: ValueKey(key(action.value)),
                    onTap: () => Navigator.of(sheetContext).pop(action.value),
                    child: rowHeight == null
                        ? Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 14,
                            ),
                            child: KapyMenuActionRow(action, touch: true),
                          )
                        : Container(
                            height: rowHeight,
                            alignment: Alignment.centerLeft,
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            child: KapyMenuActionRow(action, touch: true),
                          ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  },
);

/// The line over a menu's choices that names what they act on, such as
/// "3 notes". It isn't a choice, so it takes no tap and no focus.
class _KapyMenuHeading extends PopupMenuEntry<String> {
  const _KapyMenuHeading(this.label);

  final String label;

  @override
  double get height => 28;

  @override
  bool represents(String? value) => false;

  @override
  State<_KapyMenuHeading> createState() => _KapyMenuHeadingState();
}

class _KapyMenuHeadingState extends State<_KapyMenuHeading> {
  @override
  Widget build(BuildContext context) => Semantics(
    header: true,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 4),
      child: Text(
        widget.label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: chromeStyle(
          size: AppTypeScale.small,
          line: 16,
          weight: AppWeight.regular,
          color: context.palette.textTertiary,
        ),
      ),
    ),
  );
}

/// A [KapyMenuAction] as drawn in a desktop menu or a touch sheet.
class KapyMenuActionRow extends StatelessWidget {
  const KapyMenuActionRow(this.action, {super.key, required this.touch});

  final KapyMenuAction action;
  final bool touch;

  /// A menu line's padding either side: with the menu's own 4, its icon sits
  /// 12 in and its label 36 (1SUW-0).
  static const inset = EdgeInsets.symmetric(horizontal: 8);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final foreground = !action.enabled
        ? palette.textTertiary
        : action.destructive
        ? palette.dangerText
        : palette.textPrimary;
    final icon = action.icon;
    final row = Row(
      children: [
        if (icon != null) ...[
          KapyIcon(
            icon,
            size: touch
                ? AppControlMetrics.iconAction
                : AppControlMetrics.iconControl,
            color: action.destructive || !action.enabled
                ? foreground
                : palette.textSecondary,
          ),
          SizedBox(width: touch ? 14 : 8),
        ],
        Expanded(
          child: Text(
            action.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: chromeStyle(
              size: touch ? AppTypeScale.body : AppTypeScale.control,
              line: AppPlatform.hasPointer ? 16 : 20,
              weight: AppWeight.regular,
              color: foreground,
            ),
          ),
        ),
        if (action.hint case final hint?) ...[
          SizedBox(width: touch ? 18 : 10),
          Text(
            hint,
            maxLines: 1,
            style: chromeStyle(
              size: AppTypeScale.control,
              line: AppPlatform.hasPointer ? 16 : 20,
              weight: AppWeight.regular,
              color: palette.textTertiary,
            ),
          ),
        ],
        if (action.checked == true) ...[
          SizedBox(width: touch ? 18 : 10),
          KapyIcon(
            KapyIcons.checkRounded,
            size: touch
                ? AppControlMetrics.iconAction
                : AppControlMetrics.iconControl,
            color: palette.textSecondary,
          ),
        ],
      ],
    );
    if (action.checked == null) return row;
    return Semantics(checked: action.checked, child: row);
  }
}
