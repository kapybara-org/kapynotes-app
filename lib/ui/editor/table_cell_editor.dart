import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show BoxHeightStyle, BoxWidthStyle;

import 'package:flutter/gestures.dart'
    show kDoubleTapSlop, kDoubleTapTimeout, kTouchSlop;
// Needed for the key types the Tab handling below reads: material_ui does not
// re-export KeyDownEvent, LogicalKeyboardKey or HardwareKeyboard.
import 'package:flutter/rendering.dart'
    show BoxHitTestResult, RenderEditable, RenderProxyBox;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import '../focus_ring.dart';
import 'table_controls.dart';

/// The field that opens over one cell of a table.
///
/// A table is drawn as a grid and its own text is hidden, so there is nothing in
/// the note to type into: the caret cannot sit among pipes nobody can see, and a
/// cell whose words wrap onto three lines has no single line of the note to be.
/// So a real [TextField] is placed exactly over the painted cell, holding that
/// cell's source, and every keystroke is spliced back into the one note string.
///
/// A real field rather than hand-rolled key handling, because everything a cell
/// needs comes with it: composition for an IME, selection handles and the edit
/// menu on a phone, and a caret that behaves.
///
/// It covers the whole painted cell, with the cell's own padding, alignment and
/// weight, so that opening it moves no word: the grid simply gains a caret.
///
/// It lives in the **root** overlay. The text pane clips its children, so a cell
/// on the first row would otherwise have its editor sliced off — the same reason
/// `LinkPopover` does this. It is an overlay rather than a route, so the mobile
/// popup keyboard policy leaves it alone and it can raise a keyboard.
class TableCellEditor extends ChangeNotifier {
  OverlayEntry? _entry;
  Rect _anchor = Rect.zero;

  /// The left and right of the frame a table scrolls sideways in, which the
  /// field is cut to, as the cell it is over is: null for a table that fits.
  ({double left, double right})? _view;
  TextStyle _style = const TextStyle();
  String? _hint;
  Color _hintColor = const Color(0x00000000);
  TextAlign _textAlign = TextAlign.left;
  double _padding = 10;
  double _top = 0;
  Color _background = const Color(0x00000000);

  /// Whether an Android keyboard may learn words typed in the cell: not in a
  /// hidden note's table.
  bool keyboardLearns = true;

  final TextEditingController field = TextEditingController();

  /// The handler sits on the field's own node, so Tab is seen before focus
  /// traversal can claim it. The note's field is watched the same way, one level
  /// above it.
  late final FocusNode focus = NoRingFocusNode(
    debugLabel: 'table cell',
    onKeyEvent: (node, event) =>
        _handleKey(event) ? KeyEventResult.handled : KeyEventResult.ignored,
  );

  /// The note the cell belongs to, where a chord the cell has no use for goes
  /// on to. See [_passOn].
  BuildContext? _note;

  /// The chords that put something into the note, as Insert image. From a
  /// cell they would land in the table's words, so [_passOn] keeps them back.
  List<ShortcutActivator> _intoNote = const [];
  ValueChanged<String>? _onChanged;
  VoidCallback? _onDone;
  ValueChanged<Offset>? _onTapOutside;
  PointerDownEventListener? _onPointerDown;
  bool Function(int pointer)? _waitsFor;

  /// Presses the field lets through to what is under it: the table's grips,
  /// its "+" and its column borders, which reach over the cell's edge.
  bool Function(Offset global)? _passThrough;
  ValueChanged<bool>? _onTab;
  ValueChanged<AxisDirection>? _onArrow;
  ValueChanged<TableCommand>? _onCommand;
  ValueChanged<({Offset at, List<ContextMenuButtonItem> items})>?
  _onContextMenu;
  VoidCallback? _onUndo;
  VoidCallback? _onRedo;

