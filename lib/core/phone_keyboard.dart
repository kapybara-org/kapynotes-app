import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import 'platform.dart';

/// The app's rule for a finger outside a text field, as it lands and as it
/// lifts.
final touchUnfocusActions = <Type, Action<Intent>>{
  EditableTextTapOutsideIntent: TouchUnfocusAction(),
  EditableTextTapUpOutsideIntent: _TouchUpUnfocusAction(),
};

/// The fingers down outside a field with words selected in it, each with those
/// words, until it lifts or moves too far to be a tap.
final _presses = <int, (PointerDownEvent, TextSelection)>{};

/// On a phone, a finger that lands outside a text field's tap group puts its
/// keyboard away, as a click outside one already does on the desktop.
/// Flutter keeps a touch's focus everywhere but the web, which left a field
/// whose return key sends, such as Kapy AI's, with no way to close its
/// keyboard and reach the bar under it. A scroll that starts outside the
/// field closes it the same way, since it starts with that finger.
///
/// Words selected in the field stay selected through a scroll, since they are
/// drawn only while it has the focus; a tap outside lets them go as the finger
/// lifts, which takes the rest of [touchUnfocusActions].
///
/// Every other pointer, and every desktop, gets Flutter's own rule. The note
/// editor is no [EditableText] and keeps a rule of its own, so a finger under
/// a note's text still puts the caret there.
class TouchUnfocusAction extends Action<EditableTextTapOutsideIntent> {
  @override
  Object? invoke(EditableTextTapOutsideIntent intent) {
    final down = intent.pointerDownEvent;
    if (AppPlatform.isMobile && down.kind == PointerDeviceKind.touch) {
      final selected = _selectionIn(intent.focusNode);
      if (selected == null || selected.isCollapsed) {
        intent.focusNode.unfocus();
      } else {
        _presses[down.pointer] = (down, selected);
        GestureBinding.instance.pointerRouter.addRoute(down.pointer, _follow);
      }
      return null;
    }
    return callingAction?.invoke(intent);
  }

  static void _follow(PointerEvent event) {
    final down = _presses[event.pointer]?.$1;
    if (down != null &&
        event is! PointerUpEvent &&
        event is! PointerCancelEvent &&
        !_moved(down, event)) {
      return;
    }
    _presses.remove(event.pointer);
    GestureBinding.instance.pointerRouter.removeRoute(event.pointer, _follow);
  }
}

/// Lets go of the words on a tap. Flutter tells a field of the lift before any
/// recognizer hears of it, so a tap that asks for the focus, for this field or
/// another, asks after this and gets it.
class _TouchUpUnfocusAction extends Action<EditableTextTapUpOutsideIntent> {
  @override
  void invoke(EditableTextTapUpOutsideIntent intent) {
    final up = intent.pointerUpEvent;
    if (_presses[up.pointer] case (
      final down,
      final selected,
    ) when !_moved(down, up) && _selectionIn(intent.focusNode) == selected) {
      intent.focusNode.unfocus();
    }
  }
}

bool _moved(PointerDownEvent down, PointerEvent event) =>
    (event.position - down.position).distance > kTouchSlop;

TextSelection? _selectionIn(FocusNode focusNode) => focusNode.context
    ?.findAncestorStateOfType<EditableTextState>()
    ?.textEditingValue
    .selection;

/// A control that works with the keyboard up, such as Send or the model
/// picker. On a phone it joins the text fields' tap group, so touching it
/// keeps the field focused and the keyboard up. On the desktop it stays
/// outside, so a click on it drops the field's focus as it always has.
class KeepsKeyboard extends StatelessWidget {
  const KeepsKeyboard({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      TextFieldTapRegion(enabled: AppPlatform.isMobile, child: child);
}
