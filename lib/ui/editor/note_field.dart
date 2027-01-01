import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show BoxHeightStyle;

import 'package:cupertino_ui/cupertino_ui.dart'
    show
        CupertinoColors,
        cupertinoDesktopTextSelectionHandleControls,
        cupertinoTextSelectionHandleControls;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/type_ahead.dart';
import 'field_scroll_controller.dart';
import 'highlighting_controller.dart';
import 'note_gestures.dart';
import 'note_lines.dart';
import 'note_sliver.dart';

/// A place in a note: the line at the top of the view and how far down into
/// it the view starts, which stays where it is as the lines above it are
/// measured, as a pixel offset into estimated heights would not.
typedef ScrollSpot = ({int line, double into});

/// The note's text field.
///
/// Its lines are laid out one paragraph each, and only where they show (see
/// [NoteSliver]). The platform's text input holds a window of the note around
/// the selection rather than the whole of it, which is what keeps a key's
/// cost in the platform from growing with the note: about 4 KB, widened to
/// whole lines, moved when the selection nears its edge and never while
/// something is being composed.
class NoteField extends StatefulWidget {
  const NoteField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.scrollController,
    required this.style,
    required this.strut,
    this.readOnly = false,
    this.keyboardLearns = true,
    this.autofocus = false,
    this.revealOnOpen = false,
    this.initialScroll,
    this.onScrolled,
    this.inputFormatters = const [],
    this.undoController,
    this.cursorColor,
    this.cursorWidth = 2,
    this.cursorHeight,
    this.cursorRadius,
    this.mouseCursor = SystemMouseCursors.text,
    this.contextMenuBuilder,
    this.magnifierConfiguration,
    this.columnWidth,
    this.trailingOf,
    this.selectionOf,
    this.selectionClipOf,
    this.handleAt,
    this.caretAt,
    this.adjustSpan,
    this.found,
    this.wash,
    this.keyboardRoom,
    this.onKeyboardRoom,
    this.coveredBelow = 0,
    this.bleed = EdgeInsets.zero,
    this.handleClearance,
    this.onFloatingCursor,
  });

  final HighlightingController controller;
  final FocusNode focusNode;
  final ScrollController scrollController;

  /// The note's base style: what an unstyled run is drawn in.
  final TextStyle style;

  final StrutStyle strut;
  final bool readOnly;

  /// Whether an Android keyboard may learn words from what is typed here,
  /// which a hidden note's text never teaches it.
  final bool keyboardLearns;

  /// Called as the keyboard's trackpad starts, moves or lets go of the
  /// floating caret: someone at work in the note, though its selection
  /// stays put until the caret lands.
  final VoidCallback? onFloatingCursor;
  final bool autofocus;

  /// Whether the field opens to be written in, so that its first frame is
  /// laid out with the caret in view, above the room [keyboardRoom] says the
  /// keyboard on its way will take, rather than at the top of the note for
  /// the focus that follows to move it a frame later.
  final bool revealOnOpen;

  /// Where the note was scrolled to when it was last open: the field opens
  /// there, and leaves the caret off screen if it is, until the person
  /// types or moves it. Null opens it at the caret.
  final ScrollSpot? initialScroll;

  /// Reports where the note is scrolled to, as it moves, to be offered back
  /// as [initialScroll].
  final ValueChanged<ScrollSpot>? onScrolled;

  /// Run over every change the user makes, in order, before it lands.
  final List<TextInputFormatter> inputFormatters;

  final UndoHistoryController? undoController;

  /// The caret's colour: the selection style's, or the theme's, when null.
  final Color? cursorColor;

  final double cursorWidth;

  /// The caret's height: a row of [style] when null.
  final double? cursorHeight;

  /// The rounding of the caret's corners: two pixels on Apple's platforms
  /// when null, as [TextField] has it.
  final Radius? cursorRadius;

  final MouseCursor mouseCursor;

  /// Builds the toolbar that a secondary click, a long press or a double
  /// tap opens: the platform's own, with [NoteFieldState]'s editing items,
  /// when null.
  final Widget Function(BuildContext context, NoteFieldState field)?
  contextMenuBuilder;

  /// The magnifier shown while a finger moves the selection: the
  /// platform's, as [TextField] shows it, when null.
  final TextMagnifierConfiguration? magnifierConfiguration;

  /// How wide the writing runs, when the field is wider: past it is room for
  /// what [trailingOf] shows. The field's width, less room at the end of each
  /// row for the caret, when null.
  final double? columnWidth;

  /// What a line shows past its writing, such as a calculation's result,
  /// built while the line is in view.
  final LineTrailing? Function(int line)? trailingOf;

  /// Rewrites a line's span after the note's own styling. Used to hide a
  /// task's details when they are folded, without changing the note.
  final LineSpan Function(int start, int end, LineSpan span)? adjustSpan;

  /// Where the selection shows on a line its writing doesn't draw: see
  /// [NoteLayout.selectionOf].
  final List<Rect>? Function(int line, TextRange selected)? selectionOf;

  /// The shape [selectionOf]'s rects are cut to: see
  /// [NoteLayout.selectionClipOf].
  final RRect? Function(int line)? selectionClipOf;

  /// Where a selection handle points: see [NoteLayout.handleAt].
  final Offset? Function(int offset, {required bool start})? handleAt;

  /// Where the caret stands where the writing doesn't show: see
  /// [NoteLayout.caretAt].
  final Offset? Function(int offset)? caretAt;

  /// What a find in the note found, filled under the writing.
  final NoteFound? found;

  /// Text an assistant just wrote, washed under the writing.
  final NoteWash? wash;

  /// How much of the field's height a soft keyboard took the last time it
  /// came up in a window [width] wide, if one has. Taking focus with the
  /// keyboard down, the field lays the note out as if that much were gone
  /// already, so a caret low on the page is above the keyboard before it
  /// arrives and nothing scrolls while it slides in.
  final double? Function(double width)? keyboardRoom;

  /// Hears how much of the field's height a keyboard took once it has come
  /// up and held still, to be offered back as [keyboardRoom], or zero when
  /// the room offered was held and no keyboard came.
  final void Function(double width, double room)? onKeyboardRoom;

  /// Room held after the note for something drawn over the bottom of the
  /// field, such as Kapy AI's sheet, so the note's last lines can scroll up
  /// above it.
  final double coveredBelow;

  /// How far over and under the field its lines go on being drawn as they
  /// scroll out of it: under the window's row and the bar at the page's
  /// foot, which they slide beneath, where the page fades them out.
  final EdgeInsets bleed;
  final double? handleClearance;

  @override
  State<NoteField> createState() => NoteFieldState();
}

/// Characters the platform is sent either side of the selection.
const _margin = 2048;

/// How near the window's edge the selection may come before the window moves.
const _edge = _margin ~/ 4;

/// What the platform holds, and where it starts in the note.
typedef _Remote = ({int start, TextEditingValue value});

/// How long the caret is shown, and then hidden, as it blinks.
const _blinkHalfPeriod = Duration(milliseconds: 500);

/// How long the caret blinks on Linux after the last key or move before it
/// stays on, as GTK's own fields do (its gtk-cursor-blink-timeout). Each blink
/// draws the whole window again, which a machine without a graphics card
/// pays for on the processor, so an idle window should draw nothing.
const _linuxBlinkTimeout = Duration(seconds: 10);

bool get _apple => switch (defaultTargetPlatform) {
  TargetPlatform.iOS || TargetPlatform.macOS => true,
  _ => false,
};

bool get _desktop => switch (defaultTargetPlatform) {
  TargetPlatform.linux ||
  TargetPlatform.macOS ||
  TargetPlatform.windows => true,
  _ => false,
};