  /// Claims Tab, Shift+Tab, Escape, undo and redo, and an arrow key pressed
  /// at the edge of the cell's words; every other key belongs to the field,
  /// Return among them, which starts a new line in the cell as it does in Word
  /// and Google Docs.
  ///
  /// Any other modifier is left alone, so `Ctrl+Tab` still walks to the next
  /// note — the same rule the note's own Tab handling follows — and Shift with
  /// an arrow still extends a selection.
  bool _handleKey(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;
    // A table's own shortcuts first: they are chords nothing in a cell uses.
    // Moving a column is not among them, because in a cell those keys extend
    // the selection by a word.
    if (tableCommandFor(event, columnMoves: false) case final command?) {
      _onCommand?.call(command);
      return true;
    }
    final key = event.logicalKey;
    final keyboard = HardwareKeyboard.instance;
    final command = keyboard.isControlPressed || keyboard.isMetaPressed;
    if (command && !keyboard.isAltPressed) {
      if (key == LogicalKeyboardKey.keyZ) {
        (keyboard.isShiftPressed ? _onRedo : _onUndo)?.call();
        return true;
      }
      if (key == LogicalKeyboardKey.keyY && keyboard.isControlPressed) {
        _onRedo?.call();
        return true;
      }
    }
    if (key == LogicalKeyboardKey.escape) {
      _onDone?.call();
      return true;
    }
    final modified =
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed;
    final direction = switch (key) {
      LogicalKeyboardKey.arrowUp => AxisDirection.up,
      LogicalKeyboardKey.arrowDown => AxisDirection.down,
      LogicalKeyboardKey.arrowLeft => AxisDirection.left,
      LogicalKeyboardKey.arrowRight => AxisDirection.right,
      _ => null,
    };
    if (direction != null) {
      if (modified || keyboard.isShiftPressed || !_atEdge(direction)) {
        return false;
      }
      _onArrow?.call(direction);
      return true;
    }
    if (key != LogicalKeyboardKey.tab) return false;
    if (modified) return false;
    _onTab?.call(keyboard.isShiftPressed);
    return true;
  }

  /// The keys the field edits and moves with. Their chords, as Cmd+Backspace
  /// or Ctrl+Left, belong to the words in the cell: the app's text shortcuts
  /// take them further up, after [_passOn], so it leaves them alone.
  static final _editingKeys = {
    LogicalKeyboardKey.backspace,
    LogicalKeyboardKey.delete,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.home,
    LogicalKeyboardKey.end,
    LogicalKeyboardKey.pageUp,
    LogicalKeyboardKey.pageDown,
  };

  /// A chord neither the cell nor its field took, as Ctrl+N or Cmd+N, goes on
  /// from where the note sits, as it would from the note's own words: the
  /// field is in the root overlay, outside the window and its shortcuts.
  KeyEventResult _passOn(FocusNode node, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    final note = _note;
    if (note == null ||
        !note.mounted ||
        _editingKeys.contains(event.logicalKey) ||
        _intoNote.any((chord) => chord.accepts(event, keyboard)) ||
        !(keyboard.isControlPressed || keyboard.isMetaPressed)) {
      return KeyEventResult.ignored;
    }
    final from = Focus.maybeOf(note, scopeOk: true);
    for (final node in [?from, ...?from?.ancestors]) {
      final result = node.onKeyEvent?.call(node, event);
      if (result != null && result != KeyEventResult.ignored) return result;
    }
    return KeyEventResult.ignored;
  }

  /// Whether an arrow key has nowhere left to go inside the cell: Left with
  /// the caret before the first character, Right after the last, Up on the
  /// first line of the cell, Down on the last.
  bool _atEdge(AxisDirection direction) {
    final selection = field.selection;
    if (!selection.isValid || !selection.isCollapsed) return false;
    final offset = selection.baseOffset;
    final length = field.text.length;
    switch (direction) {
      case AxisDirection.left:
        return offset == 0;
      case AxisDirection.right:
        return offset == length;
      case AxisDirection.up:
      case AxisDirection.down:
        final editable = _renderEditable();
        if (editable == null) return true;
        double lineOf(int at) =>
            editable.getLocalRectForCaret(TextPosition(offset: at)).center.dy;
        final here = lineOf(offset);
        final edge = direction == AxisDirection.up ? lineOf(0) : lineOf(length);
        return (here - edge).abs() < 1;
    }
  }

