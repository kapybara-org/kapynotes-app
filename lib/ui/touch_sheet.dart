import 'dart:ui' show SemanticsHitTestBehavior;

import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import 'clear_of_window_buttons.dart';
import 'kapy_ai/kapy_call_inset.dart';
import 'regular_width.dart';

/// The card's width at [WindowLayout.regular].
const double kTouchCardWidth = 540;

/// The room left above and below a touch card, inside the safe area.
const double kTouchCardMargin = 40;

/// Whether [context] is inside a sheet that is showing as a centred card, so a
/// sheet's own frame can leave out what only a bottom sheet has: the grabber,
/// the rounded top, the room for the home indicator.
bool inTouchCard(BuildContext context) =>
    context.dependOnInheritedWidgetOfExactType<_TouchCard>() != null;

/// Opens [builder] on a touch screen, as the layout of the window asks, and
/// keeps asking while it is open: a bottom sheet in a phone-width window, and
/// a [kTouchCardWidth] card centred in the safe area over the scrim at
/// [WindowLayout.regular]. A tablet, whose layout is [WindowLayout.desktop],
/// keeps the bottom sheet.
///
/// One route serves both forms. The choice is made in the route's build from
/// the window's current size, so a phone that unfolds, or folds again, with a
/// sheet open changes its form in place, and what is inside keeps its state.
/// What [builder] draws is the same in either; [inTouchCard] says which.
///
/// The options are the bottom sheet's own. The scrim is the palette's unless
/// [barrierColor] says otherwise. A card paints [backgroundColor] behind the
/// content and clips to its corners.
Future<T?> showTouchSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  bool useSafeArea = false,
  bool useRootNavigator = false,
  Color? backgroundColor = Colors.transparent,
  Color? barrierColor,
  ShapeBorder? shape,
  RouteSettings? routeSettings,
}) {
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  final localizations = MaterialLocalizations.of(context);
  final theme = Theme.of(context);
  final sheetTheme = theme.bottomSheetTheme;
  return navigator.push(
    _TouchSheetRoute<T>(
      body: builder,
      content: GlobalKey(),
      cardColor:
          backgroundColor ??
          sheetTheme.modalBackgroundColor ??
          sheetTheme.backgroundColor ??
          theme.colorScheme.surfaceContainerLow,
      capturedThemes: InheritedTheme.capture(
        from: context,
        to: navigator.context,
      ),
      isScrollControlled: isScrollControlled,
      useSafeArea: useSafeArea,
      backgroundColor: backgroundColor,
      shape: shape,
      barrierLabel: localizations.scrimLabel,
      barrierOnTapHint: localizations.scrimOnTapHint(
        localizations.bottomSheetLabel,
      ),
      modalBarrierColor: barrierColor ?? context.palette.scrim,
      settings: routeSettings,
    ),
  );
}

/// Opens [builder] as a dialog on a Mac, a PC or Linux, and as
/// [showTouchSheet] does on a touch screen, with `asSheet` true there. The one
/// place a panel chooses between the two. A dialog's [WindowButtonsCard]
/// stays clear of a Mac's window buttons.
Future<T?> showSheetOrDialog<T>(
  BuildContext context, {
  required Widget Function(bool asSheet) builder,
  RouteSettings? routeSettings,
}) {
  if (!AppPlatform.isMobile) {
    return showDialog<T>(
      context: context,
      builder: (_) => ClearOfWindowButtons(child: builder(false)),
      routeSettings: routeSettings,
    );
  }
  return showTouchSheet<T>(
    context,
    builder: (_) => builder(true),
    routeSettings: routeSettings,
  );
}

/// A phone sheet's room for the keyboard: [child] rides up over it, and
/// [color], the sheet's own, carries on behind it to the bottom of the
/// screen. An iPhone's keyboard has round corners that show what is behind
/// them, which is then the sheet rather than the dimmed page. Nothing is
/// drawn with the keyboard down, or once [child] has been pulled down to
/// nothing. A card has no keyboard insets of its own, so there it is [child].
class SheetOverKeyboard extends StatelessWidget {
  const SheetOverKeyboard({
    super.key,
    required this.color,
    required this.child,
  });

  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: CustomPaint(
        painter: _BehindKeyboard(color, keyboard),
        child: child,
      ),
    );
  }
}

class _BehindKeyboard extends CustomPainter {
  const _BehindKeyboard(this.color, this.keyboard);

  final Color color;
  final double keyboard;

  @override
  void paint(Canvas canvas, Size size) {
    if (keyboard <= 0 || size.isEmpty) return;
    canvas.drawRect(
      Rect.fromLTWH(0, size.height, size.width, keyboard),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_BehindKeyboard oldDelegate) =>
      oldDelegate.color != color || oldDelegate.keyboard != keyboard;
}

class _TouchSheetRoute<T> extends ModalBottomSheetRoute<T> {
  _TouchSheetRoute({
    required WidgetBuilder body,
    required GlobalKey content,
    required this.cardColor,
    super.capturedThemes,
    super.isScrollControlled = true,
    super.useSafeArea,
    super.backgroundColor,
    super.shape,
    super.barrierLabel,
    super.barrierOnTapHint,
    super.modalBarrierColor,
    super.settings,
  }) : _body = body,
       _content = content,
       super(
         builder: (_) => KeyedSubtree(
           key: content,
           child: Builder(builder: body),
         ),
       );

  final Color cardColor;
  final WidgetBuilder _body;

  /// Holds the content in both forms, so changing between them keeps its
  /// state.
  final GlobalKey _content;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => Builder(
    builder: (context) {
      if (windowLayout(context) != WindowLayout.regular) {
        final call = KapyCallInset.of(context);
        return Padding(
          padding: EdgeInsets.only(
            top: useSafeArea || call == null
                ? 0
                : call.extra * (1 + call.system / KapyCallInset.space),
          ),
          child: super.buildPage(context, animation, secondaryAnimation),
        );
      }
      final card = FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          hitTestBehavior: SemanticsHitTestBehavior.opaque,
          child: SafeArea(
            minimum: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: kTouchCardMargin),
              child: Center(
                child: SizedBox(
                  width: kTouchCardWidth,
                  child: _TouchCard(
                    child: Material(
                      color: cardColor,
                      shape: const RoundedRectangleBorder(
                        borderRadius: BorderRadius.all(
                          Radius.circular(AppRadii.surface),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: MediaQuery.removeViewInsets(
                        context: context,
                        removeBottom: true,
                        child: KeyedSubtree(
                          key: _content,
                          child: Builder(builder: _body),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      return capturedThemes?.wrap(card) ?? card;
    },
  );
}

class _TouchCard extends InheritedWidget {
  const _TouchCard({required super.child});

  @override
  bool updateShouldNotify(_TouchCard oldWidget) => false;
}
