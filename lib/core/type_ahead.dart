import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// A text field that is not an [EditableText] and can still take what was
/// typed while it was on its way.
abstract interface class TypeAheadField {
  /// Puts [text] in place of the selection, as typing it would.
  void takeTyping(String text);
}

/// [value] with [text] in place of its selection and the caret after it, as
/// typing [text] would leave it.
TextEditingValue typedInto(TextEditingValue value, String text) {
  final selection = value.selection.isValid
      ? value.selection
      : TextSelection.collapsed(offset: value.text.length);
  return TextEditingValue(
    text: value.text.replaceRange(selection.start, selection.end, text),
    selection: TextSelection.collapsed(offset: selection.start + text.length),
  );
}

/// Keeps the keys typed just after a shortcut that opens a field, and gives
/// them to that field once it has the keyboard (KAP-388).
///
/// A field opened by a shortcut takes the keyboard on a later frame: its
/// note, menu or bubble has to be built first. Until then the field the
/// person was in still has it, so on a slow frame whatever they type next
/// lands there. With a selection, as after select all, that replaces it, and
/// after a new note the old note's editor goes with its undo history on that
/// same frame.
///
/// [hold] takes those keys before the focused field sees them. Letters,
/// spaces, ↵, ⇧↵ and ⌫ are kept, as are a paste and esc, which are done in
/// the new field in their turn; other plain keys are dropped. Chords with ⌘
/// or Ctrl still reach the shortcuts, apart from the ones that edit (cut,
/// undo, redo, delete), which are dropped; a shortcut that runs through
/// [inTurn] waits for the keys typed before it. Once the keyboard has moved, or
/// after a few frames when it stays where it was, everything kept goes into
/// the field that has it, in the order it was typed, a key at a time as
/// typing it would have: a `/` starts a command there, and ↵ goes first to
/// what the field answers it with, as asking in Kapy AI, and is a new line,
/// or submits a one-line field, only where nothing does. ⇧↵ is a new line.
///
/// A field that says when it is [ready] is waited for instead, however many
/// frames that takes, and up to [readyWait] (KAP-737): a new note's title
/// is built only once its note exists, which on a busy machine, or while a
/// recording is written out, is well after the keyboard has moved
/// elsewhere. Keys are kept till the title has the keyboard and its text
/// input, so none are lost on the way.
abstract final class TypeAhead {
  static _Hold? _hold;

  /// How long a hold waits for the field it was told of before it gives
  /// what it kept to whatever has the keyboard, unless that is still the
  /// field the keys were typed over, when they are dropped.
  static const readyWait = Duration(seconds: 3);

  /// Starts keeping keys, from the shortcut that opens a field. A second
  /// call while keys are kept adds to the same hold.
  ///
  /// With [ready], the keys are kept until it says the field they are for
  /// has the keyboard; a second call's [ready] takes the place of the
  /// first's.
  static void hold({bool Function()? ready}) {
    if (_hold case final hold?) {
      if (ready != null) {
        hold
          ..waitFor(ready)
          ..nextFrame();
      }
      return;
    }
    final hold = _hold = _Hold(FocusManager.instance.primaryFocus);
    FocusManager.instance.addEarlyKeyEventHandler(hold.key);
    if (ready != null) hold.waitFor(ready);
    hold.nextFrame();
  }

  /// Runs [open], what a shortcut does, at once, or while keys are kept,
  /// once the keys typed before it have gone into the field they were kept
  /// for. Keys typed after it are kept on, for the field [open] opens, if
  /// it holds them as it opens one, or else for whatever has the keyboard
  /// after it. So ⌘N, a title, ⌘J and a question put the title in the new
  /// note and the question in Kapy AI however slow the frames, where one
  /// hold for both gave all of it to whichever field took the keyboard
  /// first.
  static void inTurn(VoidCallback open) {
    final hold = _hold;
    if (hold == null) return open();
    hold.typed.add(_Turn(open));
  }

  /// Gives what is kept to the field that has the keyboard now, as when the
  /// field it was kept for will not come.
  static void letGo() => _hold?.letGo();
}