  RenderEditable? _renderEditable() {
    final root = focus.context?.findRenderObject();
    if (root == null) return null;
    RenderEditable? found;
    void visit(RenderObject object) {
      if (found != null) return;
      if (object is RenderEditable) {
        found = object;
        return;
      }
      object.visitChildren(visit);
    }

    visit(root);
    return found;
  }

  /// The last press on the cell, while the next one may still make it a
  /// double or triple click. The field counts its own clicks, but the one that
  /// opened the cell landed on the note before the field was there, so it is
  /// counted here, across the two.
  ({Offset at, Duration time, int clicks})? _lastPress;

  /// Where the press that opened the cell went down, and where its drag has
  /// reached, while the button is held. See [pressAt].
  Offset? _pressBase;
  Offset? _pressExtent;

  /// Whether the field still has to be laid out over the pressed cell before
  /// a point on the screen can be turned into a place in its words. A quick
  /// click often lifts before that, and the caret still lands.
  bool _pressPending = false;

  /// Whether the press from [pressAt] is still down, so it can drag.
  bool _pressHeld = false;

  /// Puts the caret where [global] went down on the cell this has just opened
  /// over, as one click in the note's own words does, and starts counting
  /// clicks from it. The field is laid out over the cell in the next frame,
  /// so the caret lands then.
  void pressAt(Offset global, Duration time) {
    _lastPress = (at: global, time: time, clicks: 1);
    _pressBase = global;
    _pressExtent = null;
    _pressPending = true;
    _pressHeld = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _pressPending = false;
        final base = _pressBase;
        if (base != null) _selectAt(base, _pressExtent, 1);
        if (!_pressHeld) _forgetPress();
      })
      ..ensureVisualUpdate();
  }

  /// The press from [pressAt], dragged to [global]: the words between are
  /// selected, as dragging over the note's own words selects them.
  void extendTo(Offset global) {
    if (!_pressHeld || _pressBase == null) return;
    _pressExtent = global;
    if (!_pressPending) _selectAt(_pressBase!, global, 1);
  }

  /// The press from [pressAt] has lifted.
  void endPress() {
    _pressHeld = false;
    if (!_pressPending) _forgetPress();
  }

  void _forgetPress() {
    _pressBase = null;
    _pressExtent = null;
    _pressHeld = false;
  }

  /// Selects at [base] in the field's words as [clicks] clicks there do: the
  /// caret, or the words dragged over to [extent]; the word; the whole cell.
  void _selectAt(Offset base, Offset? extent, int clicks) {
    final editable = _renderEditable();
    if (editable == null || !editable.attached || !editable.hasSize) return;
    final from = editable.getPositionForPoint(base);
    switch (clicks) {
      case 1:
        field.selection = TextSelection(
          baseOffset: from.offset,
          extentOffset: extent == null
              ? from.offset
              : editable.getPositionForPoint(extent).offset,
          affinity: from.affinity,
        );
      case 2:
        final word = editable.getWordBoundary(from);
        field.selection = TextSelection(
          baseOffset: word.start,
          extentOffset: word.end,
        );
      default:
        field.selection = TextSelection(
          baseOffset: 0,
          extentOffset: field.text.length,
        );
    }
  }

  /// A press in the open field. A second or third in quick succession
  /// selects the word or the whole cell once the field has had its say, which
  /// is what it would have done itself had it seen the first click.
  void _fieldPressed(PointerDownEvent event) {
    _onPointerDown?.call(event);
    final last = _lastPress;
    final clicks =
        last != null &&
            event.timeStamp - last.time <= kDoubleTapTimeout &&
            (event.position - last.at).distance <= kDoubleTapSlop
        ? math.min(last.clicks + 1, 3)
        : 1;
    _lastPress = (at: event.position, time: event.timeStamp, clicks: clicks);
    if (clicks < 2 || HardwareKeyboard.instance.isShiftPressed) return;
    scheduleMicrotask(() => _selectAt(event.position, null, clicks));
  }

  /// The lift of a double or triple click, after which the field's own tap
  /// would put a lone caret back. A press that moved is a drag, and what it
  /// selected stays.
  void _fieldReleased(PointerUpEvent event) {
    final last = _lastPress;
    if (last == null ||
        last.clicks < 2 ||
        HardwareKeyboard.instance.isShiftPressed ||
        (event.position - last.at).distance > kTouchSlop) {
      return;
    }
    scheduleMicrotask(() => _selectAt(last.at, null, last.clicks));
  }

  bool get isVisible => _entry != null;
  Rect get anchor => _anchor;

  /// Opens over [anchor], or moves an open one there — which is how it follows
  /// the note as it scrolls, rather than being dismissed by the scroll the way a
  /// popover is.
  ///
  /// [reset] says the editor has moved to a different cell, so its words and
  /// caret start afresh — at the end of the words, or at the start when
  /// [caretAtStart], which is where Right from the cell before arrives. Showing
  /// the same cell again keeps the caret where the writer left it unless the
  /// words themselves have changed underneath it.
  void show(
    BuildContext context, {
    required Rect anchor,
    ({double left, double right})? view,
    required String text,
    required bool caretAtStart,
    required bool reset,
    required TextStyle style,
    String? hint,
    required Color hintColor,
    required TextAlign textAlign,
    required double padding,
    required double top,
    required Color cursorColor,
    required Color background,
    required Color border,
    required ValueChanged<String> onChanged,
    required VoidCallback onDone,
    required ValueChanged<Offset> onTapOutside,
    required PointerDownEventListener onPointerDown,
    required bool Function(int pointer) waitsFor,
    required ValueChanged<bool> onTab,
    required ValueChanged<AxisDirection> onArrow,
    required ValueChanged<TableCommand> onCommand,
    required ValueChanged<({Offset at, List<ContextMenuButtonItem> items})>
    onContextMenu,
    required VoidCallback onUndo,
    required VoidCallback onRedo,
    required List<ShortcutActivator> intoNote,
    bool Function(Offset global)? passThrough,
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;

    _note = context;
    _intoNote = intoNote;
    _passThrough = passThrough;
    _anchor = anchor;
    _view = view;
    _style = style;
    _hint = hint;
    _hintColor = hintColor;
    _textAlign = textAlign;
    _padding = padding;
    _top = top;
    _background = background;
    _onChanged = onChanged;
    _onDone = onDone;
    _onTapOutside = onTapOutside;
    _onPointerDown = onPointerDown;
    _waitsFor = waitsFor;
    _onTab = onTab;
    _onArrow = onArrow;
    _onCommand = onCommand;
    _onContextMenu = onContextMenu;
    _onUndo = onUndo;
    _onRedo = onRedo;
    if (reset) {
      _lastPress = null;
      _forgetPress();
    }
    if (reset || field.text != text) {
      field.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(
          offset: caretAtStart ? 0 : text.length,
        ),
      );
    }

    if (_entry != null) {
      _entry!.markNeedsBuild();
      notifyListeners();
      focus.requestFocus();
      return;
    }

    _entry = OverlayEntry(
      builder: (context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: _passOn,
        child: _TableCellEditorBody(
          editor: this,
          cursorColor: cursorColor,
          border: border,
        ),
      ),
    );
    overlay.insert(_entry!);
    notifyListeners();
    focus.requestFocus();
  }

  /// Moves an already open editor, for a scroll or a re-layout, with its
  /// words [top] below the anchor's top.
  void moveTo(
    Rect anchor, {
    required double top,
    ({double left, double right})? view,
    required TextStyle style,
  }) {
    if (_entry == null ||
        (anchor == _anchor &&
            top == _top &&
            view == _view &&
            style == _style)) {
      return;
    }
    _style = style;
    _anchor = anchor;
    _top = top;
    _view = view;
    _entry!.markNeedsBuild();
  }

  void hide() {
    if (_entry == null) return;
    _entry!.remove();
    _entry = null;
    _onChanged = null;
    _onDone = null;
    _onTapOutside = null;
    _onPointerDown = null;
    _waitsFor = null;
    _onTab = null;
    _onArrow = null;
    _lastPress = null;
    _forgetPress();
    _onCommand = null;
    _onContextMenu = null;
    _onUndo = null;
    _onRedo = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _entry?.remove();
    _entry = null;
    field.dispose();
    focus.dispose();
    super.dispose();
  }
}