class NoteFieldState extends State<NoteField>
    with
        TickerProviderStateMixin,
        TextInputClient,
        DeltaTextInputClient,
        WidgetsBindingObserver
    implements TextLayoutMetrics, TypeAheadField {
  /// The note as the field lays it out, kept equal to the controller's text.
  late final NoteLines _lines = NoteLines(_text);
  late String _text = widget.controller.text;

  NoteLayout? _layout;
  LineSpan Function(int start, int end)? _spansIn;

  /// The stretch of the note the platform is sent.
  TextRange _window = TextRange.empty;

  /// What the platform holds, as far as the field knows, and where it starts
  /// in the note; and what it held before the last editing state the field
  /// sent it, which a key typed before that state arrived is made against.
  _Remote? _remote;
  _Remote? _previousRemote;

  TextInputConnection? _connection;
  bool _afterFrameScheduled = false;
  bool _revealScheduled = false;

  /// The field's height, and the window's width, when it last took focus
  /// with the keyboard down: what a keyboard coming up takes its room from.
  ({double width, double height})? _keyboardDown;

  /// The room [NoteField.keyboardRoom] says the keyboard on its way will
  /// take, reserved below the note until it has come up.
  double _keyboardExpected = 0;

  /// Whether a keyboard has started up since the field took focus.
  bool _keyboardCame = false;

  /// How long the keyboard holds still before it counts as up.
  static const _keyboardStillAfter = Duration(milliseconds: 500);

  /// How long a keyboard asked for may stay down before it counts as not
  /// coming, as with one plugged in. Android's can take most of a second to
  /// start, and the editor asks again for five.
  static const _keyboardLateAfter = Duration(seconds: 5);
  Timer? _keyboardStillTimer;

  /// The caret's opacity as it blinks, and what times the blink. The timer
  /// stays set, cancelled, while the caret rests on Linux, so that the next
  /// key or move starts the blink again.
  late final AnimationController _blink = AnimationController(vsync: this)
    ..addListener(_mark);
  Timer? _blinkTimer;

  /// Whether the field's tickers run: the caret stops blinking while they
  /// don't, as on a route that is covered.
  bool _tickersEnabled = true;

  /// How the caret and the selection are drawn, from the theme, once built.
  NoteCaret? _caret;
  late Color _cursorColor;
  late Color _selectionColor;

  /// The pointer gestures over the lines.
  late final NoteGestures _gestures = NoteGestures(this);

  /// Where the last secondary tap went down, which the toolbar it opens
  /// points at.
  Offset? lastSecondaryTapDownPosition;

  /// The selection handles, the toolbar and the magnifier, made by the first
  /// change to the selection after the field gains focus; and what the
  /// handles and the toolbar follow.
  SelectionOverlay? _overlay;
  final _startLink = LayerLink();
  final _endLink = LayerLink();
  final _toolbarLink = LayerLink();

  /// Whether the last change to the selection called for the handles. Each
  /// shows while its end of the selection is in view, and the toolbar while
  /// either is.
  bool _handlesWanted = false;

  @visibleForTesting
  bool get handlesWanted => _handlesWanted;

  final _startHandleShows = ValueNotifier(false);
  final _endHandleShows = ValueNotifier(false);
  final _toolbarShows = ValueNotifier(false);

  /// The selection the toolbar was over when a scroll put it away, until it
  /// comes back over it, and the wait for the note to be still.
  TextSelection? _toolbarLiftedFrom;
  Timer? _toolbarSettleTimer;
  static const _toolbarSettle = Duration(milliseconds: 150);

  /// Whether the clipboard holds anything to paste, for the toolbar.
  final clipboardStatus = ClipboardStatusNotifier();

  /// While a handle is dragged: on Apple's platforms the selection when the
  /// drag began, whose other end stays put; where the handle is, moved a
  /// row at a time; and how far the middle of its row is from the pointer.
  TextSelection? _handleDragStartSelection;
  double _handleDragY = 0;
  double _handleDragToRow = 0;

  /// Whether the change under way moved the selection's base by a drag,
  /// which then shows the base rather than the extent, off Apple's
  /// platforms.
  bool _revealBase = false;

  /// The caret's distance from the left of its line when a run of up and down
  /// moves began, and the selection the last of them left.
  ({double x, TextSelection selection})? _verticalRun;

  HighlightingController get _controller => widget.controller;
  TextEditingValue get _value => _controller.value;

  /// The note's lines and their layout, for the editor around the field.
  NoteLines get lines => _lines;

  NoteLayout get layout => _layout!;

  bool get _hasConnection => _connection?.attached ?? false;

  bool get _composing =>
      _value.composing.isValid && !_value.composing.isCollapsed;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_didChangeValue);
    widget.focusNode.addListener(_didChangeFocus);
    widget.scrollController.addListener(_reportScroll);
    clipboardStatus.addListener(_rebuildOverlay);
    _window = _placeWindow();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final opening = _layout == null;
    if (opening) _inset = View.of(context).viewInsets.bottom;
    _ensureLayout();
    if (opening && widget.revealOnOpen && !widget.readOnly) _openToWrite();
    if (opening && widget.initialScroll != null) _openAtScroll();
    final tickersEnabled = TickerMode.valuesOf(context).enabled;
    if (tickersEnabled != _tickersEnabled) {
      _tickersEnabled = tickersEnabled;
      _startOrStopBlink();
    }
  }

  @override
  void didUpdateWidget(NoteField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_didChangeValue);
      widget.controller.addListener(_didChangeValue);
      _didChangeValue();
    }
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_didChangeFocus);
      widget.focusNode.addListener(_didChangeFocus);
    }
    if (widget.keyboardLearns != oldWidget.keyboardLearns && _hasConnection) {
      _connection!.updateConfig(_configuration);
    }
    if (widget.readOnly && !oldWidget.readOnly) _closeConnection();
    if (!widget.readOnly && oldWidget.readOnly) _didChangeFocus();
    _startOrStopBlink();
    _ensureLayout();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _keyboardStillTimer?.cancel();
    _toolbarSettleTimer?.cancel();
    _controller.removeListener(_didChangeValue);
    widget.focusNode.removeListener(_didChangeFocus);
    widget.scrollController.removeListener(_reportScroll);
    _closeConnection();
    _blinkTimer?.cancel();
    _blink.dispose();
    _floatingSettle.dispose();
    _floatingScroll.dispose();
    _floatingRect.dispose();
    _overlay?.dispose();
    _words?.painter.dispose();
    _words = null;
    clipboardStatus.dispose();
    _startHandleShows.dispose();
    _endHandleShows.dispose();
    _toolbarShows.dispose();
    super.dispose();
  }

  /// A layout for the style, strut and text scale the field has now; a new
  /// one when any of them changes, since every line's paragraph does too.
  void _ensureLayout() {
    final scaler = MediaQuery.textScalerOf(context);
    final current = _layout;
    final caretRoom = 1 + widget.cursorWidth;
    if (current != null &&
        current.style == widget.style &&
        current.strut == widget.strut &&
        current.scaler == scaler &&
        current.caretRoom == caretRoom) {
      return;
    }
    _layout =
        NoteLayout(
            lines: _lines,
            spanOf: (line) =>
                _spansIn!(_lines.startOf(line), _lines.endOf(line)),
            style: widget.style,
            strut: widget.strut,
            scaler: scaler,
            caretRoom: caretRoom,
          )
          ..coveredBelow = _coveredIn
          ..onEndKept = _tellScrolled
          ..onSideScrolled = _scheduleAfterFrame;
    if (_held != null) {
      if (current != null) _layout!.resize(current);
      _layout!.revealOnLayout = _placeHeld;
    }
  }

  /// The words two fingers hold: the row at [offset], how far down it they
  /// are as a part of its height, how far past it in pixels when they are
  /// over no words, and where in the field they are now (KAP-1107).
  ({int offset, double down, double past, double at})? _held;

  /// How far over its top the note was pulled when it was taken hold of.
  double _heldOver = 0;
  bool _lettingGo = false;

  /// Takes hold of the words under [global], a point on the screen. Until
  /// [letWordsGo] they stay under the point [carryWords] gives, whatever
  /// size they become.
  void holdWords(Offset global) {
    _lettingGo = false;
    _held = null;
    _putToolbarAway();
    final scroll = widget.scrollController;
    if (layout.heights == null || !scroll.hasClients) return;
    final at = _heightIn(global);
    final offset = positionAt(global).offset;
    final row = _heldRow(offset);
    final into = at + scroll.offset - row.top;
    final down = row.height <= 0 ? 0.0 : clampDouble(into / row.height, 0, 1);
    _heldOver = math.min(0, scroll.offset);
    _held = (
      offset: offset,
      down: down,
      past: into - down * row.height,
      at: at,
    );
  }

  void carryWords(Offset global) {
    final held = _held;
    final scroll = widget.scrollController;
    if (held == null || scroll is! FieldScrollController) return;
    _held = (
      offset: held.offset,
      down: held.down,
      past: held.past,
      at: _heightIn(global),
    );
    if (layout.heights == null || !scroll.hasClients) return;
    scroll.carryTo(_heldScroll(scroll.position.viewportDimension));
  }

  /// Lets them go once the last size has been laid out, which can still be to
  /// come when a finger lifts in the frame it last moved in.
  void letWordsGo() {
    _lettingGo = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (_lettingGo) _held = null;
      })
      ..ensureVisualUpdate();
    _toolbarBackOnceStill();
  }

  double _heightIn(Offset global) =>
      (context.findRenderObject()! as RenderBox).globalToLocal(global).dy;

  /// The row of writing at [offset], in the note's own height. A line of one
  /// row is held by its whole height, which a picture or a table's row gives
  /// it rather than its writing.
  ({double top, double height}) _heldRow(int offset) {
    final line = _lines.lineAt(offset);
    final height = layout.measure(line);
    final top = layout.heights!.topOf(line);
    final paragraph = layout.paragraphOf(line);
    if (paragraph.computeLineMetrics().length < 2) {
      return (top: top, height: height);
    }
    final position = TextPosition(offset: offset - _lines.startOf(line));
    return (
      top: top + paragraph.getOffsetForCaret(position, Rect.zero).dy,
      height: paragraph.getFullHeightForCaret(position, Rect.zero),
    );
  }

  /// How far the note is scrolled with the held words where the fingers are,
  /// or as near as its ends let it.
  double _heldScroll(double viewport) {
    final held = _held!;
    final row = _heldRow(math.min(held.offset, _text.length));
    final end = layout.heights!.total + _roomBelow(viewport) - viewport;
    return clampDouble(
      row.top + held.down * row.height + held.past - held.at,
      _heldOver,
      math.max(0, end),
    );
  }

  /// Places the held words in the first frame at their new size. The lines
  /// from the top of the view down to them are measured first, as their
  /// tops are guesses until then.
  double? _placeHeld(SliverConstraints constraints) {
    final held = _held;
    final scroll = widget.scrollController;
    if (held == null || !scroll.hasClients) return null;
    // The title too, which the row under it measures once this is laid out.
    layout.measure(0);
    var above = held.at;
    for (
      var line = _lines.lineAt(math.min(held.offset, _text.length)) - 1;
      line >= 0 && above > 0;
      line--
    ) {
      above -= layout.measure(line);
    }
    final to = _heldScroll(constraints.viewportMainAxisExtent);
    _tellScrolled();
    return constraints.scrollOffset + to - scroll.position.pixels;
  }

  /// A wheel turned with Shift, or a sideways swipe's scroll, over a code
  /// block that runs past the column scrolls the block, not the note.
  void _sidewaysSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final delta = event.scrollDelta;
    final by = delta.dx != 0
        ? delta.dx
        : HardwareKeyboard.instance.isShiftPressed
        ? delta.dy
        : 0.0;
    if (by == 0) return;
    final block = layout.sideBlockAt(event.position);
    if (block == null) return;
    GestureBinding.instance.pointerSignalResolver.register(
      event,
      (_) => layout.scrollSideways(block, by),
    );
  }

  /// Tells what follows the scroll offset, once the frame is done, that the
  /// field moved it while laying out.
  void _tellScrolled() {
    final scroll = widget.scrollController;
    if (scroll is FieldScrollController) scroll.tellAfterFrame();
  }

  // The note's text, kept in step with the controller.

  void _didChangeValue() {
    if (widget.focusNode.hasFocus && !_value.selection.isValid) {
      _controller.removeListener(_didChangeValue);
      _controller.selection = TextSelection.collapsed(
        offset: _controller.text.length,
      );
      _controller.addListener(_didChangeValue);
    }
    final text = _controller.text;
    if (!identical(text, _text) && text != _text) {
      var start = 0;
      final shorter = math.min(text.length, _text.length);
      while (start < shorter &&
          text.codeUnitAt(start) == _text.codeUnitAt(start)) {
        start++;
      }
      var end = 0;
      while (end < shorter - start &&
          text.codeUnitAt(text.length - 1 - end) ==
              _text.codeUnitAt(_text.length - 1 - end)) {
        end++;
      }
      final oldEnd = _text.length - end;
      final newEnd = text.length - end;
      final sideScroll = _layout?.sideScrollAfter(start, oldEnd, newEnd);
      final edit = _lines.replace(start, oldEnd, text.substring(start, newEnd));
      if (sideScroll != null) _layout?.edited(edit, sideScroll);
      _shiftWindow(start, oldEnd, newEnd);
    }
    _text = text;
    _reconcileWindow();
    _sendIfChanged();
    _drawFloating();
    _scheduleAfterFrame();
    _startOrStopBlink();
    _rebuildOverlay();
    setState(() {});
  }

  // The window.

  /// A window around the selection and anything being composed.
  TextRange _placeWindow() {
    final selection = _value.selection;
    if (!selection.isValid) return TextRange(start: 0, end: _text.length);
    var from = selection.start;
    var to = selection.end;
    if (_composing) {
      from = math.min(from, _value.composing.start);
      to = math.max(to, _value.composing.end);
    }
    var start = math.max(0, from - _margin);
    var end = math.min(_text.length, to + _margin);
    final lineStart = _lines.startOf(_lines.lineAt(start));
    if (start - lineStart <= _margin) start = lineStart;
    final lineEnd = _lines.endOf(_lines.lineAt(end));
    if (lineEnd - end <= _margin) end = lineEnd;
    if (start > 0 && _isLowSurrogate(_text.codeUnitAt(start))) start--;
    if (end < _text.length && _isLowSurrogate(_text.codeUnitAt(end))) end++;
    return TextRange(start: start, end: end);
  }

  /// Keeps the window, and what the platform holds, over the same text
  /// across an edit that replaced `[start, oldEnd)` with text ending at
  /// [newEnd]. An edit before them moves them and sends nothing.
  void _shiftWindow(int start, int oldEnd, int newEnd) {
    final change = newEnd - oldEnd;
    _Remote? shift(_Remote? remote) =>
        remote != null && start < remote.start && oldEnd <= remote.start
        ? (start: remote.start + change, value: remote.value)
        : remote;
    _remote = shift(_remote);
    _previousRemote = shift(_previousRemote);
    if (start >= _window.start && oldEnd <= _window.end) {
      _window = TextRange(start: _window.start, end: _window.end + change);
    } else if (oldEnd <= _window.start) {
      _window = TextRange(
        start: _window.start + change,
        end: _window.end + change,
      );
    } else if (start < _window.end) {
      _window = _placeWindow();
    }
  }

  /// Moves the window once the selection comes near its edge or leaves it,
  /// but never while composing: a composition grows the window instead.
  void _reconcileWindow() {
    final selection = _value.selection;
    if (_composing || !selection.isValid) return;
    final length = _text.length;
    final keep =
        selection.start >= _window.start &&
        selection.end <= _window.end &&
        (selection.start - _window.start >= _edge || _window.start == 0) &&
        (_window.end - selection.end >= _edge || _window.end == length) &&
        _window.end - _window.start <=
            6 * _margin + selection.end - selection.start;
    if (!keep) _window = _placeWindow();
  }

  TextEditingValue get _windowValue {
    final start = _window.start;
    final selection = _value.selection;
    final composing = _value.composing;
    return TextEditingValue(
      text: _text.substring(start, _window.end),
      selection: selection.isValid
          ? selection.copyWith(
              baseOffset: selection.baseOffset - start,
              extentOffset: selection.extentOffset - start,
            )
          : selection,
      composing: _composing
          ? TextRange(
              start: composing.start - start,
              end: composing.end - start,
            )
          : TextRange.empty,
    );
  }

  /// Sends the platform the window, if it holds anything else. Never while
  /// no connection is attached: the macOS plugin has no model to put it in.
  void _sendIfChanged() {
    final connection = _connection;
    if (connection == null || !connection.attached) return;
    final value = _windowValue;
    final remote = _remote;
    if (remote != null &&
        remote.start == _window.start &&
        remote.value == value) {
      return;
    }
    _previousRemote = remote;
    _remote = (start: _window.start, value: value);
    connection.setEditingState(value);
  }

  // TextInputClient.

  @override
  TextEditingValue get currentTextEditingValue => _windowValue;

  @override
  AutofillScope? get currentAutofillScope => null;

  @override
  void updateEditingValueWithDeltas(List<TextEditingDelta> deltas) {
    if (deltas.isEmpty || widget.readOnly) return;
    final oldText = deltas.first.oldText;
    final remote = _remote;
    final previous = _previousRemote;
    final fromRemote = remote != null && oldText == remote.value.text;
    final _Remote base;
    if (fromRemote) {
      base = remote;
    } else if (previous != null &&
        oldText == previous.value.text &&
        _holds(previous)) {
      base = previous;
    } else {
      _resync();
      return;
    }
    var platform = base.value;
    for (final delta in deltas) {
      platform = delta.apply(platform);
    }
    _applyRemote(base, platform, fromRemote: fromRemote);
  }

  /// Whether the note still holds, where [remote] was taken, the text the
  /// platform was sent.
  bool _holds(_Remote remote) {
    final end = remote.start + remote.value.text.length;
    return end <= _text.length &&
        _text.substring(remote.start, end) == remote.value.text;
  }

  /// Drops an edit made to text the note no longer holds, and sends the
  /// platform the window again.
  void _resync() {
    _remote = null;
    _sendIfChanged();
  }

  /// Puts [platform], the platform's edit of what [base] sent it, into the
  /// note in place of the text [base] covers.
  void _applyRemote(
    _Remote base,
    TextEditingValue platform, {
    required bool fromRemote,
  }) {
    final start = base.start;
    final end = start + base.value.text.length;
    TextSelection shift(TextSelection selection) => selection.isValid
        ? selection.copyWith(
            baseOffset: selection.baseOffset + start,
            extentOffset: selection.extentOffset + start,
          )
        : _value.selection;
    final composing = platform.composing;
    final value = TextEditingValue(
      text: _text.replaceRange(start, end, platform.text),
      selection: shift(platform.selection),
      composing: composing.isValid && !composing.isCollapsed
          ? TextRange(
              start: composing.start + start,
              end: composing.end + start,
            )
          : TextRange.empty,
    );
    if (fromRemote) _remote = (start: start, value: platform);
    _formatAndSetValue(value, SelectionChangedCause.keyboard);
  }

  @override
  void updateEditingValue(TextEditingValue value) {
    if (widget.readOnly) return;
    final remote = _remote ?? (start: _window.start, value: _windowValue);
    final previous = _previousRemote;
    final holdsPrevious = previous != null && _holds(previous);
    if (_holds(remote)) {
      // Without the text it was made from, a whole value fits either window
      // the platform was sent, when the window has moved and both are still
      // in the note. Send the current one again rather than guess. Over the
      // same start, as after a formatter's edit, the current one is it.
      if (holdsPrevious && previous.start != remote.start) {
        _resync();
      } else {
        _applyRemote(remote, value, fromRemote: true);
      }
    } else if (holdsPrevious) {
      _applyRemote(previous, value, fromRemote: false);
    } else {
      _resync();
    }
  }

  @override
  void performAction(TextInputAction action) {}

  @override
  void performPrivateCommand(String action, Map<String, dynamic> data) {}

  @override
  void updateFloatingCursor(RawFloatingCursorPoint point) {
    widget.onFloatingCursor?.call();
    switch (point.state) {
      case FloatingCursorDragState.Start:
        _startFloating(point);
      case FloatingCursorDragState.Update:
        _moveFloating(point.offset);
      case FloatingCursorDragState.End:
        _endFloating();
    }
  }

  @override
  void showAutocorrectionPromptRect(int start, int end) {}

  @override
  void insertTextPlaceholder(Size size) {}

  @override
  void removeTextPlaceholder() {}

  @override
  void performSelector(String selectorName) {
    final intent = intentForMacOSSelector(selectorName);
    final context = primaryFocus?.context;
    if (intent != null && context != null) Actions.invoke(context, intent);
  }

  @override
  void connectionClosed() {
    _connection?.connectionClosedReceived();
    _connection = null;
    _remote = null;
    _previousRemote = null;
    _dropFloating();
    widget.focusNode.unfocus();
  }

  // The floating cursor: iOS's keyboard trackpad, the space bar held or two
  // fingers on an iPad's keyboard, moves a caret over the note that lands
  // where it is let go, as [EditableText]'s does.

  /// How far past the text shown the floating caret may go, and how much
  /// bigger than the caret it is drawn while it moves, as [RenderEditable]
  /// has them.
  static const _floatingMargin = EdgeInsets.fromLTRB(4, 4, 4, 5);
  static const _floatingGrowth = EdgeInsets.symmetric(
    horizontal: 0.5,
    vertical: 1,
  );

  /// The caret left at the place under the floating caret is drawn in
  /// [_ghostColor], unless they are closer than this, squared.
  static const _ghostApart = 15.0 * 15.0;
  late Color _ghostColor;

  /// Where the move began on the keyboard, and the caret's height.
  ({Offset from, Offset centre, double height})? _floatingStart;

  /// Where the floating caret's top left is in the field, kept on the text
  /// shown; the finger's last point, past the edges as well, and how far
  /// the two have come apart at an edge. A move back from past an edge
  /// moves the caret at once, as [RenderEditable]'s does.
  Offset _floatingAt = Offset.zero;
  Offset? _floatingRaw;
  Offset _floatingShift = Offset.zero;

  /// How far past the top (less than 0) or the bottom of the text shown the
  /// finger has pushed the floating caret, which scrolls the note that way.
  double _floatingPush = 0;

  /// The place under the floating caret, where the caret lands; null while
  /// there is no floating caret.
  TextPosition? _floatingPosition;
  bool _ghostShows = false;
  final _floatingRect = ValueNotifier<Rect?>(null);

  /// The floating caret going to its place once let go.
  late final AnimationController _floatingSettle = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 125),
  )..addListener(_settleFloating);
  Offset _settleFrom = Offset.zero;
  Offset _settleTo = Offset.zero;

  late final Ticker _floatingScroll = createTicker(_scrollFloating);
  Duration _floatingScrolledAt = Duration.zero;

  /// Whether the keyboard's trackpad is moving a floating caret.
  bool get floating => _floatingStart != null;

  @visibleForTesting
  Rect? get floatingCaret => _floatingRect.value;

  void _startFloating(RawFloatingCursorPoint point) {
    if (_floatingSettle.isAnimating) {
      _floatingSettle.stop();
      _landFloating();
    }
    final selection = _value.selection;
    if (!selection.isValid || widget.readOnly) return;
    bringIntoView(selection.base);
    final caret = caretRectAt(selection.base);
    if (caret == null || box == null) return;
    _stopBlink();
    _floatingStart = (
      from: point.offset ?? Offset.zero,
      centre: caret.center,
      height: caret.height,
    );
    _floatingRaw = null;
    _floatingShift = Offset.zero;
    _floatingPush = 0;
    _floatingAt = caret.center - Offset(0, caret.height / 2);
    _floatingPosition = selection.base;
    _pointFloating();
  }

  void _moveFloating(Offset? offset) {
    final start = _floatingStart;
    final bounds = _floatingBounds();
    if (start == null || offset == null || bounds == null) return;
    if (_floatingSettle.isAnimating) return;
    final raw =
        start.centre + offset - start.from - Offset(0, start.height / 2);
    final last = _floatingRaw ?? raw;
    _floatingRaw = raw;
    var at = raw - _floatingShift;
    double back(double at, double low, double high, double by) =>
        (at < low && by > 0) || (at > high && by < 0)
        ? at - clampDouble(at, low, high)
        : 0;
    _floatingShift += Offset(
      back(at.dx, bounds.left, bounds.right, raw.dx - last.dx),
      back(at.dy, bounds.top, bounds.bottom, raw.dy - last.dy),
    );
    at = raw - _floatingShift;
    _floatingPush = at.dy < bounds.top
        ? at.dy - bounds.top
        : at.dy > bounds.bottom
        ? at.dy - bounds.bottom
        : 0;
    _floatingAt = at;
    _pointFloating();
    if (_floatingPush != 0 && !_floatingScroll.isActive) {
      _floatingScrolledAt = Duration.zero;
      _floatingScroll.start();
    }
  }

  /// Where the floating caret may go: across the column, and down the text
  /// in view, above a keyboard or sheet on their way over it.
  Rect? _floatingBounds() {
    final start = _floatingStart;
    final box = this.box;
    final width = _layout?.width;
    final top = lineTop(0);
    final end = lineTop(_lines.length);
    if (start == null ||
        box == null ||
        width == null ||
        top == null ||
        end == null) {
      return null;
    }
    final height = box.size.height;
    final first = math.max(top, 0.0);
    final last = math.min(height - _coveredIn(height), end) - start.height;
    return Rect.fromLTRB(
      -_floatingMargin.left,
      first - _floatingMargin.top,
      width + _floatingMargin.right,
      math.max(first, last) + _floatingMargin.bottom,
    );
  }

  /// Keeps the floating caret on the text in view, and finds the place under
  /// it.
  void _pointFloating() {
    final start = _floatingStart;
    final bounds = _floatingBounds();
    final box = this.box;
    if (start == null || bounds == null || box == null) return;
    _floatingAt = Offset(
      clampDouble(_floatingAt.dx, bounds.left, bounds.right),
      clampDouble(_floatingAt.dy, bounds.top, bounds.bottom),
    );
    _floatingPosition = positionAt(
      box.localToGlobal(_floatingAt + Offset(0, start.height / 2)),
    );
    _drawFloating();
  }

  void _drawFloating() {
    final start = _floatingStart;
    final position = _floatingPosition;
    final caret = _caret;
    if (start == null || position == null || caret == null) return;
    final settling = _floatingSettle.isAnimating;
    final rect = (_floatingGrowth * (1 - _floatingSettle.value)).inflateRect(
      Rect.fromLTWH(_floatingAt.dx, _floatingAt.dy, caret.width, start.height),
    );
    final ghost = caretRectAt(position);
    _floatingRect.value = _value.selection.isCollapsed ? rect : null;
    _ghostShows =
        !settling &&
        ghost != null &&
        (ghost.center - rect.center).distanceSquared >= _ghostApart;
    _mark();
  }

  /// Scrolls the note while the floating caret is pushed past the top or
  /// bottom of the text in view, faster the further it is pushed, with the
  /// caret held at the edge over the text going by.
  void _scrollFloating(Duration elapsed) {
    final start = _floatingStart;
    final scroll = widget.scrollController;
    final top = lineTop(0);
    final end = lineTop(_lines.length);
    final box = this.box;
    final seconds = (elapsed - _floatingScrolledAt).inMicroseconds / 1e6;
    _floatingScrolledAt = elapsed;
    if (start == null ||
        _floatingPush == 0 ||
        !scroll.hasClients ||
        top == null ||
        end == null ||
        box == null) {
      _floatingScroll.stop();
      return;
    }
    final height = box.size.height;
    final room = _floatingPush < 0
        ? math.min(0.0, top)
        : math.max(0.0, end - (height - _coveredIn(height)));
    if (room == 0) return;
    final speed = clampDouble(
      _floatingPush.abs() * 8,
      start.height * 4,
      start.height * 40,
    );
    final by = _floatingPush < 0
        ? math.max(room, -speed * seconds)
        : math.min(room, speed * seconds);
    final position = scroll.position;
    scroll.jumpTo(
      clampDouble(
        position.pixels + by,
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
    _pointFloating();
  }

  void _endFloating() {
    final start = _floatingStart;
    final position = _floatingPosition;
    _floatingScroll.stop();
    _floatingPush = 0;
    if (start == null || position == null) return _dropFloating();
    final caret = caretRectAt(position);
    if (caret == null) return _landFloating();
    _settleFrom = _floatingAt;
    _settleTo = caret.centerLeft - Offset(0, start.height / 2);
    _floatingSettle
      ..value = 0
      ..animateTo(1, curve: Curves.decelerate);
  }

  void _settleFloating() {
    if (_floatingSettle.isCompleted) return _landFloating();
    _floatingAt = Offset.lerp(_settleFrom, _settleTo, _floatingSettle.value)!;
    _drawFloating();
  }

  /// Puts the caret where the floating caret was let go, unless the
  /// keyboard selected meanwhile, as an iPad's two fingers do.
  void _landFloating() {
    final position = _floatingPosition;
    _dropFloating();
    if (position == null || !_value.selection.isCollapsed) return;
    _setSelection(
      TextSelection.collapsed(
        offset: math.min(position.offset, _text.length),
        affinity: position.affinity,
      ),
      SelectionChangedCause.forcePress,
    );
  }

  void _dropFloating() {
    if (_floatingStart == null && _floatingPosition == null) return;
    _floatingScroll.stop();
    _floatingSettle.stop();
    _floatingStart = null;
    _floatingPosition = null;
    _floatingRaw = null;
    _floatingPush = 0;
    _ghostShows = false;
    _floatingRect.value = null;
    _mark();
    _startOrStopBlink();
  }

  // Focus and the connection.

  /// Gaining focus puts the caret at the end if there is no selection, as
  /// [EditableText] does, and shows it.
  void _didChangeFocus() {
    final focused = widget.focusNode.hasFocus;
    if (focused && !_value.selection.isValid) {
      _controller.selection = TextSelection.collapsed(offset: _text.length);
    }
    if (focused && !widget.readOnly) {
      _expectKeyboard();
      _openConnection();
      if (!_focusInPlace) _scheduleReveal();
    } else {
      _keyboardStillTimer?.cancel();
      _keyboardDown = null;
      _keyboardExpected = 0;
      _closeConnection();
      _dropFloating();
    }
    if (!focused) {
      _overlay?.dispose();
      _overlay = null;
      _toolbarLiftedFrom = null;
    }
    _startOrStopBlink();
    setState(() {});
  }

  /// Set while focus comes back by [focusInPlace].
  bool _focusInPlace = false;

  /// Takes focus without scrolling to the caret, for when focus comes back
  /// from something drawn over the note, such as a table's cell, and the
  /// note should stay just where it is on screen.
  void focusInPlace() {
    if (widget.focusNode.hasFocus) return;
    _focusInPlace = true;
    widget.focusNode.requestFocus();
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _focusInPlace = false;
    });
  }

  void _openConnection() {
    if (_hasConnection) return;
    final connection = TextInput.attach(this, _configuration);
    _connection = connection;
    _remote = null;
    _previousRemote = null;
    _window = _placeWindow();
    connection.updateStyle(
      TextInputStyle(
        fontFamily: widget.style.fontFamily,
        fontSize: widget.style.fontSize,
        fontWeight: widget.style.fontWeight,
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.start,
      ),
    );
    _sendIfChanged();
    connection.show();
    _scheduleAfterFrame();
  }

  /// Never corrects what is typed. Android's keyboard suggests words as it
  /// does in other apps, which is also what gives it glide typing and its
  /// word-by-word swipe from delete: without them Flutter asks for a
  /// password's keyboard, whose swipe from delete takes a thousand
  /// characters at once.
  TextInputConfiguration get _configuration => TextInputConfiguration(
    viewId: View.of(context).viewId,
    inputType: TextInputType.multiline,
    inputAction: TextInputAction.newline,
    keyboardAppearance: Theme.of(context).brightness,
    autocorrect: false,
    enableSuggestions: defaultTargetPlatform == TargetPlatform.android,
    enableIMEPersonalizedLearning: widget.keyboardLearns,
    smartDashesType: SmartDashesType.disabled,
    smartQuotesType: SmartQuotesType.disabled,
    enableDeltaModel: true,
  );

  void _closeConnection() {
    _connection?.close();
    _connection = null;
    _remote = null;
    _previousRemote = null;
  }

  /// After every frame while connected, or while the selection overlay is
  /// up, brings what follows the lines up to date. Scrolling moves the lines
  /// too.
  void _scheduleAfterFrame() {
    if (_afterFrameScheduled || (!_hasConnection && _overlay == null)) return;
    _afterFrameScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _afterFrameScheduled = false;
      if (!mounted) return;
      _scheduleAfterFrame();
      final box = context.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      _sendGeometry(box);
      _updateOverlay(box);
    });
  }

  /// Tells the platform where the field is and where the selection's start
  /// and the composing range are drawn, which is where an input method puts
  /// its candidates. The connection passes on only what changed.
  void _sendGeometry(RenderBox box) {
    final connection = _connection;
    if (connection == null || !connection.attached) return;
    connection.setEditableSizeAndTransform(box.size, box.getTransformTo(null));
    final selection = _value.selection;
    if (!selection.isValid) return;
    final caret = caretRectAt(TextPosition(offset: selection.start));
    if (caret == null) return;
    connection.setCaretRect(caret);
    connection.setComposingRect(_composingRect() ?? caret);
    _sendSelectionRects(connection, box);
  }

  /// What the selection rects were last made from.
  Object? _selectionRectsKey;

  /// Tells iOS where each character of the window that shows is drawn, as
  /// [EditableText] does: its keyboard's trackpad measures the floating
  /// caret's moves from the caret's place among them, and an iPad's
  /// two-finger selection picks characters by them. Not while the note
  /// scrolls, nor while the floating caret moves, whose moves go on being
  /// measured from where the caret was.
  void _sendSelectionRects(TextInputConnection connection, RenderBox box) {
    final heights = _layout?.heights;
    final scroll = widget.scrollController;
    if (defaultTargetPlatform != TargetPlatform.iOS ||
        _floatingStart != null ||
        heights == null ||
        !scroll.hasClients ||
        scroll.position.isScrollingNotifier.value) {
      return;
    }
    final key = (
      _text,
      _window,
      _value.selection,
      scroll.offset,
      box.size,
      _layout,
      heights.total,
    );
    if (key == _selectionRectsKey) return;
    _selectionRectsKey = key;
    final window = _window;
    final first = math.max(
      heights.lineAt(scroll.offset),
      _lines.lineAt(window.start),
    );
    final last = math.min(
      heights.lineAt(scroll.offset + box.size.height),
      _lines.lineAt(window.end),
    );
    final rects = <SelectionRect>[];
    void add(int offset, Rect bounds, TextDirection direction) {
      if (offset < window.start || offset >= window.end) return;
      rects.add(
        SelectionRect(
          position: offset - window.start,
          bounds: bounds,
          direction: direction,
        ),
      );
    }

    for (var line = first; line <= last; line++) {
      final top = lineTop(line);
      if (top == null) break;
      layout.measure(line);
      final paragraph = layout.paragraphOf(line);
      final start = _lines.startOf(line);
      final text = _lines[line];
      var at = 0;
      for (final character in text.characters) {
        final end = at + character.length;
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: at, extentOffset: end),
        );
        if (boxes.isNotEmpty) {
          final box = boxes.first;
          add(start + at, box.toRect().translate(0, top), box.direction);
        }
        at = end;
      }
      // The line break, at the end of the line's last row.
      if (caretRectAt(TextPosition(offset: start + text.length))
          case final caret?) {
        add(start + text.length, caret, TextDirection.ltr);
      }
    }
    connection.setSelectionRects(rects);
  }

  // Changes the field makes itself.

  /// Takes [value] as if the user had made it, through the input formatters.
  /// One that changes nothing still focuses the field, as a click where the
  /// caret already is does.
  void userUpdateTextEditingValue(
    TextEditingValue value,
    SelectionChangedCause? cause,
  ) {
    if (value != _value) return _formatAndSetValue(value, cause);
    if (!widget.focusNode.hasFocus) widget.focusNode.requestFocus();
  }

  @override
  void takeTyping(String text) {
    if (widget.readOnly) return;
    userUpdateTextEditingValue(
      typedInto(_value, text),
      SelectionChangedCause.keyboard,
    );
  }

  /// Whether an undo or redo is putting a value back right now, which no
  /// input formatter may take for typing.
  bool get restoring => _restoring;
  bool _restoring = false;

  /// Takes the value an undo or redo restores, exactly, as [UndoHistory]
  /// requires, then moves the caret to the text the step changed before the
  /// frame reveals it.
  void _undoOrRedo(TextEditingValue value) {
    final caret = _caretAfterStep(_value, value);
    _restoring = true;
    try {
      userUpdateTextEditingValue(value, SelectionChangedCause.keyboard);
    } finally {
      _restoring = false;
    }
    if (caret == value.selection) return;
    scheduleMicrotask(() {
      if (!mounted || _value.text != value.text) return;
      userUpdateTextEditingValue(
        _value.copyWith(selection: caret),
        SelectionChangedCause.keyboard,
      );
    });
  }

  void _formatAndSetValue(
    TextEditingValue value,
    SelectionChangedCause? cause,
  ) {
    final old = _value;
    final committed = !old.composing.isCollapsed && value.composing.isCollapsed;
    if (old.text != value.text || committed) {
      value = widget.inputFormatters.fold(
        value,
        (value, formatter) => formatter.formatEditUpdate(old, value),
      );
    }
    final moved = old.selection != value.selection;
    if (cause == SelectionChangedCause.keyboard && old.text != value.text) {
      hideToolbar(false);
    }
    _controller.value = value;
    if (moved ||
        cause == SelectionChangedCause.keyboard ||
        cause == SelectionChangedCause.longPress) {
      if (_verticalRun?.selection != value.selection) _verticalRun = null;
      _holdScroll = false;
      _revealBase =
          cause == SelectionChangedCause.drag &&
          !_apple &&
          old.selection.baseOffset != value.selection.baseOffset;
      _scheduleReveal();
      _selectionChanged(cause);
    }
    // Solid while the user types or moves it.
    if (_caretShows && _blinkTimer != null) {
      _stopBlink();
      _startBlink();
    }
  }

  // The caret and the selection.

  bool get _caretShows =>
      widget.focusNode.hasFocus &&
      !widget.readOnly &&
      _value.selection.isValid &&
      _value.selection.isCollapsed;

  /// What a change to the selection does besides moving it, as
  /// [EditableText] and [TextField] have it: anything but a key focuses the
  /// field, and the overlay follows, with the handles if the gesture that
  /// made the change calls for them.
  void _selectionChanged(SelectionChangedCause? cause) {
    if (cause != SelectionChangedCause.keyboard) requestKeyboard();
    _handlesWanted =
        _gestures.showsHandles &&
        cause != SelectionChangedCause.keyboard &&
        !(widget.readOnly && _value.selection.isCollapsed) &&
        (cause == SelectionChangedCause.longPress || _text.isNotEmpty);
    _ensureOverlay().showHandles();
    if (cause == SelectionChangedCause.drag && _desktop) hideToolbar();
  }

  /// Tells the lines what to draw besides their text, once built.
  void _mark() {
    final caret = _caret;
    if (caret == null) return;
    final ghost = _floatingPosition;
    layout.marks = (
      selection: ghost != null && _value.selection.isCollapsed
          ? TextSelection.fromPosition(ghost)
          : _value.selection,
      selectionColor: widget.focusNode.hasFocus ? _selectionColor : null,
      caretColor: ghost != null
          ? (_ghostShows ? _ghostColor : null)
          : _caretShows && _blink.value > 0
          ? _cursorColor.withValues(
              alpha: math.min(_cursorColor.a, _blink.value),
            )
          : null,
      caret: caret,
      handles: _overlay == null ? null : (start: _startLink, end: _endLink),
      found: widget.found,
      wash: widget.wash,
    );
  }

  /// Blinks the caret while it shows, as [EditableText] does: on and off
  /// each half second, or on iOS fading as UIKit's does.
  void _startOrStopBlink() {
    if (!_caretShows || !_tickersEnabled || _floatingPosition != null) {
      _stopBlink();
    } else if (_blinkTimer == null) {
      _startBlink();
    }
  }

  void _startBlink() {
    _blinkTimer?.cancel();
    _blink.value = 1;
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      _blink.animateWith(_CaretBlink()).whenComplete(_blinkTick);
    } else {
      _blinkTimer = Timer.periodic(_blinkHalfPeriod, (timer) {
        _blinkTick();
        if (defaultTargetPlatform == TargetPlatform.linux &&
            _blinkHalfPeriod * timer.tick >= _linuxBlinkTimeout) {
          timer.cancel();
          _blink.value = 1;
        }
      });
    }
  }

  void _blinkTick() {
    if (defaultTargetPlatform != TargetPlatform.iOS) {
      _blink.value = _blink.value == 0 ? 1 : 0;
      return;
    }
    // A moment later, so that settling a test's frames doesn't wait on it.
    _blinkTimer?.cancel();
    _blinkTimer = Timer(
      Duration.zero,
      () => _blink.animateWith(_CaretBlink()).whenComplete(_blinkTick),
    );
  }

  void _stopBlink() {
    _blink.value = 0;
    _blinkTimer?.cancel();
    _blinkTimer = null;
  }

  // Pointer gestures, and the selection they make, as [RenderEditable] makes
  // it for [TextSelectionGestureDetectorBuilder] (see [NoteGestures]).

  /// The note position under [global], a point on the screen: in the line at
  /// that height, or in the first line above the note. Below the note is its
  /// end, wherever across the page: a click under the writing means after it,
  /// not the column it happened to land in.
  TextPosition positionAt(Offset global) {
    final local = (context.findRenderObject()! as RenderBox).globalToLocal(
      global,
    );
    final heights = layout.heights!;
    final scroll = widget.scrollController;
    final y = local.dy + (scroll.hasClients ? scroll.offset : 0.0);
    if (y >= heights.total) return TextPosition(offset: _text.length);
    final line = heights.lineAt(y);
    final found = layout
        .paragraphOf(line)
        .getPositionForOffset(Offset(local.dx, y - heights.topOf(line)));
    return TextPosition(
      offset:
          _lines.startOf(line) + math.min(found.offset, _lines[line].length),
      affinity: found.affinity,
    );
  }

  /// The field as assistive tools see it: a text field holding the window
  /// the platform's input has, not the note, so that what VoiceOver and
  /// dictation tools read and write is what typing goes through. Offsets
  /// they hand back are the window's. An untitled note's veiled "New Note"
  /// reads as the name drawn over it, as it shows (KAP-894).
  Widget _semantics(Widget child) {
    final window = _windowValue;
    final start = _window.start;
    final end = _window.end;
    final veil = _controller.veiledTitle;
    final from = (veil?.range.start ?? -1) - start;
    final to = (veil?.range.end ?? -1) - start;
    final veiled = veil != null && from >= 0 && to <= window.text.length;
    final name = veiled ? veil.name : '';
    final shift = veiled ? name.length - (to - from) : 0;
    final shown = veiled
        ? window.text.replaceRange(from, to, name)
        : window.text;
    int toShown(int offset) =>
        !veiled || offset <= from ? offset : math.max(offset + shift, from);
    int fromShown(int offset) =>
        !veiled || offset <= from ? offset : offset - shift;
    final selection = _value.selection;
    final focused = widget.focusNode.hasFocus;
    final selected = selection.isValid && !selection.isCollapsed;
    final writable = !widget.readOnly;
    final moves = focused && selection.isValid;
    final direction = Directionality.maybeOf(context);
    void move(Intent intent) =>
        Actions.invoke(widget.focusNode.context!, intent);
    int inNote(int offset) => (start + offset).clamp(0, _text.length);
    return _FieldSemantics(
      describe: (config) {
        config
          ..isTextField = true
          ..isMultiline = true
          ..isReadOnly = widget.readOnly
          ..isFocused = focused
          ..value = shown
          ..textDirection = direction
          ..onTap = requestKeyboard
          ..onSetSelection = (selection) => _setSelection(
            TextSelection(
              baseOffset: inNote(fromShown(selection.baseOffset)),
              extentOffset: inNote(fromShown(selection.extentOffset)),
            ),
            SelectionChangedCause.keyboard,
          );
        if (window.selection case final selection when selection.isValid) {
          config.textSelection = selection.copyWith(
            baseOffset: toShown(selection.baseOffset),
            extentOffset: toShown(selection.extentOffset),
          );
        }
        if (writable) {
          config.onSetText = (shownText) {
            final named = veiled
                ? shown.substring(0, from + name.length)
                : null;
            final text =
                named != null &&
                    (shownText == named || shownText.startsWith('$named\n'))
                ? shownText.replaceRange(
                    from,
                    from + name.length,
                    window.text.substring(from, to),
                  )
                : shownText;
            if (end > _text.length ||
                _text.substring(start, end) != window.text) {
              return;
            }
            userUpdateTextEditingValue(
              TextEditingValue(
                text: _text.replaceRange(start, end, text),
                selection: TextSelection.collapsed(offset: start + text.length),
              ),
              SelectionChangedCause.keyboard,
            );
          };
          config.onPaste = () =>
              unawaited(pasteText(SelectionChangedCause.keyboard));
        }
        if (selected) {
          config.onCopy = () => copySelection(SelectionChangedCause.keyboard);
          if (writable) {
            config.onCut = () => cutSelection(SelectionChangedCause.keyboard);
          }
        }
        if (!moves) return;
        void Function(bool extend) by(Intent Function(bool extend) intent) =>
            (extend) => move(intent(extend));
        config.onMoveCursorForwardByCharacter = by(
          (extend) => ExtendSelectionByCharacterIntent(
            forward: true,
            collapseSelection: !extend,
          ),
        );
        config.onMoveCursorBackwardByCharacter = by(
          (extend) => ExtendSelectionByCharacterIntent(
            forward: false,
            collapseSelection: !extend,
          ),
        );
        config.onMoveCursorForwardByWord = by(
          (extend) => ExtendSelectionToNextWordBoundaryIntent(
            forward: true,
            collapseSelection: !extend,
          ),
        );
        config.onMoveCursorBackwardByWord = by(
          (extend) => ExtendSelectionToNextWordBoundaryIntent(
            forward: false,
            collapseSelection: !extend,
          ),
        );
      },
      child: child,
    );
  }

  void _setSelection(TextSelection selection, SelectionChangedCause cause) =>
      userUpdateTextEditingValue(_value.copyWith(selection: selection), cause);

  /// Puts the caret at [from], or selects from there to [to].
  void selectPositionAt({
    required Offset from,
    Offset? to,
    required SelectionChangedCause cause,
  }) {
    final base = positionAt(from);
    final extent = to == null ? base : positionAt(to);
    _setSelection(
      TextSelection(
        baseOffset: base.offset,
        extentOffset: extent.offset,
        affinity: base.affinity,
      ),
      cause,
    );
  }

  /// Selects the word at [from], or the words from there to [to].
  void selectWordsInRange({
    required Offset from,
    Offset? to,
    required SelectionChangedCause cause,
  }) {
    final fromPosition = positionAt(from);
    final fromWord = _wordAt(fromPosition);
    final toPosition = to == null ? fromPosition : positionAt(to);
    final toWord = toPosition == fromPosition ? fromWord : _wordAt(toPosition);
    final forward = fromWord.start < toWord.end;
    _setSelection(
      TextSelection(
        baseOffset: forward ? fromWord.base.offset : fromWord.extent.offset,
        extentOffset: forward ? toWord.extent.offset : toWord.base.offset,
        affinity: fromWord.affinity,
      ),
      cause,
    );
  }

  /// Puts the caret at whichever end of the word at [at] is nearer.
  void selectWordEdge(Offset at, SelectionChangedCause cause) {
    final position = positionAt(at);
    final word = getWordBoundary(position);
    _setSelection(
      position.offset <= word.start
          ? TextSelection.collapsed(offset: word.start)
          : TextSelection.collapsed(
              offset: word.end,
              affinity: TextAffinity.upstream,
            ),
      cause,
    );
  }

  /// The word a long press or a double tap at [position] selects, as
  /// [RenderEditable.getWordAtOffset] finds it. On whitespace, iOS takes the
  /// word before it, or else the one after, along with the whitespace, and a
  /// read-only field on Android the word before it.
  TextSelection _wordAt(TextPosition position) {
    if (position.offset >= _text.length) {
      return TextSelection.fromPosition(
        TextPosition(offset: _text.length, affinity: TextAffinity.upstream),
      );
    }
    final word = getWordBoundary(position);
    final at = position.affinity == TextAffinity.upstream
        ? position.offset - 1
        : position.offset;
    final iOS = defaultTargetPlatform == TargetPlatform.iOS;
    final readOnlyAndroid =
        defaultTargetPlatform == TargetPlatform.android && widget.readOnly;
    if (at <= 0 ||
        !TextLayoutMetrics.isWhitespace(_text.codeUnitAt(at)) ||
        !(iOS || readOnlyAndroid)) {
      return TextSelection(baseOffset: word.start, extentOffset: word.end);
    }
    final previous = _previousWord(word.start);
    if (previous != null) {
      return TextSelection(
        baseOffset: previous.start,
        extentOffset: position.offset,
      );
    }
    if (readOnlyAndroid) {
      return TextSelection(
        baseOffset: position.offset,
        extentOffset: position.offset + 1,
      );
    }
    final next = _nextWord(word.start);
    return next == null
        ? TextSelection.collapsed(offset: position.offset)
        : TextSelection(baseOffset: position.offset, extentOffset: next.end);
  }

  /// The nearest word that isn't only whitespace, at [offset] or before it.
  TextRange? _previousWord(int offset) {
    var at = offset;
    while (at >= 0) {
      final range = getWordBoundary(TextPosition(offset: at));
      if (!range.isValid || range.isCollapsed) return null;
      if (!_onlyWhitespace(range)) return range;
      at = range.start - 1;
    }
    return null;
  }

  /// The nearest word that isn't only whitespace, at [offset] or after it.
  TextRange? _nextWord(int offset) {
    var at = offset;
    while (true) {
      final range = getWordBoundary(TextPosition(offset: at));
      if (!range.isValid || range.isCollapsed || range.end <= at) return null;
      if (!_onlyWhitespace(range)) return range;
      at = range.end;
    }
  }

  bool _onlyWhitespace(TextRange range) {
    for (var i = range.start; i < range.end; i++) {
      if (!TextLayoutMetrics.isWhitespace(_text.codeUnitAt(i))) return false;
    }
    return true;
  }

  /// A finger's tap the note has already answered, such as a box it ticked:
  /// the field's own tap, which lands later in the same pointer event, then
  /// moves no caret and raises no keyboard.
  void passOverTap() {
    _tapPassedOver = true;
    scheduleMicrotask(() => _tapPassedOver = false);
  }

  bool _tapPassedOver = false;

  /// Whether the tap ending now was passed over, which it is only once.
  bool takePassedOverTap() {
    final passed = _tapPassedOver;
    _tapPassedOver = false;
    return passed;
  }

  /// Shows the keyboard, focusing the field first if it hasn't focus.
  void requestKeyboard() {
    if (!widget.focusNode.hasFocus) {
      widget.focusNode.requestFocus();
    } else if (_hasConnection) {
      _connection!.show();
    } else if (!widget.readOnly) {
      _openConnection();
    }
  }

  /// A tap outside the field takes its focus, as from a [TextField]: on
  /// phones, only when it isn't a finger's.
  void _tappedOutside(PointerDownEvent event) {
    if (_desktop || event.kind != PointerDeviceKind.touch) {
      widget.focusNode.unfocus();
    }
  }

  // The selection handles, the toolbar and the magnifier: the framework's
  // [SelectionOverlay], run as [TextSelectionOverlay] runs it.

  SelectionOverlay _ensureOverlay() {
    final existing = _overlay;
    if (existing != null) return existing;
    final selection = _value.selection.isValid
        ? _value.selection
        : TextSelection.collapsed(offset: _text.length);
    final overlay = _overlay = SelectionOverlay(
      context: context,
      debugRequiredFor: widget,
      startHandleType: _handleType(selection, TextSelectionHandleType.left),
      lineHeightAtStart: _rowHeightAt(selection.start, start: true),
      startHandlesVisible: _startHandleShows,
      onStartHandleDragStart: (details) =>
          _startHandleDrag(details, start: true),
      onStartHandleDragUpdate: (details) => _dragHandle(details, start: true),
      onStartHandleDragEnd: _endHandleDrag,
      endHandleType: _handleType(selection, TextSelectionHandleType.right),
      lineHeightAtEnd: _rowHeightAt(selection.end, start: false),
      endHandlesVisible: _endHandleShows,
      onEndHandleDragStart: (details) =>
          _startHandleDrag(details, start: false),
      onEndHandleDragUpdate: (details) => _dragHandle(details, start: false),
      onEndHandleDragEnd: _endHandleDrag,
      toolbarVisible: _toolbarShows,
      selectionEndpoints: _endpoints(selection),
      selectionControls: switch (defaultTargetPlatform) {
        TargetPlatform.iOS => cupertinoTextSelectionHandleControls,
        TargetPlatform.macOS => cupertinoDesktopTextSelectionHandleControls,
        TargetPlatform.android ||
        TargetPlatform.fuchsia => materialTextSelectionHandleControls,
        TargetPlatform.linux ||
        TargetPlatform.windows => desktopTextSelectionHandleControls,
      },
      // ignore: deprecated_member_use
      selectionDelegate: null,
      clipboardStatus: clipboardStatus,
      startHandleLayerLink: _startLink,
      endHandleLayerLink: _endLink,
      toolbarLayerLink: _toolbarLink,
      onSelectionHandleTapped: () {
        if (_value.selection.isCollapsed) toggleToolbar();
      },
      magnifierConfiguration:
          widget.magnifierConfiguration ??
          TextMagnifier.adaptiveMagnifierConfiguration,
    );
    _mark();
    _scheduleAfterFrame();
    return overlay;
  }

  /// Rebuilds the toolbar, whose items follow the note and the clipboard.
  void _rebuildOverlay() => _overlay?.markNeedsBuild();

  static TextSelectionHandleType _handleType(
    TextSelection selection,
    TextSelectionHandleType type,
  ) => selection.isCollapsed ? TextSelectionHandleType.collapsed : type;

  /// The height of a row of the line holding [offset], or of a line of
  /// writing where [widget.handleAt] places the handle at [offset].
  double _rowHeightAt(int offset, {required bool start}) =>
      widget.handleAt?.call(offset, start: start) == null
      ? layout.paragraphOf(_lines.lineAt(offset)).preferredLineHeight
      : writingLineHeight;

  /// The height of a line of plain writing in [NoteField.style].
  double get writingLineHeight {
    final painter = TextPainter(
      text: TextSpan(text: ' ', style: widget.style),
      textDirection: TextDirection.ltr,
    )..layout();
    final height = painter.preferredLineHeight;
    painter.dispose();
    return height;
  }

  /// Where the selection handles point, in the field: under the selection's
  /// first and last boxes, or under the caret.
  List<TextSelectionPoint> _endpoints(TextSelection selection) {
    Offset pointAt(int offset, {required bool start}) {
      final line = _lines.lineAt(offset);
      if (widget.handleAt?.call(offset, start: start) case final at?) {
        return at + Offset(0, lineTop(line) ?? 0);
      }
      final lineStart = _lines.startOf(line);
      final range = TextSelection(
        baseOffset: math.max(selection.start, lineStart) - lineStart,
        extentOffset: math.min(selection.end, _lines.endOf(line)) - lineStart,
        affinity: selection.affinity,
      );
      return handlePointIn(
            layout.paragraphOf(line),
            range,
            start: start,
            width: layout.width ?? 0,
          ) +
          Offset(0, lineTop(line) ?? 0);
    }

    final start = pointAt(selection.start, start: true);
    if (selection.isCollapsed) return [TextSelectionPoint(start, null)];
    return [
      TextSelectionPoint(start, TextDirection.ltr),
      TextSelectionPoint(
        pointAt(selection.end, start: false),
        TextDirection.ltr,
      ),
    ];
  }

  /// Brings the handles and the toolbar up to date with the selection as it
  /// is drawn now: each handle shows while its end of the selection is in
  /// view, and the toolbar while either is, as [RenderEditable] has them.
  void _updateOverlay(RenderBox box) {
    final overlay = _overlay;
    final selection = _value.selection;
    if (overlay == null || !selection.isValid) return;
    // With no handles and no toolbar, as while typing with a keyboard, none
    // of the overlay is drawn. Moving its points then would only rebuild it
    // and draw the whole window a second time after every key (KAP-518).
    if (!_handlesWanted && !overlay.toolbarIsVisible) {
      _startHandleShows.value = false;
      _endHandleShows.value = false;
      return;
    }
    overlay
      ..startHandleType = _handleType(selection, TextSelectionHandleType.left)
      ..endHandleType = _handleType(selection, TextSelectionHandleType.right)
      ..lineHeightAtStart = _rowHeightAt(selection.start, start: true)
      ..lineHeightAtEnd = _rowHeightAt(selection.end, start: false)
      ..selectionEndpoints = _endpoints(selection);
    final start = _endInView(box, selection.start);
    final end = _endInView(box, selection.end);
    final bottom = box.size.height - _handleRoom + 0.5;
    _startHandleShows.value =
        _handlesWanted &&
        start &&
        (widget.handleClearance == null ||
            overlay.selectionEndpoints.first.point.dy <= bottom);
    _endHandleShows.value =
        _handlesWanted &&
        end &&
        (widget.handleClearance == null ||
            overlay.selectionEndpoints.last.point.dy <= bottom);
    _toolbarShows.value = start || end;
  }

  double get _handleRoom {
    final gap = widget.handleClearance;
    final overlay = _overlay;
    final controls = overlay?.selectionControls;
    if (gap == null || !_handlesWanted || overlay == null || controls == null) {
      return 0;
    }
    final height = overlay.lineHeightAtEnd;
    final type = _handleType(_value.selection, TextSelectionHandleType.right);
    final anchor = controls.getHandleAnchor(type, height);
    return math.max(0, controls.getHandleSize(height).height - anchor.dy - gap);
  }

  /// Whether the end of the selection at [offset] is in view.
  bool _endInView(RenderBox box, int offset) {
    final line = _lines.lineAt(offset);
    final top = lineTop(line);
    if (top == null) return false;
    final caret = layout
        .paragraphOf(line)
        .getOffsetForCaret(
          _local(
            TextPosition(offset: offset, affinity: _value.selection.affinity),
            line,
          ),
          Rect.zero,
        );
    return (Offset.zero & box.size)
        .inflate(0.5)
        .contains(caret.translate(0, top));
  }

  /// On phones the toolbar goes while the note scrolls under it, and comes
  /// back once the note is still with the selection in view, as
  /// [EditableText]'s does.
  bool _liftToolbar(ScrollNotification notification) {
    if (_desktop || notification.depth != 0) return false;
    if (notification is ScrollStartNotification) {
      _putToolbarAway();
    } else if (notification is ScrollEndNotification) {
      _toolbarBackOnceStill();
    }
    return false;
  }

  void _putToolbarAway() {
    _toolbarSettleTimer?.cancel();
    if (_overlay?.toolbarIsVisible ?? false) {
      hideToolbar(false);
      _toolbarLiftedFrom = _value.selection;
    }
  }

  void _toolbarBackOnceStill() {
    if (_toolbarLiftedFrom == null) return;
    _toolbarSettleTimer?.cancel();
    _toolbarSettleTimer = Timer(_toolbarSettle, _settleToolbar);
  }

  void _settleToolbar() {
    final selection = _value.selection;
    if (!mounted || _toolbarLiftedFrom != selection) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    if (_endInView(box, selection.start) || _endInView(box, selection.end)) {
      showToolbar();
    }
  }

  void _startHandleDrag(DragStartDetails details, {required bool start}) {
    final box = context.findRenderObject() as RenderBox?;
    final overlay = _overlay;
    if (box == null || !box.attached || overlay == null) return;
    final selection = _value.selection;
    final point = start
        ? overlay.selectionEndpoints.first.point
        : overlay.selectionEndpoints.last.point;
    final row = _rowHeightAt(
      start ? selection.start : selection.end,
      start: start,
    );
    final middle = box.localToGlobal(Offset(0, point.dy - row / 2)).dy;
    _handleDragY = details.globalPosition.dy;
    _handleDragToRow = middle - details.globalPosition.dy;
    if (_apple) _handleDragStartSelection ??= selection;
    overlay.showMagnifier(
      _magnifierInfo(
        details.globalPosition,
        positionAt(Offset(details.globalPosition.dx, middle)),
      ),
    );
  }

  /// Moves the dragged handle's end of the selection under the pointer, a
  /// row at a time. On Apple's platforms the other end stays where it was
  /// when the drag began, and the ends may cross; elsewhere they may not.
  void _dragHandle(DragUpdateDetails details, {required bool start}) {
    final box = context.findRenderObject() as RenderBox?;
    final overlay = _overlay;
    if (box == null || !box.attached || overlay == null) return;
    final selection = _value.selection;
    final row = _rowHeightAt(
      start ? selection.start : selection.end,
      start: start,
    );
    final handle = box.globalToLocal(Offset(0, _handleDragY)).dy;
    final dragged = box.globalToLocal(details.globalPosition).dy - handle;
    if (row <= 0 || !dragged.isFinite) return;
    final rows = dragged.sign * (dragged.abs() / row).floor();
    _handleDragY = box.localToGlobal(Offset(0, handle + rows * row)).dy;
    final position = positionAt(
      Offset(details.globalPosition.dx, _handleDragY + _handleDragToRow),
    );
    final from = _handleDragStartSelection;
    final TextSelection next;
    if (from?.isCollapsed ?? selection.isCollapsed) {
      next = TextSelection.fromPosition(position);
    } else if (from != null) {
      next = TextSelection(
        baseOffset: start == (from.extentOffset >= from.baseOffset)
            ? from.extentOffset
            : from.baseOffset,
        extentOffset: position.offset,
      );
    } else {
      next = start
          ? TextSelection(
              baseOffset: position.offset,
              extentOffset: selection.extentOffset,
            )
          : TextSelection(
              baseOffset: selection.baseOffset,
              extentOffset: position.offset,
            );
      if (next.baseOffset >= next.extentOffset) return;
    }
    _setSelection(next, SelectionChangedCause.drag);
    overlay.updateMagnifier(
      _magnifierInfo(
        details.globalPosition,
        start && next.baseOffset < next.extentOffset ? next.base : next.extent,
      ),
    );
  }

  void _endHandleDrag(DragEndDetails details) {
    final overlay = _overlay;
    if (!mounted || overlay == null) return;
    _handleDragStartSelection = null;
    if (overlay.isDraggingStartHandle || overlay.isDraggingEndHandle) return;
    overlay.hideMagnifier();
    if (!_value.selection.isCollapsed) showToolbar();
  }

  /// What the magnifier shows for a pointer at [global] over the caret at
  /// [position], in the overlay's coordinates.
  MagnifierInfo _magnifierInfo(Offset global, TextPosition position) {
    final box = context.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(context, rootOverlay: true).context.findRenderObject()
            as RenderBox?;
    final toOverlay = box.getTransformTo(overlay);
    final caret = caretRectAt(position) ?? Rect.zero;
    final row = getLineAtOffset(position);
    final rowStart = caretRectAt(TextPosition(offset: row.baseOffset)) ?? caret;
    final rowEnd =
        caretRectAt(
          TextPosition(
            offset: row.extentOffset,
            affinity: TextAffinity.upstream,
          ),
        ) ??
        caret;
    return MagnifierInfo(
      fieldBounds: MatrixUtils.transformRect(toOverlay, box.paintBounds),
      globalGesturePosition: overlay?.globalToLocal(global) ?? global,
      caretRect: MatrixUtils.transformRect(toOverlay, caret),
      currentLineBoundaries: MatrixUtils.transformRect(
        toOverlay,
        Rect.fromPoints(rowStart.topCenter, rowEnd.bottomCenter),
      ),
    );
  }

  /// Shows the toolbar, unless it shows already, and says whether it did.
  /// The platform asks for it too, after it changes the selection itself.
  @override
  bool showToolbar() {
    final overlay = _ensureOverlay();
    if (overlay.toolbarIsVisible) return false;
    _toolbarLiftedFrom = null;
    clipboardStatus.update();
    overlay.showToolbar(
      context: context,
      contextMenuBuilder: (context) =>
          (widget.contextMenuBuilder ?? _platformMenu)(context, this),
    );
    if (context.findRenderObject() case final RenderBox box when box.hasSize) {
      _updateOverlay(box);
    }
    return true;
  }

  /// Hides the toolbar, and with [hideHandles] the handles and the magnifier.
  void hideToolbar([bool hideHandles = true]) {
    _toolbarLiftedFrom = null;
    final overlay = _overlay;
    if (overlay == null) return;
    if (hideHandles) {
      overlay.hide();
    } else if (overlay.toolbarIsVisible) {
      overlay.hideToolbar();
    }
  }

  void toggleToolbar([bool hideHandles = true]) {
    if (_ensureOverlay().toolbarIsVisible) {
      hideToolbar(hideHandles);
    } else {
      showToolbar();
    }
  }

  /// Escape puts the toolbar away while it shows, and otherwise goes on to
  /// whatever is around the field.
  Object? _dismissToolbar(DismissIntent intent) {
    if (_overlay?.toolbarIsVisible ?? false) {
      hideToolbar(false);
      return null;
    }
    return Actions.invoke(context, intent);
  }

  /// Shows the magnifier over [global], or moves it there.
  void showMagnifier(Offset global) {
    final overlay = _overlay;
    if (overlay == null) return;
    final info = _magnifierInfo(global, positionAt(global));
    if (overlay.magnifierIsVisible) {
      overlay.updateMagnifier(info);
    } else {
      overlay.showMagnifier(info);
    }
  }

  void hideMagnifier() => _overlay?.hideMagnifier();

  /// Where the toolbar goes: at the secondary tap that opened it, or else
  /// above the selection, or below it where there is no room above.
  TextSelectionToolbarAnchors get contextMenuAnchors {
    final secondary = lastSecondaryTapDownPosition;
    if (secondary != null) {
      return TextSelectionToolbarAnchors(primaryAnchor: secondary);
    }
    final selection = _value.selection;
    return TextSelectionToolbarAnchors.fromSelection(
      renderBox: context.findRenderObject()! as RenderBox,
      startGlyphHeight: _rowHeightAt(selection.start, start: true),
      endGlyphHeight: _rowHeightAt(selection.end, start: false),
      selectionEndpoints: _endpoints(selection),
    );
  }

  /// Whether the toolbar offers Copy, Cut, Paste and Select All, on the
  /// platforms [EditableText] offers each on.
  bool get copyEnabled =>
      _value.selection.isValid && !_value.selection.isCollapsed;
  bool get cutEnabled => copyEnabled && !widget.readOnly;
  bool get pasteEnabled => !widget.readOnly;
  bool get selectAllEnabled {
    final selection = _value.selection;
    return switch (defaultTargetPlatform) {
      TargetPlatform.macOS => false,
      TargetPlatform.iOS => _text.isNotEmpty && selection.isCollapsed,
      _ =>
        _text.isNotEmpty &&
            !(selection.start == 0 && selection.end == _text.length),
    };
  }

  /// The toolbar's editing items, on the platforms [EditableText] offers
  /// each on.
  List<ContextMenuButtonItem> get contextMenuButtonItems {
    final selection = _value.selection;
    final selected = copyEnabled ? selection.textInside(_text) : '';
    final words = selected.trim().isNotEmpty;
    final platform = defaultTargetPlatform;
    const cause = SelectionChangedCause.toolbar;
    void system(String method) =>
        unawaited(SystemChannels.platform.invokeMethod<void>(method, selected));
    return EditableText.getEditableButtonItems(
      clipboardStatus: clipboardStatus.value,
      onCopy: copyEnabled ? () => copySelection(cause) : null,
      onCut: cutEnabled ? () => cutSelection(cause) : null,
      onPaste: pasteEnabled ? () => pasteText(cause) : null,
      onSelectAll: selectAllEnabled ? () => selectAll(cause) : null,
      onLookUp: words && platform == TargetPlatform.iOS
          ? () => system('LookUp.invoke')
          : null,
      onSearchWeb: words && platform == TargetPlatform.iOS
          ? () => system('SearchWeb.invoke')
          : null,
      onShare:
          words &&
              (platform == TargetPlatform.iOS ||
                  platform == TargetPlatform.android)
          ? () => system('Share.invoke')
          : null,
      onLiveTextInput: null,
    );
  }

  static Widget _platformMenu(BuildContext context, NoteFieldState field) =>
      AdaptiveTextSelectionToolbar.buttonItems(
        anchors: field.contextMenuAnchors,
        buttonItems: field.contextMenuButtonItems,
      );

  /// Copies the selection, as plain text. From the toolbar, the toolbar
  /// goes away, and on Android the selection with it.
  void copySelection(SelectionChangedCause cause) {
    final selection = _value.selection;
    if (!selection.isValid || selection.isCollapsed) return;
    unawaited(
      Clipboard.setData(ClipboardData(text: selection.textInside(_text))),
    );
    if (cause == SelectionChangedCause.toolbar) {
      hideToolbar(false);
      if (defaultTargetPlatform
          case TargetPlatform.android || TargetPlatform.fuchsia) {
        userUpdateTextEditingValue(
          TextEditingValue(
            text: _text,
            selection: TextSelection.collapsed(offset: selection.end),
          ),
          cause,
        );
      }
    }
    clipboardStatus.update();
  }

  void cutSelection(SelectionChangedCause cause) {
    final selection = _value.selection;
    if (widget.readOnly || !selection.isValid || selection.isCollapsed) return;
    unawaited(
      Clipboard.setData(ClipboardData(text: selection.textInside(_text))),
    );
    userUpdateTextEditingValue(_value.replaced(selection, ''), cause);
    if (cause == SelectionChangedCause.toolbar) hideToolbar();
    clipboardStatus.update();
  }

  Future<void> pasteText(SelectionChangedCause cause) async {
    final selection = _value.selection;
    if (widget.readOnly || !selection.isValid) return;
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (!mounted || text == null) return;
    userUpdateTextEditingValue(_value.replaced(_value.selection, text), cause);
    if (cause == SelectionChangedCause.toolbar) hideToolbar();
  }

  void selectAll(SelectionChangedCause cause) {
    userUpdateTextEditingValue(
      _value.copyWith(
        selection: TextSelection(baseOffset: 0, extentOffset: _text.length),
      ),
      cause,
    );
    if (cause == SelectionChangedCause.toolbar && _desktop) hideToolbar();
  }

  // Where things are drawn.

  /// The caret at [position], in the field's coordinates, if the field has
  /// been laid out.
  Rect? caretRectAt(TextPosition position) {
    final line = _lines.lineAt(position.offset);
    final top = lineTop(line);
    final width = _layout?.width;
    final caret = _caret;
    if (top == null || width == null || caret == null) return null;
    layout.measure(line);
    final local = _local(position, line);
    return layout
        .caretRectOn(
          layout.paragraphOf(line),
          position.offset,
          local.offset,
          local.affinity,
          caret,
        )
        .translate(0, top);
  }

  /// Around what is being composed, in the line it starts in, in the field's
  /// coordinates.
  Rect? _composingRect() {
    if (!_composing) return null;
    final composing = _value.composing;
    final line = _lines.lineAt(composing.start);
    final top = lineTop(line);
    if (top == null) return null;
    final start = _lines.startOf(line);
    final boxes = layout
        .paragraphOf(line)
        .getBoxesForSelection(
          TextSelection(
            baseOffset: composing.start - start,
            extentOffset: math.min(composing.end, _lines.endOf(line)) - start,
          ),
        );
    if (boxes.isEmpty) return null;
    return boxes
        .map((box) => box.toRect())
        .reduce((all, box) => all.expandToInclude(box))
        .translate(0, top);
  }

  /// Where [line]'s top is in the field, once the field has been laid out:
  /// for the number of lines, where the last one ends.
  double? lineTop(int line) {
    final heights = _layout?.heights;
    if (heights == null) return null;
    final scroll = widget.scrollController;
    return heights.topOf(line) - (scroll.hasClients ? scroll.offset : 0.0);
  }

  /// Where the note's last line ends, scrolled as the lines are; null
  /// before the field has laid them out.
  double? get textBottom {
    final heights = _layout?.heights;
    if (heights == null) return null;
    final scroll = widget.scrollController;
    return heights.total - (scroll.hasClients ? scroll.offset : 0.0);
  }

  /// How far over and under its box the field draws its lines.
  EdgeInsets get bleed => widget.bleed;

  /// Whether one of the note's lines shows at [global], a point on the
  /// screen: in the field's box, or in the bleed over and under it.
  bool showsLineAt(Offset global) {
    final heights = _layout?.heights;
    final box = this.box;
    if (heights == null || box == null) return false;
    final local = box.globalToLocal(global);
    if (local.dy < -bleed.top || local.dy >= box.size.height + bleed.bottom) {
      return false;
    }
    final scroll = widget.scrollController;
    final y = local.dy + (scroll.hasClients ? scroll.offset : 0.0);
    return y >= 0 && y < heights.total;
  }

  /// The field's box, once laid out.
  RenderBox? get box {
    final box = context.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize ? box : null;
  }

  /// The boxes around the text [selection] holds, row by row, in the field's
  /// coordinates: on the lines within a screen of the view.
  List<TextBox> boxesFor(TextSelection selection) {
    final heights = _layout?.heights;
    final box = this.box;
    if (heights == null ||
        box == null ||
        !selection.isValid ||
        selection.isCollapsed) {
      return const [];
    }
    final scroll = widget.scrollController;
    final scrolled = scroll.hasClients ? scroll.offset : 0.0;
    final view = box.size.height;
    final first = math.max(
      _lines.lineAt(selection.start),
      heights.lineAt(scrolled - view),
    );
    final last = math.min(
      _lines.lineAt(selection.end),
      heights.lineAt(scrolled + 2 * view),
    );
    final boxes = <TextBox>[];
    for (var line = first; line <= last; line++) {
      final start = _lines.startOf(line);
      final from = math.max(selection.start, start) - start;
      final to = math.min(selection.end, _lines.endOf(line)) - start;
      if (from >= to) continue;
      layout.measure(line);
      final top = heights.topOf(line) - scrolled;
      for (final box
          in layout
              .paragraphOf(line)
              .getBoxesForSelection(
                TextSelection(baseOffset: from, extentOffset: to),
                boxHeightStyle: BoxHeightStyle.strut,
              )) {
        boxes.add(
          TextBox.fromLTRBD(
            box.left,
            box.top + top,
            box.right,
            box.bottom + top,
            box.direction,
          ),
        );
      }
    }
    return boxes;
  }

  TextPosition _local(TextPosition position, int line) => TextPosition(
    offset: math.min(
      position.offset - _lines.startOf(line),
      _lines[line].length,
    ),
    affinity: position.affinity,
  );

  /// How far up the window a soft keyboard reached when it last moved.
  double _keyboard = 0;

  /// How far up the window a soft keyboard reached, from when the field
  /// opened.
  double _inset = 0;

  /// Shows the caret again as a soft keyboard comes up, as [EditableText]
  /// does. A phone gives the note only the room above the keyboard, so a
  /// caret put near the bottom of the screen would otherwise stay under it
  /// until something else moved the note. A keyboard going down only gives
  /// the room back, and a desktop has no keyboard, so neither scrolls. A
  /// keyboard reported taller than the window, both in physical pixels, as a
  /// busy iOS simulator once did for a frame, is no keyboard there could be:
  /// it is passed over before it is kept, so the next real one still counts
  /// as growth from the last.
  @override
  void didChangeMetrics() {
    final view = View.of(context);
    final keyboard = view.viewInsets.bottom;
    if (keyboard > view.physicalSize.height) return;
    if (keyboard > _keyboard && widget.focusNode.hasFocus) _scheduleReveal();
    if (keyboard < _inset) _comeDownWithKeyboard();
    _inset = keyboard;
    _keyboard = keyboard;
    if (_keyboardDown == null) return;
    if (keyboard > 0) _keyboardCame = true;
    _waitForKeyboardToHold();
  }

  /// As a soft keyboard goes down, a note scrolled past its last line comes
  /// down by as much as the field grows, in the frame it grows, as it did
  /// before it had room to scroll into after its end; but no lower than its
  /// last line on the bottom. So the end typed at above the keyboard stays
  /// on the bottom of the taller page, rather than leaving the room the
  /// keyboard gave back empty under it.
  void _comeDownWithKeyboard() {
    final scroll = widget.scrollController;
    if (_layout == null ||
        layout.revealOnLayout != null ||
        !scroll.hasClients ||
        !scroll.position.hasViewportDimension) {
      return;
    }
    final before = scroll.position.viewportDimension;
    final handleRoom = _handleRoom;
    layout.revealOnLayout = (constraints) {
      final height = constraints.viewportMainAxisExtent;
      final grown = height - before;
      final at = constraints.scrollOffset;
      if (grown <= 0) return null;
      final end = layout.endOffset(
        constraints,
        below: _keyboardAhead(height) + _handleRoom,
      );
      if (at <= end) return null;
      _tellScrolled();
      final released = math.max(0.0, handleRoom - _handleRoom);
      return at - grown <= end + released ? end : at - grown;
    };
  }

  /// Taking focus with no keyboard up, notes the field's height to measure
  /// the keyboard's room against, and reserves the room it took last time.
  void _expectKeyboard() {
    final scroll = widget.scrollController;
    if (widget.onKeyboardRoom == null ||
        View.of(context).viewInsets.bottom > 0 ||
        !scroll.hasClients ||
        !scroll.position.hasViewportDimension) {
      return;
    }
    final width = MediaQuery.sizeOf(context).width;
    _keyboardDown = (width: width, height: scroll.position.viewportDimension);
    _keyboardCame = false;
    final expected = widget.keyboardRoom?.call(width) ?? 0;
    if (expected != _keyboardExpected) {
      setState(() => _keyboardExpected = expected);
    }
    _waitForKeyboardToHold();
  }

  /// Each time the keyboard holds still while up, the room it took is
  /// reported, so a keyboard that only paused on its way, as on a phone too
  /// busy to move it, is measured again once it is all the way up. The room
  /// held for it goes once it has taken all of it, or, if it holds still
  /// short of that, after [_keyboardLateAfter]. A keyboard that stays down
  /// isn't coming, as with one plugged in: no room is reported, so the next
  /// note opens with none held.
  void _waitForKeyboardToHold() {
    _keyboardStillTimer?.cancel();
    final up = _keyboard > 0;
    if (!up && _keyboardCame) {
      _releaseKeyboardRoom();
      return;
    }
    _keyboardStillTimer = Timer(
      up ? _keyboardStillAfter : _keyboardLateAfter,
      () {
        final down = _keyboardDown;
        if (!mounted || down == null) return;
        final scroll = widget.scrollController;
        final sameWidth =
            scroll.hasClients && down.width == MediaQuery.sizeOf(context).width;
        final room = sameWidth && up
            ? down.height - scroll.position.viewportDimension
            : 0.0;
        if (room > 0) {
          widget.onKeyboardRoom?.call(down.width, room);
        } else if (sameWidth && !_keyboardCame && _keyboardExpected > 0) {
          widget.onKeyboardRoom?.call(down.width, 0);
        }
        if (!sameWidth || !up || room >= _keyboardExpected) {
          _releaseKeyboardRoom();
        } else {
          _keyboardStillTimer = Timer(
            _keyboardLateAfter - _keyboardStillAfter,
            _releaseKeyboardRoom,
          );
        }
      },
    );
  }

  void _releaseKeyboardRoom() {
    if (!mounted || _keyboardExpected <= 0) return;
    _comeDownWithRoom();
    setState(() => _keyboardExpected = 0);
  }

  /// As the room held for a keyboard that never came goes, a note the reveal
  /// scrolled past its end comes down by that room, as with a keyboard going
  /// down; but no lower than its last line on the bottom.
  void _comeDownWithRoom() {
    final scroll = widget.scrollController;
    if (_layout == null ||
        layout.revealOnLayout != null ||
        !scroll.hasClients ||
        !scroll.position.hasViewportDimension) {
      return;
    }
    final freed = _keyboardAhead(scroll.position.viewportDimension);
    if (freed <= 0) return;
    layout.revealOnLayout = (constraints) {
      final at = constraints.scrollOffset;
      final end = layout.endOffset(constraints);
      if (at <= end) return null;
      _tellScrolled();
      return math.max(end, at - freed);
    };
  }

  /// The room still held below the note for a keyboard on its way, in a
  /// field [height] tall: what it is expected to take, less what it has
  /// taken so far.
  double _keyboardAhead(double height) {
    if (_keyboardExpected <= 0) return 0;
    final down = _keyboardDown;
    return math.max(
      0,
      _keyboardExpected - (down == null ? 0 : down.height - height),
    );
  }

  /// What a keyboard on its way and a sheet over the field's bottom will
  /// cover of a field [height] tall.
  double _coveredIn(double height) =>
      _keyboardAhead(height) + widget.coveredBelow;

  /// The room held after the note in a field [height] tall: what a keyboard
  /// on its way and a sheet over the field's bottom will cover, and past
  /// that room for the last line to be scrolled up to the middle of what
  /// they leave showing. That last room is half of what shows less a row, so
  /// a note shorter than half of it still doesn't scroll. It is only room to
  /// scroll into: nothing is added to the note.
  double _roomBelow(double height) {
    final covered = _coveredIn(height);
    final shown = math.max(0.0, height - covered);
    return covered + math.max(_handleRoom, shown / 2 - layout.rowHeight);
  }

  /// Holds the room the keyboard took last time from the first frame, and
  /// lays that frame out with the caret in view above it. The focus that
  /// follows takes over the room; if none comes, it goes after
  /// [_keyboardLateAfter].
  void _openToWrite() {
    if (widget.onKeyboardRoom != null &&
        View.of(context).viewInsets.bottom == 0) {
      _keyboardExpected =
          widget.keyboardRoom?.call(MediaQuery.sizeOf(context).width) ?? 0;
      if (_keyboardExpected > 0) {
        _keyboardStillTimer = Timer(_keyboardLateAfter, _releaseKeyboardRoom);
      }
    }
    layout.revealOnLayout = _revealOnOpen;
  }

  /// Whether the field is held where [NoteField.initialScroll] put it: no
  /// focus or keyboard brings the caret into view until the person moves it.
  bool _holdScroll = false;

  /// Whether the scroll is reported: not before the field has gone to
  /// [NoteField.initialScroll], which would report the top of the note.
  bool _reporting = true;

  /// Lays the first frame out at [NoteField.initialScroll], clamped to a note
  /// that may be shorter now.
  void _openAtScroll() {
    final spot = widget.initialScroll!;
    _holdScroll = true;
    _reporting = false;
    layout.revealOnLayout = (constraints) {
      final heights = layout.heights!;
      if (heights.length == 0) return 0;
      // The title is the one line above the spot that is never the size
      // lines are estimated at.
      layout.measure(0);
      final line = math.min(spot.line, heights.length - 1);
      final into = math.min(spot.into, heights.heightOf(line));
      layout.revealAnchor = (line: line, top: heights.topOf(line));
      return heights.topOf(line) + into;
    };
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _reporting = true;
      _settleAtScroll();
    });
  }

  /// Lays the field out again in the frames after the first, so that the
  /// lines above the spot that were measured outside layout (the title's)
  /// move the scroll offset with them rather than leave the spot behind.
  void _settleAtScroll([int attempts = 3]) {
    if (attempts == 0 || !mounted || !_holdScroll) return;
    layout.relayout();
    SchedulerBinding.instance
      ..addPostFrameCallback((_) => _settleAtScroll(attempts - 1))
      ..ensureVisualUpdate();
  }

  void _reportScroll() {
    final report = widget.onScrolled;
    final scroll = widget.scrollController;
    final heights = _layout?.heights;
    if (report == null ||
        !_reporting ||
        !scroll.hasClients ||
        heights == null) {
      return;
    }
    if (heights.length == 0) return;
    final pixels = math.max(0.0, scroll.position.pixels);
    final line = math.min(heights.lineAt(pixels), heights.length - 1);
    report((line: line, into: pixels - heights.topOf(line)));
  }

  /// How far into the note it should be scrolled for its first frame to show
  /// the caret as [bringIntoView] would, measuring a screenful up to it.
  double? _revealOnOpen(SliverConstraints constraints) {
    final selection = _value.selection;
    if (!selection.isValid || _caret == null) return null;
    final position = selection.extent;
    final extent = constraints.viewportMainAxisExtent;
    final ahead = _keyboardAhead(extent);
    if (position.offset >= _text.length) {
      return layout.endOffset(constraints, below: ahead);
    }
    final line = _lines.lineAt(position.offset);
    if (line == 0) return null;
    var covered = 0.0;
    for (var above = line; above >= 0 && covered < extent; above--) {
      covered += layout.measure(above);
    }
    final heights = layout.heights!;
    final at = constraints.scrollOffset;
    final by = _scrollToShow(
      _caretRow(position, line).translate(0, heights.topOf(line) - at),
      extent - ahead,
    );
    if (by == null) return null;
    return clampDouble(at + by, 0, math.max(0, heights.total + ahead - extent));
  }

  ({TextSelection selection, TextPosition position})? _revealInstead;

  /// Brings [position] into view, rather than [selection]'s end, the next
  /// time the caret is brought into view while [selection] stands: where a
  /// drag's pointer is while the selection reaches past it, taking in the
  /// whole of a table.
  void revealInstead(TextSelection selection, TextPosition position) =>
      _revealInstead = (selection: selection, position: position);

  /// Shows the caret once the frame is laid out, and again after the next
  /// one if lines measured on the way moved it.
  void _scheduleReveal([int attempts = 3]) {
    if (_revealScheduled || attempts == 0 || _holdScroll) return;
    _revealScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _revealScheduled = false;
      final selection = _value.selection;
      final instead = _revealInstead;
      _revealInstead = null;
      if (!mounted || !selection.isValid) return;
      final shown = instead != null && instead.selection == selection
          ? instead.position
          : _revealBase
          ? selection.base
          : selection.extent;
      if (bringIntoView(shown)) _scheduleReveal(attempts - 1);
    });
  }

  /// Scrolls the least distance that shows the caret at [position] and a
  /// row's height around it, or centres it when it is taller than the view,
  /// as [EditableText] does, and says whether it scrolled. The end of the
  /// note is landed on exactly, measuring the last screenful first, and the
  /// title brings the page's top margin with it.
  bool bringIntoView(TextPosition position) {
    final scroll = widget.scrollController;
    if (!scroll.hasClients) return false;
    final scrollPosition = scroll.position;
    final ahead =
        _keyboardAhead(scrollPosition.viewportDimension) + _handleRoom;
    if (position.offset >= _text.length) {
      return layout.jumpToEnd(scrollPosition, below: ahead);
    }
    if (_lines.lineAt(position.offset) == 0) {
      if (scrollPosition.pixels <= scrollPosition.minScrollExtent) return false;
      scroll.jumpTo(scrollPosition.minScrollExtent);
      return true;
    }
    final line = _lines.lineAt(position.offset);
    final top = lineTop(line);
    if (top == null || _layout?.width == null || _caret == null) return false;
    final by = _scrollToShow(
      _caretRow(position, line).translate(0, top),
      scrollPosition.viewportDimension - ahead,
    );
    if (by == null) return false;
    final target = clampDouble(
      scrollPosition.pixels + by,
      scrollPosition.minScrollExtent,
      scrollPosition.maxScrollExtent,
    );
    if ((target - scrollPosition.pixels).abs() < precisionErrorTolerance) {
      return false;
    }
    scroll.jumpTo(target);
    return true;
  }

  /// The caret at [position], on [line], with a row's height around it, in
  /// the line's coordinates.
  Rect _caretRow(TextPosition position, int line) {
    layout.measure(line);
    final paragraph = layout.paragraphOf(line);
    final caret = caretRectIn(
      paragraph,
      _local(position, line),
      _caret!,
      layout.width!,
    );
    return Rect.fromCenter(
      center: caret.center,
      width: caret.width,
      height: math.max(caret.height, paragraph.preferredLineHeight),
    );
  }

  /// How far to scroll for [shown], in the view's coordinates, to be in a
  /// view [viewport] tall: the least distance, or to its middle when it is
  /// taller; null when it already is.
  static double? _scrollToShow(Rect shown, double viewport) {
    if (shown.height >= viewport) return shown.center.dy - viewport / 2;
    if (shown.top < 0) return shown.top;
    if (shown.bottom > viewport) return shown.bottom - viewport;
    return null;
  }

  // TextLayoutMetrics, over the paragraph of each line.

  @override
  TextSelection getLineAtOffset(TextPosition position) {
    final line = _lines.lineAt(position.offset);
    final start = _lines.startOf(line);
    final row = layout
        .paragraphOf(line)
        .getLineBoundary(_local(position, line));
    final length = _lines[line].length;
    return TextSelection(
      baseOffset: start + math.min(row.start, length),
      extentOffset: start + math.min(row.end, length),
    );
  }

  /// The last line [getWordBoundary] laid out, kept for the next call, which
  /// a double click's drag makes on every move.
  ({String text, TextPainter painter})? _words;

  @override
  TextRange getWordBoundary(TextPosition position) {
    final line = _lines.lineAt(position.offset);
    final start = _lines.startOf(line);
    final text = _lines[line];
    if (_words?.text != text) {
      _words?.painter.dispose();
      _words = (
        text: text,
        painter: TextPainter(
          text: TextSpan(text: text, style: widget.style),
          textDirection: TextDirection.ltr,
        )..layout(),
      );
    }
    final word = _words!.painter.getWordBoundary(_local(position, line));
    return TextRange(start: start + word.start, end: start + word.end);
  }

  @override
  TextPosition getTextPositionAbove(TextPosition position) =>
      _verticalFrom(position, -1);

  @override
  TextPosition getTextPositionBelow(TextPosition position) =>
      _verticalFrom(position, 1);

  /// The position [rows] rows above or below [position], at the same
  /// distance from the left as [x], or as [position] when [x] is null.
  TextPosition _verticalFrom(TextPosition position, int rows, {double? x}) {
    var line = _lines.lineAt(position.offset);
    var paragraph = layout.paragraphOf(line);
    final local = _local(position, line);
    final caret = paragraph.getOffsetForCaret(local, Rect.zero);
    final goal = x ?? caret.dx;
    final metrics = paragraph.computeLineMetrics();
    var row = _rowAt(metrics, caret.dy);
    for (var step = 0; step < rows.abs(); step++) {
      row += rows.sign;
      if (row < 0) {
        if (line == 0) return const TextPosition(offset: 0);
        line--;
        paragraph = layout.paragraphOf(line);
        row = paragraph.computeLineMetrics().length - 1;
      } else if (row >= paragraph.computeLineMetrics().length) {
        if (line == _lines.length - 1) {
          return TextPosition(offset: _text.length);
        }
        line++;
        paragraph = layout.paragraphOf(line);
        row = 0;
      }
    }
    final target = paragraph.computeLineMetrics()[row];
    final found = paragraph.getPositionForOffset(
      Offset(goal, target.baseline - target.ascent / 2),
    );
    return TextPosition(
      offset:
          _lines.startOf(line) + math.min(found.offset, _lines[line].length),
      affinity: found.affinity,
    );
  }

  static int _rowAt(List<LineMetrics> metrics, double y) {
    for (var row = 0; row < metrics.length; row++) {
      final metric = metrics[row];
      if (y < metric.baseline + metric.descent) return row;
    }
    return metrics.length - 1;
  }

  // Keys.

  TextBoundary _characterBoundary() => CharacterBoundary(_text);
  TextBoundary _wordBoundary() => _NoteWordBoundary(this);
  TextBoundary _lineBreak() => LineBoundary(this);
  TextBoundary _paragraphBoundary() => ParagraphBoundary(_text);
  TextBoundary _documentBoundary() => DocumentBoundary(_text);

  /// The nearest boundary past [extent] in the direction given.
  TextPosition _beyondBoundary(
    TextPosition extent,
    bool forward,
    TextBoundary boundary,
  ) => TextPosition(
    offset: forward
        ? boundary.getTrailingTextBoundaryAt(extent.offset) ?? _text.length
        : boundary.getLeadingTextBoundaryAt(extent.offset - 1) ?? 0,
  );

  /// The nearest boundary at or past [extent] in the direction given, for
  /// line ends, where moving again from one shouldn't go on to the next.
  TextPosition _toBoundary(
    TextPosition extent,
    bool forward,
    TextBoundary boundary,
  ) {
    final caret = extent.affinity == TextAffinity.upstream
        ? math.max(0, extent.offset - 1)
        : extent.offset;
    return forward
        ? TextPosition(
            offset: boundary.getTrailingTextBoundaryAt(caret) ?? _text.length,
            affinity: TextAffinity.upstream,
          )
        : TextPosition(offset: boundary.getLeadingTextBoundaryAt(caret) ?? 0);
  }

  void _replaceText(ReplaceTextIntent intent) => userUpdateTextEditingValue(
    intent.currentTextEditingValue.replaced(
      intent.replacementRange,
      intent.replacementText,
    ),
    intent.cause,
  );

  void _updateSelection(UpdateSelectionIntent intent) =>
      userUpdateTextEditingValue(
        intent.currentTextEditingValue.copyWith(selection: intent.newSelection),
        intent.cause,
      );

  void _transposeCharacters(TransposeCharactersIntent intent) {
    final selection = _value.selection;
    if (_text.characters.length <= 1 ||
        !selection.isCollapsed ||
        selection.baseOffset == 0) {
      return;
    }
    final transposing = CharacterRange.at(_text, selection.baseOffset);
    if (selection.baseOffset == _text.length) {
      transposing.moveBack(2);
    } else {
      transposing
        ..moveBack()
        ..expandNext();
    }
    userUpdateTextEditingValue(
      TextEditingValue(
        text:
            transposing.stringBefore +
            transposing.currentCharacters.last +
            transposing.currentCharacters.first +
            transposing.stringAfter,
        selection: TextSelection.collapsed(
          offset: transposing.stringBeforeLength + transposing.current.length,
        ),
      ),
      SelectionChangedCause.keyboard,
    );
  }

  void _moveVertically(
    DirectionalCaretMovementIntent intent,
    BuildContext context,
  ) {
    final selection = _value.selection;
    if (!selection.isValid) return;
    final run = _verticalRun;
    final extent = selection.extent;
    final line = _lines.lineAt(extent.offset);
    final x = run != null && run.selection == selection
        ? run.x
        : layout
              .paragraphOf(line)
              .getOffsetForCaret(_local(extent, line), Rect.zero)
              .dx;
    final TextPosition target;
    if (intent is ExtendSelectionVerticallyToAdjacentPageIntent) {
      target = _pageFrom(extent, intent.forward, x);
    } else {
      target = _verticalFrom(extent, intent.forward ? 1 : -1, x: x);
    }
    final moved = intent.collapseSelection
        ? TextSelection.fromPosition(target)
        : selection.extendTo(target);
    Actions.invoke(
      context,
      UpdateSelectionIntent(_value, moved, SelectionChangedCause.keyboard),
    );
    _verticalRun = (x: x, selection: _value.selection);
  }

  /// The position a viewport's height above or below [extent].
  TextPosition _pageFrom(TextPosition extent, bool forward, double x) {
    final heights = layout.heights!;
    final scroll = widget.scrollController;
    final page = scroll.hasClients ? scroll.position.viewportDimension : 0.0;
    final line = _lines.lineAt(extent.offset);
    final caret = layout
        .paragraphOf(line)
        .getOffsetForCaret(_local(extent, line), Rect.zero);
    final y = heights.topOf(line) + caret.dy + (forward ? page : -page);
    if (y < 0) return const TextPosition(offset: 0);
    if (y >= heights.total) return TextPosition(offset: _text.length);
    final target = heights.lineAt(y);
    final found = layout
        .paragraphOf(target)
        .getPositionForOffset(Offset(x, y - heights.topOf(target)));
    return TextPosition(
      offset:
          _lines.startOf(target) +
          math.min(found.offset, _lines[target].length),
      affinity: found.affinity,
    );
  }

  void _scroll(ScrollIntent intent) {
    if (intent.type != ScrollIncrementType.page) return;
    final scroll = widget.scrollController;
    if (!scroll.hasClients) return;
    final position = scroll.position;
    final page = position.viewportDimension * 0.8;
    final forward = switch (intent.direction) {
      AxisDirection.down || AxisDirection.right => true,
      AxisDirection.up || AxisDirection.left => false,
    };
    scroll.jumpTo(
      clampDouble(
        position.pixels + (forward ? page : -page),
        position.minScrollExtent,
        position.maxScrollExtent,
      ),
    );
  }

  Action<T> _overridable<T extends Intent>(Action<T> action) =>
      Action<T>.overridable(context: context, defaultAction: action);

  late final Map<Type, Action<Intent>> _actions = {
    DoNothingAndStopPropagationTextIntent: DoNothingAction(consumesKey: false),
    ReplaceTextIntent: CallbackAction<ReplaceTextIntent>(
      onInvoke: _replaceText,
    ),
    UpdateSelectionIntent: CallbackAction<UpdateSelectionIntent>(
      onInvoke: _updateSelection,
    ),
    DirectionalFocusIntent: DirectionalFocusAction.forTextField(),
    DismissIntent: CallbackAction<DismissIntent>(onInvoke: _dismissToolbar),
    DeleteCharacterIntent: _overridable(
      _DeleteAction<DeleteCharacterIntent>(
        this,
        _characterBoundary,
        _beyondBoundary,
      ),
    ),
    DeleteToNextWordBoundaryIntent: _overridable(
      _DeleteAction<DeleteToNextWordBoundaryIntent>(
        this,
        _wordBoundary,
        _beyondBoundary,
      ),
    ),
    DeleteToLineBreakIntent: _overridable(
      _DeleteAction<DeleteToLineBreakIntent>(this, _lineBreak, _toBoundary),
    ),
    ExtendSelectionByCharacterIntent: _overridable(
      _SelectAction<ExtendSelectionByCharacterIntent>(
        this,
        _characterBoundary,
        _beyondBoundary,
        ignoreNonCollapsed: false,
      ),
    ),
    ExtendSelectionToNextWordBoundaryIntent: _overridable(
      _SelectAction<ExtendSelectionToNextWordBoundaryIntent>(
        this,
        _wordBoundary,
        _beyondBoundary,
      ),
    ),
    ExtendSelectionToNextParagraphBoundaryIntent: _overridable(
      _SelectAction<ExtendSelectionToNextParagraphBoundaryIntent>(
        this,
        _paragraphBoundary,
        _beyondBoundary,
      ),
    ),
    ExtendSelectionToLineBreakIntent: _overridable(
      _SelectAction<ExtendSelectionToLineBreakIntent>(
        this,
        _lineBreak,
        _toBoundary,
      ),
    ),
    ExtendSelectionVerticallyToAdjacentLineIntent: _overridable(
      _VerticalAction<ExtendSelectionVerticallyToAdjacentLineIntent>(this),
    ),
    ExtendSelectionVerticallyToAdjacentPageIntent: _overridable(
      _VerticalAction<ExtendSelectionVerticallyToAdjacentPageIntent>(this),
    ),
    ExtendSelectionToNextParagraphBoundaryOrCaretLocationIntent: _overridable(
      _SelectAction<
        ExtendSelectionToNextParagraphBoundaryOrCaretLocationIntent
      >(this, _paragraphBoundary, _beyondBoundary),
    ),
    ExtendSelectionToDocumentBoundaryIntent: _overridable(
      _SelectAction<ExtendSelectionToDocumentBoundaryIntent>(
        this,
        _documentBoundary,
        _beyondBoundary,
      ),
    ),
    ExtendSelectionToNextWordBoundaryOrCaretLocationIntent: _overridable(
      _SelectAction<ExtendSelectionToNextWordBoundaryOrCaretLocationIntent>(
        this,
        _wordBoundary,
        _beyondBoundary,
      ),
    ),
    ExpandSelectionToLineBreakIntent: _overridable(
      _SelectAction<ExpandSelectionToLineBreakIntent>(
        this,
        _lineBreak,
        _toBoundary,
        expand: true,
      ),
    ),
    ExpandSelectionToDocumentBoundaryIntent: _overridable(
      _SelectAction<ExpandSelectionToDocumentBoundaryIntent>(
        this,
        _documentBoundary,
        _toBoundary,
        expand: true,
        extentAtIndex: true,
      ),
    ),
    ScrollToDocumentBoundaryIntent: _overridable(
      CallbackAction<ScrollToDocumentBoundaryIntent>(
        onInvoke: (intent) => bringIntoView(
          TextPosition(offset: intent.forward ? _text.length : 0),
        ),
      ),
    ),
    ScrollIntent: CallbackAction<ScrollIntent>(onInvoke: _scroll),
    SelectAllTextIntent: _overridable(
      CallbackAction<SelectAllTextIntent>(
        onInvoke: (intent) => selectAll(intent.cause),
      ),
    ),
    CopySelectionTextIntent: _overridable(
      CallbackAction<CopySelectionTextIntent>(
        onInvoke: (intent) => intent.collapseSelection
            ? cutSelection(intent.cause)
            : copySelection(intent.cause),
      ),
    ),
    PasteTextIntent: _overridable(
      CallbackAction<PasteTextIntent>(
        onInvoke: (intent) => pasteText(intent.cause),
      ),
    ),
    TransposeCharactersIntent: _overridable(
      CallbackAction<TransposeCharactersIntent>(onInvoke: _transposeCharacters),
    ),
  };

  @override
  Widget build(BuildContext context) {
    final spans = _controller.spansIn(
      context,
      widget.style,
      composing: _composing ? _value.composing : null,
    );
    final adjust = widget.adjustSpan;
    _spansIn = adjust == null
        ? spans
        : (start, end) => adjust(start, end, spans(start, end));
    final scrollbar = ScrollbarTheme.of(context);
    layout
      ..sideBarColor =
          scrollbar.thumbColor?.resolve(const {}) ??
          Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.4)
      ..sideBarThickness = scrollbar.thickness?.resolve(const {}) ?? 4
      ..columnWidth = widget.columnWidth
      ..bleed = widget.bleed
      ..trailingOf = widget.trailingOf
      ..selectionOf = widget.selectionOf
      ..selectionClipOf = widget.selectionClipOf
      ..handleAt = widget.handleAt
      ..caretAt = widget.caretAt
      ..restyled();
    final theme = Theme.of(context);
    final selectionStyle = DefaultSelectionStyle.of(context);
    final apple = _apple;
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    _cursorColor =
        widget.cursorColor ??
        selectionStyle.cursorColor ??
        theme.colorScheme.primary;
    _selectionColor =
        selectionStyle.selectionColor ??
        theme.colorScheme.primary.withValues(alpha: 0.4);
    _ghostColor = theme.brightness == Brightness.dark
        ? CupertinoColors.inactiveGray.darkColor
        : CupertinoColors.inactiveGray.color;
    _caret = (
      width: widget.cursorWidth,
      height: widget.cursorHeight,
      radius: widget.cursorRadius ?? (apple ? const Radius.circular(2) : null),
      offset: apple ? Offset(-2 / pixelRatio, 0) : Offset.zero,
      aboveText: apple,
      pixelRatio: pixelRatio,
    );
    _mark();
    return Actions(
      actions: _actions,
      child: UndoHistory<TextEditingValue>(
        value: _controller,
        controller: widget.undoController,
        focusNode: widget.focusNode,
        onTriggered: _undoOrRedo,
        shouldChangeUndoStack: (oldValue, newValue) {
          if (!newValue.selection.isValid) return false;
          if (oldValue == null) return true;
          if (defaultTargetPlatform != TargetPlatform.android &&
              !_value.composing.isCollapsed) {
            return false;
          }
          return oldValue.text != newValue.text ||
              oldValue.composing != newValue.composing;
        },
        undoStackModifier: (value) =>
            defaultTargetPlatform == TargetPlatform.android
            ? value.copyWith(composing: TextRange.empty)
            : value,
        child: Focus(
          focusNode: widget.focusNode,
          autofocus: widget.autofocus,
          includeSemantics: false,
          child: _semantics(
            TextFieldTapRegion(
              onTapOutside: widget.focusNode.hasFocus ? _tappedOutside : null,
              child: MouseRegion(
                cursor: widget.mouseCursor,
                onHover: (event) => layout.hoverSideways(event.position),
                onExit: (_) => layout.hoverSideways(null),
                child: CompositedTransformTarget(
                  link: _toolbarLink,
                  child: RawGestureDetector(
                    gestures: _sidewaysGestures,
                    child: Listener(
                      onPointerSignal: _sidewaysSignal,
                      child: _scrollBar(
                        _gestures.build(
                          child: CustomPaint(
                            foregroundPainter: _FloatingCaretPainter(
                              rect: _floatingRect,
                              color: _cursorColor.withValues(
                                alpha: _cursorColor.a * 0.75,
                              ),
                            ),
                            child: ClipRect(
                              clipper: _RowsClip(widget.bleed),
                              child: NotificationListener<ScrollNotification>(
                                onNotification: _liftToolbar,
                                child: CustomScrollView(
                                  clipBehavior: Clip.none,
                                  scrollCacheExtent: ScrollCacheExtent.pixels(
                                    RenderAbstractViewport.defaultCacheExtent +
                                        math.max(
                                          widget.bleed.top,
                                          widget.bleed.bottom,
                                        ),
                                  ),
                                  controller: widget.scrollController,
                                  scrollBehavior:
                                      ScrollConfiguration.of(context).copyWith(
                                        overscroll: false,
                                        scrollbars: false,
                                      ),
                                  slivers: [
                                    NoteSliver(layout: layout),
                                    SliverLayoutBuilder(
                                      builder: (context, constraints) =>
                                          SliverToBoxAdapter(
                                            child: SizedBox(
                                              height: _roomBelow(
                                                constraints
                                                    .viewportMainAxisExtent,
                                              ),
                                            ),
                                          ),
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
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The scroll bar a computer shows, over the field's gestures and not
  /// under them, so a press held on it doesn't move the caret and let go of
  /// the words selected.
  Widget _scrollBar(Widget child) =>
      ScrollConfiguration.of(context).buildScrollbar(
        context,
        child,
        ScrollableDetails.vertical(controller: widget.scrollController),
      );

  /// A finger's or a trackpad's sideways drag over a code block that runs
  /// past the column scrolls it, and so does a mouse dragging its
  /// scrollbar; a mouse dragging over the code selects, as anywhere else.
  /// The code block a finger's sideways drag scrolls.
  int? _sideDragging;

  late final Map<Type, GestureRecognizerFactory> _sidewaysGestures = {
    SidewaysDragRecognizer:
        GestureRecognizerFactoryWithHandlers<SidewaysDragRecognizer>(
          () => SidewaysDragRecognizer(
            over: (position) =>
                (_sideDragging = layout.sideBlockAt(position)) != null,
          ),
          (recognizer) => recognizer
            ..onUpdate = (details) {
              if (_sideDragging case final block?) {
                layout.scrollSideways(block, -details.delta.dx);
              }
            },
        ),
    _SideBarDrag: GestureRecognizerFactoryWithHandlers<_SideBarDrag>(
      () => _SideBarDrag(layout: () => layout),
      (_) {},
    ),
  };
}

/// The floating caret, drawn over the note.
class _FloatingCaretPainter extends CustomPainter {
  _FloatingCaretPainter({required this.rect, required this.color})
    : super(repaint: rect);

  final ValueListenable<Rect?> rect;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = this.rect.value;
    if (rect == null) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(1)),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_FloatingCaretPainter oldDelegate) =>
      oldDelegate.rect != rect || oldDelegate.color != color;
}

/// A mouse pressed on a code block's scrollbar: it takes the press at once,
/// before the selection can, and scrolls the block as it moves.
class _SideBarDrag extends OneSequenceGestureRecognizer {
  _SideBarDrag({required this.layout})
    : super(supportedDevices: const {PointerDeviceKind.mouse});

  final NoteLayout Function() layout;
  ({int block, double ratio})? _bar;

  @override
  bool isPointerAllowed(PointerDownEvent event) {
    if (event.buttons != kPrimaryButton) return false;
    _bar = layout().sideBarAt(event.position);
    return _bar != null && super.isPointerAllowed(event);
  }

  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
    layout().sideDragged = _bar?.block;
  }

  @override
  void handleEvent(PointerEvent event) {
    final bar = _bar;
    if (bar == null) return;
    if (event is PointerMoveEvent) {
      layout().scrollSideways(bar.block, event.localDelta.dx * bar.ratio);
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      _end();
      stopTrackingPointer(event.pointer);
    }
  }

  void _end() {
    _bar = null;
    layout().sideDragged = null;
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void rejectGesture(int pointer) {
    _end();
    super.rejectGesture(pointer);
  }

  @override
  String get debugDescription => 'code block scrollbar drag';
}

/// Over the bleed above or below a [NoteField]'s box, where its lines go on
/// showing under the row and the bar at the page's foot: a click, a tap or a
/// drag on one of those lines is the field's, as it is in its box. Elsewhere
/// in the bleed it takes nothing.
class NoteFieldBleed extends StatefulWidget {
  const NoteFieldBleed({super.key, required this.field, required this.around});

  final GlobalKey<NoteFieldState> field;

  /// What the page around the field hears of a pointer over its lines.
  final Widget Function(Widget child) around;

  @override
  State<NoteFieldBleed> createState() => _NoteFieldBleedState();
}

class _NoteFieldBleedState extends State<NoteFieldBleed> {
  @override
  Widget build(BuildContext context) {
    final field = widget.field.currentState;
    if (field == null) {
      // The field is built after this on the first frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
      return const SizedBox.shrink();
    }
    return _OverLines(
      field: field,
      child: widget.around(
        MouseRegion(
          cursor: field.widget.mouseCursor,
          child: field._gestures.build(child: const SizedBox.expand()),
        ),
      ),
    );
  }
}

class _OverLines extends SingleChildRenderObjectWidget {
  const _OverLines({required this.field, super.child});

  final NoteFieldState field;

  @override
  _RenderOverLines createRenderObject(BuildContext context) =>
      _RenderOverLines(field);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderOverLines renderObject,
  ) => renderObject.field = field;
}

class _RenderOverLines extends RenderProxyBox {
  _RenderOverLines(this.field);

  NoteFieldState field;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) =>
      field.showsLineAt(localToGlobal(position)) &&
      super.hitTest(result, position: position);
}

/// Cuts the lines off where the field ends above and below, and lets them
/// reach past its sides: a table wider than the column reaches into the
/// margin, and so does the selection over it.
class _RowsClip extends CustomClipper<Rect> {
  const _RowsClip(this.bleed);

  final EdgeInsets bleed;

  @override
  Rect getClip(Size size) => Rect.fromLTRB(
    -size.width,
    -bleed.top,
    size.width * 2,
    size.height + bleed.bottom,
  );

  @override
  bool shouldReclip(_RowsClip oldClipper) => bleed != oldClipper.bleed;
}

/// The field's own node in the semantics tree, described afresh with every
/// build. The [Semantics] widget can't carry a text selection.
class _FieldSemantics extends SingleChildRenderObjectWidget {
  const _FieldSemantics({required this.describe, required super.child});

  final void Function(SemanticsConfiguration config) describe;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderFieldSemantics(describe);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderFieldSemantics renderObject,
  ) => renderObject.describe = describe;
}

class _RenderFieldSemantics extends RenderProxyBox {
  _RenderFieldSemantics(this._describe);

  void Function(SemanticsConfiguration config) _describe;
  set describe(void Function(SemanticsConfiguration config) value) {
    _describe = value;
    markNeedsSemanticsUpdate();
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config.isSemanticBoundary = true;
    _describe(config);
  }
}

/// Moves the caret, or extends the selection, a row or a page up or down,
/// keeping to the distance from the left that a run of such moves began at.
class _VerticalAction<T extends DirectionalCaretMovementIntent>
    extends ContextAction<T> {
  _VerticalAction(this.state);

  final NoteFieldState state;

  @override
  void invoke(T intent, [BuildContext? context]) =>
      state._moveVertically(intent, context!);

  @override
  bool get isActionEnabled => state._value.selection.isValid;
}

typedef _ApplyBoundary =
    TextPosition Function(
      TextPosition extent,
      bool forward,
      TextBoundary boundary,
    );

/// Deletes the selection, or from the caret to the next boundary.
class _DeleteAction<T extends DirectionalTextEditingIntent>
    extends ContextAction<T> {
  _DeleteAction(this.state, this.boundary, this.apply);

  final NoteFieldState state;
  final TextBoundary Function() boundary;
  final _ApplyBoundary apply;

  @override
  Object? invoke(T intent, [BuildContext? context]) {
    final value = state._value;
    final selection = value.selection;
    final characters = state._characterBoundary();
    if (!selection.isCollapsed) {
      return Actions.invoke(
        context!,
        ReplaceTextIntent(
          value,
          '',
          TextRange(
            start:
                characters.getLeadingTextBoundaryAt(selection.start) ??
                value.text.length,
            end: characters.getTrailingTextBoundaryAt(selection.end - 1) ?? 0,
          ),
          SelectionChangedCause.keyboard,
        ),
      );
    }
    final target = apply(selection.base, intent.forward, boundary()).offset;
    return Actions.invoke(
      context!,
      ReplaceTextIntent(
        value,
        '',
        TextSelection(
          baseOffset: intent.forward
              ? characters.getLeadingTextBoundaryAt(selection.baseOffset) ??
                    value.text.length
              : characters.getTrailingTextBoundaryAt(
                      selection.baseOffset - 1,
                    ) ??
                    0,
          extentOffset: target,
        ),
        SelectionChangedCause.keyboard,
      ),
    );
  }

  @override
  bool get isActionEnabled =>
      !state.widget.readOnly && state._value.selection.isValid;
}

/// Moves the caret, or extends or expands the selection, to the next
/// boundary.
class _SelectAction<T extends DirectionalCaretMovementIntent>
    extends ContextAction<T> {
  _SelectAction(
    this.state,
    this.boundary,
    this.apply, {
    this.ignoreNonCollapsed = true,
    this.expand = false,
    this.extentAtIndex = false,
  });

  final NoteFieldState state;
  final TextBoundary Function() boundary;
  final _ApplyBoundary apply;
  final bool ignoreNonCollapsed;
  final bool expand;
  final bool extentAtIndex;

  bool _atWrapUpstream(TextPosition position) {
    final end = TextPosition(
      offset: state.getLineAtOffset(position).end,
      affinity: TextAffinity.upstream,
    );
    return end == position &&
        end.offset != state._text.length &&
        state._text.codeUnitAt(position.offset) != 0x0A;
  }

  bool _atWrapDownstream(TextPosition position) {
    final start = TextPosition(offset: state.getLineAtOffset(position).start);
    return start == position &&
        start.offset != 0 &&
        state._text.codeUnitAt(position.offset - 1) != 0x0A;
  }

  @override
  Object? invoke(T intent, [BuildContext? context]) {
    final value = state._value;
    final selection = value.selection;
    final collapse = intent.collapseSelection;
    if (!selection.isCollapsed && !ignoreNonCollapsed && collapse) {
      return Actions.invoke(
        context!,
        UpdateSelectionIntent(
          value,
          TextSelection.collapsed(
            offset: intent.forward ? selection.end : selection.start,
          ),
          SelectionChangedCause.keyboard,
        ),
      );
    }
    var extent = selection.extent;
    if (intent.continuesAtWrap) {
      if (intent.forward && _atWrapUpstream(extent)) {
        extent = TextPosition(offset: extent.offset);
      } else if (!intent.forward && _atWrapDownstream(extent)) {
        extent = TextPosition(
          offset: extent.offset,
          affinity: TextAffinity.upstream,
        );
      }
    }
    final targetBase =
        expand &&
        (intent.forward
            ? selection.baseOffset > selection.extentOffset
            : selection.baseOffset < selection.extentOffset);
    final next = apply(
      targetBase ? selection.base : extent,
      intent.forward,
      boundary(),
    );
    final moved = collapse || (!expand && next.offset == selection.baseOffset)
        ? TextSelection.fromPosition(next)
        : expand
        ? selection.expandTo(next, extentAtIndex || selection.isCollapsed)
        : selection.extendTo(next);
    final reversed =
        intent.collapseAtReversal &&
        (selection.baseOffset - selection.extentOffset) *
                (selection.baseOffset - moved.extentOffset) <
            0;
    return Actions.invoke(
      context!,
      UpdateSelectionIntent(
        value,
        reversed ? TextSelection.fromPosition(selection.base) : moved,
        SelectionChangedCause.keyboard,
      ),
    );
  }

  @override
  bool get isActionEnabled => state._value.selection.isValid;
}

/// Words by the rules of the paragraph they are laid out in, and across a
/// line break as a whole paragraph of the note would take them.
class _NoteWordBoundary extends TextBoundary {
  _NoteWordBoundary(this.state);

  final NoteFieldState state;

  /// What [find] finds at [offset] among the words of the note's lines
  /// around it, laid out as one paragraph.
  int? _around(int offset, int? Function(TextBoundary words, int at) find) {
    final lines = state._lines;
    final line = lines.lineAt(offset);
    final first = math.max(0, line - 1);
    final last = math.min(lines.length - 1, line + 1);
    final start = lines.startOf(first);
    final painter = TextPainter(
      text: TextSpan(
        text: state._text.substring(start, lines.endOf(last)),
        style: state.widget.style,
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final found = find(
      painter.wordBoundaries.moveByWordBoundary,
      offset - start,
    );
    painter.dispose();
    return found == null ? null : found + start;
  }

  @override
  int? getLeadingTextBoundaryAt(int position) => position < 0
      ? null
      : _around(position, (words, at) => words.getLeadingTextBoundaryAt(at));

  @override
  int? getTrailingTextBoundaryAt(int position) => position >= state._text.length
      ? null
      : _around(position, (words, at) => words.getTrailingTextBoundaryAt(at));
}

/// The caret's opacity through each second of its blink on iOS: UIKit's
/// key frames, as [EditableText] has them.
class _CaretBlink extends Simulation {
  static const _frames = [
    (time: 0.0, opacity: 1.0),
    (time: 0.5, opacity: 1.0),
    (time: 0.5375, opacity: 0.75),
    (time: 0.575, opacity: 0.5),
    (time: 0.6125, opacity: 0.25),
    (time: 0.65, opacity: 0.0),
    (time: 0.85, opacity: 0.0),
    (time: 0.8875, opacity: 0.25),
    (time: 0.925, opacity: 0.5),
    (time: 0.9625, opacity: 0.75),
    (time: 1.0, opacity: 1.0),
  ];

  @override
  double x(double time) => _frames
      .lastWhere((frame) => frame.time <= time, orElse: () => _frames.first)
      .opacity;

  @override
  double dx(double time) => 0;

  @override
  bool isDone(double time) => time >= 1;
}

bool _isLowSurrogate(int unit) => unit & 0xFC00 == 0xDC00;

/// Where the caret goes when undo or redo turns [from] into [to]: after the
/// text the step brings back, or where the text it takes away was, rather
/// than wherever it stood when [to] was recorded. A step that keeps the
/// text's length, such as ticking a box, leaves the caret where it is.
TextSelection _caretAfterStep(TextEditingValue from, TextEditingValue to) {
  final before = from.text;
  final after = to.text;
  if (before == after) return to.selection;
  if (before.length == after.length && from.selection.isValid) {
    return from.selection;
  }
  final shorter = math.min(before.length, after.length);
  var start = 0;
  while (start < shorter &&
      before.codeUnitAt(start) == after.codeUnitAt(start)) {
    start++;
  }
  var end = 0;
  while (end < shorter - start &&
      before.codeUnitAt(before.length - 1 - end) ==
          after.codeUnitAt(after.length - 1 - end)) {
    end++;
  }
  var offset = after.length - end;
  if (offset > 0 &&
      offset < after.length &&
      _isLowSurrogate(after.codeUnitAt(offset))) {
    offset++;
  }
  return TextSelection.collapsed(offset: offset);
}