final class _Hold {
  _Hold(this.from);

  /// Where the keyboard was when the hold began.
  final FocusNode? from;

  /// What was typed, in order: text, [_paste], [_enter], [_escape] or a
  /// shortcut's [_Turn].
  final List<Object> typed = [];
  var _frames = 0;
  var _releasing = false;

  /// Says whether the field the keys are for has the keyboard, when the
  /// hold waits for one; see [TypeAhead.hold].
  bool Function()? _ready;
  Timer? _readyWait;

  void waitFor(bool Function() ready) {
    if (_releasing) return;
    _ready = ready;
    if (_readyWait == null) {
      FocusManager.instance.addListener(nextFrame);
      _readyWait = Timer(TypeAhead.readyWait, _waitedTooLong);
    }
  }

  /// The field the keys were kept for never took the keyboard: they go to
  /// another field that has it, but never back to the one they were typed
  /// over, whose selection they would replace (KAP-388).
  void _waitedTooLong() {
    if (FocusManager.instance.primaryFocus == from) {
      final turn = typed.indexWhere((key) => key is _Turn);
      typed.removeRange(0, turn < 0 ? typed.length : turn);
    }
    letGo();
  }

  void letGo() {
    if (TypeAhead._hold != this || _releasing) return;
    unawaited(_release(FocusManager.instance.primaryFocus));
  }

  static const _paste = _Kept.paste;
  static const _enter = _Kept.enter;
  static const _escape = _Kept.escape;
  static const _maxFrames = 4;
  static const _pasteWait = Duration(seconds: 1);

