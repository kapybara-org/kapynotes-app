import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// One Escape closes what's open, whether or not a tooltip is showing.
///
/// Since Flutter 3.50 a showing tooltip takes Escape for itself, ahead of the
/// focus tree, so with the pointer resting on a button a dialog, Settings or
/// a menu needed a second press. Dismissing the tooltip first is not enough:
/// it fades out, and it keeps taking key presses until it is gone. So this
/// early key handler sends the tooltip off and hands the same press to the
/// focus tree itself, as the framework would with no tooltip showing, and
/// the press goes no further. On the way it passes over the app's own
/// tooltip catcher, which [WidgetsApp] puts just inside its shortcuts and
/// which took the first press on 3.47 too, so a dialog that closes through
/// the default Escape shortcut closes now as well.
///
/// What takes Escape ahead of the focus tree (a tab being dragged, the
/// editor's menu) does it through [takeFirst], not as an early key handler of
/// its own, so a press it takes never reaches the focus tree as well.
abstract final class EscapeKey {
  static final _first = <OnKeyEventCallback>[];
  static FocusManager? _on;

  /// Listens on the app's focus manager. Once, after the binding is up.
  static void install() {
    if (identical(_on, FocusManager.instance)) return;
    _on?.removeEarlyKeyEventHandler(_onKey);
    _on = FocusManager.instance..addEarlyKeyEventHandler(_onKey);
  }

  /// [handler] sees Escape before the focus tree, the latest first, until
  /// [release]d.
  static void takeFirst(OnKeyEventCallback handler) {
    install();
    _first.add(handler);
  }

  static void release(OnKeyEventCallback handler) => _first.remove(handler);

  static KeyEventResult _onKey(KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.escape) {
      return KeyEventResult.ignored;
    }
    for (final handler in _first.reversed.toList()) {
      final result = handler(event);
      if (result != KeyEventResult.ignored) return result;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final focus = FocusManager.instance.primaryFocus;
    if (focus == null || !RawTooltip.dismissAllToolTips()) {
      return KeyEventResult.ignored;
    }
    final catcher = _tooltipCatcher(focus.context);
    for (final node in [focus, ...focus.ancestors]) {
      if (catcher != null && identical(node.context, catcher)) continue;
      final result = node.onKeyEvent?.call(node, event);
      if (result != null && result != KeyEventResult.ignored) break;
    }
    return KeyEventResult.handled;
  }

  /// The Focus [WidgetsApp] builds first inside its [Localizations], whose
  /// only work is to take Escape while a tooltip shows.
  static Element? _tooltipCatcher(BuildContext? context) {
    Element? app;
    context?.visitAncestorElements((element) {
      if (element.widget is WidgetsApp) app = element;
      return app == null;
    });
    var inside = false;
    Element? catcher;
    void visit(Element element) {
      if (catcher != null) return;
      if (inside && element.widget is Focus) {
        catcher = element;
        return;
      }
      if (element.widget is Localizations) inside = true;
      element.visitChildElements(visit);
    }

    app?.visitChildElements(visit);
    return catcher;
  }
}