/// Keeps one field valid as table source before it reaches the note.
///
/// The pure mutation layer repeats the same checks because edits do not all
/// originate in this widget. Doing it here as well keeps paste and dictation
/// from briefly turning the field into a different value and moving its caret
/// when the note rebuilds.
class _TableCellInputFormatter extends TextInputFormatter {
  const _TableCellInputFormatter();

  /// A line break of any platform's kind is the `\n` the field shows a
  /// `<br>` as, and a bare pipe is escaped so it can't end the cell.
  String _safe(String text) => text
      .replaceAll(RegExp(r'\r\n?'), '\n')
      .replaceAll(RegExp(r'(?<!\\)\|'), r'\|');

  int _map(String text, int offset) =>
      _safe(text.substring(0, offset.clamp(0, text.length))).length;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = _safe(newValue.text);
    if (text == newValue.text) return newValue;
    return TextEditingValue(
      text: text,
      selection: TextSelection(
        baseOffset: _map(newValue.text, newValue.selection.baseOffset),
        extentOffset: _map(newValue.text, newValue.selection.extentOffset),
        affinity: newValue.selection.affinity,
        isDirectional: newValue.selection.isDirectional,
      ),
    );
  }
}

class _TableCellEditorBody extends StatelessWidget {
  const _TableCellEditorBody({
    required this.editor,
    required this.cursorColor,
    required this.border,
  });