  KeyEventResult key(KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final keys = HardwareKeyboard.instance;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.backspace) {
      _erase();
      return KeyEventResult.handled;
    }
    if (keys.isControlPressed || keys.isMetaPressed) {
      if (key == LogicalKeyboardKey.keyV) {
        typed.add(_paste);
        return KeyEventResult.handled;
      }
      return key == LogicalKeyboardKey.keyX ||
              key == LogicalKeyboardKey.keyZ ||
              key == LogicalKeyboardKey.keyY ||
              key == LogicalKeyboardKey.delete
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.escape) {
      typed.add(_escape);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      typed.add(keys.isShiftPressed ? '\n' : _enter);
      return KeyEventResult.handled;
    }
    final character = event.character;
    if (character != null &&
        character.isNotEmpty &&
        character.runes.every((rune) => rune >= 0x20 && rune != 0x7f)) {
      typed.add(character);
    }
    return KeyEventResult.handled;
  }

  void _erase() {
    if (typed.isEmpty || typed.last is _Turn) return;
    final last = typed.removeLast();
    if (last is! String) return;
    final runes = last.runes.toList()..removeLast();
    if (runes.isNotEmpty) typed.add(String.fromCharCodes(runes));
  }

  /// Looks again as the next frame begins, when the one before it and the
  /// focus changes it asked for are done.
  void nextFrame() =>
      SchedulerBinding.instance.scheduleFrameCallback((_) => _settle());

  /// Waiting for a field that is [_ready], only that lets the keys go, or
  /// another text field taking the keyboard, as one the keys typed meanwhile
  /// were meant for: the focus moving is when to look again.
  void _settle() {
    if (TypeAhead._hold != this || _releasing) return;
    final focused = FocusManager.instance.primaryFocus;
    if (_ready case final ready?) {
      if (ready() || (focused != from && _takesText(focused))) {
        unawaited(_release(focused));
      }
      return;
    }
    _frames++;
    if (focused == from && _frames < _maxFrames) return nextFrame();
    unawaited(_release(focused));
  }

  static bool _takesText(FocusNode? node) =>
      node?.context?.findAncestorStateOfType<EditableTextState>() != null;

  Future<void> _release(FocusNode? focused) async {
    _releasing = true;
    final context = focused?.context;
    _Turn? turn;
    var i = 0;
    try {
      while (i < typed.length) {
        if (typed[i] case final _Turn next) {
          turn = next;
          i++;
          break;
        }
        if (context == null ||
            !context.mounted ||
            identical(typed[i], _escape)) {
          if (context != null && context.mounted) {
            _press(focused!, LogicalKeyboardKey.escape);
          }
          final next = typed.indexWhere((key) => key is _Turn, i);
          i = next < 0 ? typed.length : next;
          continue;
        }
        if (identical(typed[i], _enter)) {
          i++;
          if (!_press(focused!, LogicalKeyboardKey.enter)) _type(context, '\n');
          continue;
        }
        if (identical(typed[i], _paste)) {
          i++;
          final pasted = Actions.maybeInvoke(
            context,
            const PasteTextIntent(SelectionChangedCause.keyboard),
          );
          try {
            await (pasted is Future
                    ? pasted
                    : Clipboard.getData(Clipboard.kTextPlain))
                .timeout(_pasteWait);
          } on Object {
            // A paste that fails or hangs still lets the rest of the keys go.
          }
          continue;
        }
        for (final character in (typed[i++] as String).characters) {
          if (!context.mounted) break;
          _type(context, character);
        }
      }
    } finally {
      FocusManager.instance.removeEarlyKeyEventHandler(key);
      if (_readyWait != null) FocusManager.instance.removeListener(nextFrame);
      _readyWait?.cancel();
      TypeAhead._hold = null;
    }
    if (turn case final turn?) {
      final rest = typed.sublist(i);
      scheduleMicrotask(() => turn.take(rest));
    }
  }

  /// Presses [key], esc or ↵, where the keyboard now is, as the focus tree
  /// would have passed it on: from [focused] up, until something takes it.
  /// Says whether something did; a text field passes ↵ on to its text input.
  /// A text field on a Mac hands esc to the system, which answers it with
  /// its cancel selector, and Flutter turns that into Dismiss, so this does
  /// the same.
  static bool _press(FocusNode focused, LogicalKeyboardKey key) {
    final event = KeyDownEvent(
      physicalKey: key == LogicalKeyboardKey.escape
          ? PhysicalKeyboardKey.escape
          : PhysicalKeyboardKey.enter,
      logicalKey: key,
      timeStamp: Duration.zero,
    );
    for (final node in [focused, ...focused.ancestors]) {
      final result = node.onKeyEvent?.call(node, event);
      if (result == KeyEventResult.handled) return true;
      if (result == KeyEventResult.skipRemainingHandlers) {
        final context = focused.context;
        if (key == LogicalKeyboardKey.escape &&
            defaultTargetPlatform == TargetPlatform.macOS &&
            context != null &&
            context.mounted) {
          Actions.maybeInvoke(context, const DismissIntent());
        }
        return false;
      }
    }
    return false;
  }

  /// Puts [text] into the field [context], the keyboard's focus, belongs to.
  static void _type(BuildContext context, String text) {
    context.visitAncestorElements((element) {
      if (element is! StatefulElement) return true;
      switch (element.state) {
        case final TypeAheadField field:
          field.takeTyping(text);
        case final EditableTextState field when !field.widget.readOnly:
          final lines = field.widget.maxLines == 1 ? text.split('\n') : [text];
          for (final (index, line) in lines.indexed) {
            if (!field.mounted) break;
            if (index > 0) {
              field.performAction(
                field.widget.textInputAction ?? TextInputAction.done,
              );
            }
            if (line.isEmpty || !field.mounted) continue;
            field.userUpdateTextEditingValue(
              typedInto(field.textEditingValue, line),
              SelectionChangedCause.keyboard,
            );
          }
        case EditableTextState():
          break;
        default:
          return true;
      }
      return false;
    });
  }
}

/// A key kept as itself rather than as text.
enum _Kept { paste, enter, escape }

/// A shortcut pressed while keys were kept: see [TypeAhead.inTurn].
final class _Turn {
  _Turn(this.open);

  final VoidCallback open;

  /// Does what the shortcut does, then keeps [rest], the keys typed after
  /// it, ahead of any typed from now on, for the field it opens.
  void take(List<Object> rest) {
    open();
    if (rest.isEmpty) return;
    if (TypeAhead._hold == null) TypeAhead.hold();
    TypeAhead._hold!.typed.insertAll(0, rest);
  }
}
