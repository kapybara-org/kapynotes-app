import 'package:flutter/foundation.dart';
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
///
/// What closes only once nothing nearer the person has used the press (a
/// tip at the page's foot, what Focus mode brought back over the note, the
/// mode itself) waits for it through [takeLast], under an [EscapeLast]
/// around the page.
abstract final class EscapeKey {
  static final _first = <OnKeyEventCallback>[];
  static final _last = <bool Function()>[];
  static FocusManager? _on;

  /// The Escape press nothing has used yet: pressed alone, not a held key's
  /// repeat, and neither taken first nor [taken] by a key handler.
  static KeyDownEvent? _press;
  static KeyEvent? _taken;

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

  /// [handler] is asked about an Escape press that came up to an
  /// [EscapeLast] with nothing nearer having used it, the latest first, until
  /// one says it took the press. Until [releaseLast]d.
  static void takeLast(bool Function() handler) {
    install();
    _last.add(handler);
  }

  static void releaseLast(bool Function() handler) => _last.remove(handler);

  /// Says that [event] put something away though it goes on to the focus
  /// tree, as a key handler on [HardwareKeyboard] lets it, so nothing waiting
  /// in [takeLast] takes the same press.
  static void taken(KeyEvent event) {
    _taken = event;
    if (identical(event, _press)) _press = null;
  }

  static KeyEventResult _onKey(KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.escape) {
      if (event is KeyDownEvent) _press = null;
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent) {
      final keys = HardwareKeyboard.instance;
      _press =
          identical(event, _taken) ||
              keys.isMetaPressed ||
              keys.isControlPressed ||
              keys.isAltPressed ||
              keys.isShiftPressed
          ? null
          : event;
    } else if (event is KeyRepeatEvent) {
      _press = null;
    }
    for (final handler in _first.reversed.toList()) {
      final result = handler(event);
      if (result != KeyEventResult.ignored) {
        _press = null;
        return result;
      }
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
      if (result == KeyEventResult.skipRemainingHandlers) {
        // A text field on a Mac hands Escape to the system, which answers
        // with its cancel selector, a dismiss; the press stops here, so it
        // is answered here.
        final context = focus.context;
        if (event is KeyDownEvent &&
            defaultTargetPlatform == TargetPlatform.macOS &&
            context != null &&
            !_composing()) {
          Actions.maybeInvoke(context, const DismissIntent());
        }
      }
      if (result != null && result != KeyEventResult.ignored) break;
    }
    return KeyEventResult.handled;
  }

  /// Hands the press nothing has used yet to [takeLast]'s handlers, the
  /// latest first; says whether one took it. Never while an input method is
  /// putting a word together where the keyboard is: Escape is its own then.
  static bool _offerLast() {
    if (_press == null || _composing()) return false;
    for (final handler in _last.reversed.toList()) {
      if (handler()) {
        _press = null;
        return true;
      }
    }
    return false;
  }

  static bool _composing() {
    var composing = false;
    final context = FocusManager.instance.primaryFocus?.context;
    if (context is! Element) return false;
    bool visit(Element element) {
      if (element case StatefulElement(:final TextInputClient state)) {
        final value = state.currentTextEditingValue;
        composing =
            value != null &&
            value.isComposingRangeValid &&
            !value.composing.isCollapsed;
        return false;
      }
      return true;
    }

    if (visit(context)) context.visitAncestorElements(visit);
    return composing;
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

/// Where an Escape press nothing nearer the person used comes to: what holds
/// the keyboard passes the press on as a dismiss when it has nothing of its
/// own to close, as a text field does, and the dismiss comes up to here. It
/// goes to [EscapeKey.takeLast]'s handlers; when none takes it, it goes on
/// as before, so a Mac in full screen still leaves it.
class EscapeLast extends StatelessWidget {
  const EscapeLast({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      Actions(actions: {DismissIntent: _EscapeLastAction()}, child: child);
}

class _EscapeLastAction extends Action<DismissIntent> {
  @override
  bool isEnabled(DismissIntent intent) => EscapeKey._press != null;

  @override
  bool invoke(DismissIntent intent) => EscapeKey._offerLast();

  @override
  KeyEventResult toKeyEventResult(DismissIntent intent, Object? took) =>
      took == true ? KeyEventResult.handled : KeyEventResult.ignored;
}