  final TableCellEditor editor;
  final Color cursorColor;
  final Color border;

  /// The gap `RenderEditable` keeps free for its caret at the end of every
  /// line — [EditableText]'s one-pixel caret gap plus the caret itself. Taken
  /// off the right padding so that the words wrap exactly where the grid's
  /// painter wrapped them.
  static const _cursorWidth = 1.7;
  static const _caretMargin = 1 + _cursorWidth;

  @override
  Widget build(BuildContext context) {
    final anchor = editor._anchor;
    final view = editor._view;
    final cell = Positioned(
      left: anchor.left,
      top: anchor.top,
      width: anchor.width,
      // Deliberately no height. The cell is at least as tall as its
      // painted row, and grows with its words rather than scrolling them
      // away, exactly as the row itself will once they reach the note.
      child: _PassThrough(
        test: editor._passThrough,
        child: TapRegion(
          groupId: editor,
          // This remains active even while the field briefly loses
          // focus during a note rebuild. Unlike a full-screen Listener,
          // it observes the press without blocking the note underneath.
          onTapOutside: (event) => editor._onTapOutside?.call(event.position),
          child: Material(
            // A TextField requires a Material ancestor, and the root
            // overlay sits above the one the Scaffold provides. Opaque:
            // the painted words under it must not show through.
            color: editor._background,
            child: DecoratedBox(
              // In front of the words rather than around them, so the
              // outline takes no room and moves nothing.
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                border: Border.all(color: border, width: 1.5),
                borderRadius: BorderRadius.circular(2),
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: anchor.height),
                child: Align(
                  // At the top of the row, where the grid draws its words.
                  alignment: Alignment.topLeft,
                  heightFactor: 1,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      editor._padding,
                      editor._top,
                      math.max(0, editor._padding - _caretMargin),
                      0,
                    ),
                    child: Listener(
                      onPointerDown: editor._fieldPressed,
                      onPointerUp: editor._fieldReleased,
                      child: _field(context),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // Cut to the frame of a table that scrolls sideways, as the cell under
    // it is, so that the field never shows past the table's edges. Always
    // there, so the field is never rebuilt when the table starts to scroll.
    return ClipRect(
      clipper: _Sideways(view?.left, view?.right),
      child: Stack(children: [cell]),
    );
  }

  Widget _field(BuildContext context) => TextField(
    key: const ValueKey('table-cell-editor'),
    groupId: editor,
    controller: editor.field,
    focusNode: editor.focus,
    style: editor._style,
    textAlign: editor._textAlign,
    cursorColor: cursorColor,
    cursorWidth: _cursorWidth,
    cursorRadius: const Radius.circular(1),
    maxLines: null,
    expands: false,
    // Return starts a new line in the cell, on a phone's keyboard as on a
    // desktop's; it is kept in the note as a <br>.
    keyboardType: TextInputType.multiline,
    textInputAction: TextInputAction.newline,
    enableIMEPersonalizedLearning: editor.keyboardLearns,
    onChanged: (value) => editor._onChanged?.call(value),
    // The note decides what a finger it waits for does to the cell, and so to
    // its keyboard.
    onTapOutside: (event) {
      if (editor._waitsFor?.call(event.pointer) ?? false) return;
      Actions.maybeInvoke(
        context,
        EditableTextTapOutsideIntent(
          focusNode: editor.focus,
          pointerDownEvent: event,
        ),
      );
    },
    // With a pointer, a right-click in the cell gets the table's own menu,
    // which leads with this field's Cut, Copy and Paste. A phone keeps its
    // familiar toolbar around the selection handles.
    contextMenuBuilder: AppPlatform.hasPointer
        ? (context, state) {
            final items = state.contextMenuButtonItems;
            final at = state.contextMenuAnchors.primaryAnchor;
            state.hideToolbar(false);
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => editor._onContextMenu?.call((at: at, items: items)),
            );
            return const SizedBox.shrink();
          }
        : null,
    inputFormatters: const [_TableCellInputFormatter()],
    // The same refusals the note itself makes: the calculator must never have
    // a value, operator or unit rewritten.
    autocorrect: false,
    enableSuggestions: false,
    textCapitalization: TextCapitalization.none,
    smartDashesType: SmartDashesType.disabled,
    smartQuotesType: SmartQuotesType.disabled,
    selectionHeightStyle: BoxHeightStyle.strut,
    selectionWidthStyle: BoxWidthStyle.tight,
    decoration: InputDecoration(
      hintText: editor._hint,
      hintStyle: editor._style.copyWith(color: editor._hintColor),
      hintMaxLines: 1,
      isCollapsed: true,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      filled: false,
      hoverColor: Colors.transparent,
      contentPadding: EdgeInsets.zero,
    ),
  );
}

/// The whole overlay, or only the part between [left] and [right] when the
/// table under the field scrolls sideways inside that frame.
class _Sideways extends CustomClipper<Rect> {
  const _Sideways(this.left, this.right);

  final double? left;
  final double? right;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(left ?? 0, 0, right ?? size.width, size.height);

  @override
  bool shouldReclip(_Sideways old) => old.left != left || old.right != right;
}

/// Its child, except where [test] says a press belongs to what is under it.
class _PassThrough extends SingleChildRenderObjectWidget {
  const _PassThrough({required this.test, required super.child});

  final bool Function(Offset global)? test;

  @override
  _RenderPassThrough createRenderObject(BuildContext context) =>
      _RenderPassThrough(test);

  @override
  void updateRenderObject(BuildContext context, _RenderPassThrough render) =>
      render.test = test;
}

class _RenderPassThrough extends RenderProxyBox {
  _RenderPassThrough(this.test);

  bool Function(Offset global)? test;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (test?.call(localToGlobal(position)) ?? false) return false;
    return super.hitTest(result, position: position);
  }
}
