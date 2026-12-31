import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/kapy_ai.dart';
import '../../ai/page_suggestions.dart';
import '../../audio/dictation.dart';
import '../../core/phone_keyboard.dart';
import '../../core/popup_keyboard.dart';
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../../recaps/recap_period.dart';
import '../dictation_button.dart';
import '../editor/editor_context_menu.dart';
import '../fading_scroll.dart';
import '../floating_glass.dart';
import '../keycap.dart';
import '../touch_reach.dart';
import 'kapy_ai_attach.dart';
import 'kapy_ai_parts.dart';
import 'kapy_ai_picker.dart';
import 'kapy_ai_quick.dart';
import 'kapy_ai_talk.dart';

/// What the ask bar's box was closed with, for the page under it to carry
/// out once the box and the keyboard have gone.
sealed class KapyAskOutcome {
  const KapyAskOutcome();
}

/// A question for Kapy AI: typed and sent, a suggestion, or the Ask row.
class KapyAskQuestion extends KapyAskOutcome {
  const KapyAskQuestion(
    this.text, {
    this.onScreen,
    this.pick,
    this.period,
    this.attached = const [],
  });

  final String text;

  /// The note open behind the box, which nothing tags.
  final String? onScreen;

  /// The note a suggestion is about, read as one picked with @ is.
  final String? pick;
  final RecapPeriod? period;
  final List<KapyAttachment> attached;
}

/// Chats, above the open bar.
class KapyAskChats extends KapyAskOutcome {
  const KapyAskChats();
}

/// Talk, in Ask's slot while nothing is typed: a talk with Kapy, about the
/// note open behind the box when there is one.
class KapyAskTalk extends KapyAskOutcome {
  const KapyAskTalk({this.noteId});

  final String? noteId;
}

/// View on Notes, Filter on Tasks: the page's own filters.
class KapyAskView extends KapyAskOutcome {
  const KapyAskView();
}

/// A match picked from what typing found, as the page's matches named it,
/// with the words that found it.
class KapyAskPicked extends KapyAskOutcome {
  const KapyAskPicked(this.choice, {this.typed = ''});
  final Object choice;
  final String typed;
}

/// How the matches listed in the box and the box reach each other: what
/// return picks while Kapy AI is off, the matches' first row, and the Ask
/// row's asking, which takes the box's attached files with it.
class KapyAskMatches {
  VoidCallback? pickFirst;
  VoidCallback? ask;
}

/// Builds what typing finds, from [field], listed nearest the box last, with
/// [pick] closing the box on a match.
typedef KapyAskMatchesBuilder =
    Widget Function(
      BuildContext context,
      TextEditingController field,
      KapyAskMatches matches,
      ValueChanged<Object> pick,
    );

/// What the bar says: the magnifier's words with Kapy AI, or search alone
/// without it, and shorter where the whole doesn't fit.
String kapyAskWords({required bool asks, required bool short}) => asks
    ? (short ? 'Search or ask' : 'Search or ask Kapy')
    : (short ? 'Search' : 'Search notes, tasks and events');

/// The bar on every phone tab, over the tabs (KAP-1000, B1): quiet glass with
/// the magnifier, its words, and [end], the mic, at the end. A tap anywhere
/// but [end] opens the box.
class KapyAskBar extends StatelessWidget {
  const KapyAskBar({
    super.key,
    required this.asks,
    required this.onOpen,
    this.end,
    this.unread = false,
  });

  /// Whether Kapy AI can be asked; without it the bar only searches.
  final bool asks;

  /// Whether an answer was put away before it was read: a dot on the
  /// magnifier until it is opened again.
  final bool unread;
  final VoidCallback onOpen;

  /// What ends the bar, the mic, kept as one slot so it can change alone.
  final Widget? end;

  static const double height = 48;

  static TextStyle wordsStyle(Color color) => TextRole.row.inColor(
    color,
    weight: AppWeight.regular,
    line: 20,
    touch: true,
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final end = this.end;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: FloatingGlass(
        key: const ValueKey('kapy-ask-bar'),
        role: GlassRole.bar,
        look: GlassLook.of(context),
        child: Material(
          type: MaterialType.transparency,
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  button: true,
                  label: unread
                      ? 'Answer waiting'
                      : kapyAskWords(asks: asks, short: false),
                  excludeSemantics: true,
                  onTap: onOpen,
                  child: GestureDetector(
                    key: const ValueKey('kapy-ask-bar-open'),
                    behavior: HitTestBehavior.opaque,
                    onTap: onOpen,
                    // The whole height of the bar is the target, not only
                    // its line of words.
                    child: Container(
                      constraints: const BoxConstraints(minHeight: height),
                      alignment: Alignment.centerLeft,
                      padding: EdgeInsets.only(
                        left: 16,
                        right: end == null ? 16 : 10,
                      ),
                      child: Row(
                        spacing: 10,
                        children: [
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              KapyIcon(
                                KapyIcons.searchRounded,
                                size: 18,
                                color: palette.textSecondary,
                              ),
                              if (unread)
                                Positioned(
                                  top: -2,
                                  right: -3,
                                  child: Container(
                                    key: const ValueKey('kapy-ask-bar-dot'),
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: palette.textPrimary,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          Expanded(
                            child: _Words(
                              asks: asks,
                              style: wordsStyle(palette.textTertiary),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (end != null)
                Padding(padding: const EdgeInsets.only(right: 6), child: end),
            ],
          ),
        ),
      ),
    );
  }
}

/// The bar at the foot of a computer's or a tablet's page (KAP-1008, step
/// 4): quiet glass with the magnifier, its words and, with a keyboard, the
/// chord that opens it too. A click anywhere on it opens ⌘K, where Tab asks
/// Kapy.
class KapyPageBar extends StatelessWidget {
  const KapyPageBar({
    super.key,
    required this.asks,
    required this.onOpen,
    this.shortcut,
  });

  /// Whether Kapy AI can be asked; without it the bar only searches.
  final bool asks;
  final VoidCallback onOpen;

  /// The chord that opens it, as the keycap prints it. Null leaves the
  /// keycap out, as on a tablet without a keyboard.
  final String? shortcut;

  static const double height = 40;

  /// As wide as a note's writing at most, as the boards draw it.
  static const double maxWidth = 680;

  /// From the page's foot and its sides.
  static const double margin = 16;

  /// The narrowest page the bar stands on, its margins included.
  static const double leastWidth = 240;

  /// The largest text the bar grows to.
  static const double maxTextScale = 1.3;

  static TextStyle wordsStyle(Color color) =>
      TextRole.row.inColor(color, weight: AppWeight.regular, touch: false);

  /// How much of the page's foot the bar covers, with the gap above it that
  /// the last line keeps, at the reader's text size.
  static double roomOf(BuildContext context) {
    final scale = MediaQuery.textScalerOf(
      context,
    ).clamp(maxScaleFactor: maxTextScale);
    return margin + math.max(height, scale.scale(18) + 22) + 12;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final shortcut = this.shortcut;
    final words = kapyAskWords(asks: asks, short: false);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: maxTextScale,
      child: Tooltip(
        message: shortcut == null ? words : '$words  $shortcut',
        excludeFromSemantics: true,
        child: FloatingGlass(
          key: const ValueKey('kapy-page-bar'),
          role: GlassRole.bar,
          look: GlassLook.of(context),
          radius: AppRadii.surface,
          child: Material(
            type: MaterialType.transparency,
            child: Semantics(
              button: true,
              label: words,
              hint: shortcut,
              excludeSemantics: true,
              onTap: onOpen,
              child: InkWell(
                key: const ValueKey('kapy-page-bar-open'),
                borderRadius: BorderRadius.circular(AppRadii.surface),
                mouseCursor: SystemMouseCursors.click,
                onTap: onOpen,
                child: Container(
                  constraints: const BoxConstraints(minHeight: height),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: LayoutBuilder(
                    builder: (context, box) {
                      // The chord gives way before the words do.
                      final painter = TextPainter(
                        text: TextSpan(
                          text: words,
                          style: wordsStyle(palette.textTertiary),
                        ),
                        textDirection: Directionality.of(context),
                        textScaler: MediaQuery.textScalerOf(context),
                        maxLines: 1,
                      )..layout();
                      final keycap =
                          shortcut != null &&
                          16 +
                                  10 +
                                  painter.width +
                                  10 +
                                  Keycap.widthOf(
                                    context,
                                    shortcut,
                                    plain: true,
                                  ) <=
                              box.maxWidth;
                      painter.dispose();
                      return Row(
                        spacing: 10,
                        children: [
                          KapyIcon(
                            KapyIcons.searchRounded,
                            size: 16,
                            color: palette.textSecondary,
                          ),
                          Expanded(
                            child: _Words(
                              asks: asks,
                              style: wordsStyle(palette.textTertiary),
                            ),
                          ),
                          if (keycap)
                            Keycap(
                              shortcut,
                              key: const ValueKey('kapy-page-bar-keycap'),
                              plain: true,
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The page's soft edge over its foot, under [KapyPageBar], which a note
/// slides beneath as it scrolls (Liquid Glass's scroll edge): the colour of
/// what it lies on, solid behind the bar's lower part, then fading to
/// nothing where a note's last line stands at rest. The page's colour,
/// and over a pane of its own colour, a [KapyBarGround], that pane's. The
/// same on glass and on the solid looks.
class KapyBarEdge extends LeafRenderObjectWidget {
  const KapyBarEdge({super.key, required this.grounds});

  /// The panes it lies across, from the page's [KapyBarScope].
  final KapyBarAsides grounds;

  /// How much of the edge, from the bottom, is the colour at full strength.
  static const double solid = 0.4;

  @override
  RenderObject createRenderObject(BuildContext context) => RenderKapyBarEdge(
    grounds,
    context.palette.paperColor,
    KapyPageBar.roomOf(context),
  );

  @override
  void updateRenderObject(
    BuildContext context,
    RenderKapyBarEdge renderObject,
  ) {
    renderObject
      ..grounds = grounds
      ..paper = context.palette.paperColor
      ..height = KapyPageBar.roomOf(context);
  }
}

class RenderKapyBarEdge extends RenderBox {
  RenderKapyBarEdge(this._grounds, this._paper, this._height);

  KapyBarAsides _grounds;
  set grounds(KapyBarAsides value) {
    if (identical(value, _grounds)) return;
    if (attached) {
      _grounds._groundsMoved.removeListener(markNeedsPaint);
      value._groundsMoved.addListener(markNeedsPaint);
    }
    _grounds = value;
    markNeedsPaint();
  }

  Color _paper;
  set paper(Color value) {
    if (value == _paper) return;
    _paper = value;
    markNeedsPaint();
  }

  double _height;
  set height(double value) {
    if (value == _height) return;
    _height = value;
    markNeedsLayout();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _grounds._groundsMoved.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _grounds._groundsMoved.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void performLayout() {
    size = constraints.constrain(Size(constraints.maxWidth, _height));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final origin = localToGlobal(Offset.zero);
    final edge = offset & size;
    // Each pane that reaches into the edge takes its colour inside its own
    // shape, rounded foot and all, the last laid there over the others;
    // the page's colour takes the rest, the margins under and beside them.
    final shapes = [
      for (final (:shape, :color) in _grounds._grounds.values)
        if (shape.outerRect.shift(offset - origin).overlaps(edge))
          (path: Path()..addRRect(shape.shift(offset - origin)), color: color),
    ];
    final canvas = context.canvas;
    void fill(Path? within, Color color) {
      canvas.save();
      if (within != null) canvas.clipPath(within);
      canvas.drawRect(
        edge,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            stops: const [0, KapyBarEdge.solid, 1],
            colors: [color, color, color.withMultipliedAlpha(0)],
          ).createShader(edge),
      );
      canvas.restore();
    }

    var rest = Path()..addRect(edge);
    for (var i = 0; i < shapes.length; i++) {
      var own = shapes[i].path;
      for (final above in shapes.skip(i + 1)) {
        own = Path.combine(PathOperation.difference, own, above.path);
      }
      rest = Path.combine(PathOperation.difference, rest, shapes[i].path);
      fill(own, shapes[i].color);
    }
    fill(shapes.isEmpty ? null : rest, _paper);
  }
}

/// A pane of its own colour standing down to the page's foot, as the
/// Calendar's day pane or a task's pane does: [KapyBarEdge] over it takes
/// [color], not the page's.
class KapyBarGround extends SingleChildRenderObjectWidget {
  const KapyBarGround({
    super.key,
    required this.color,
    this.radius = 0,
    super.child,
  });

  final Color color;

  /// The pane's corners, which the edge keeps.
  final double radius;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderKapyBarGround(KapyBarScope.maybeOf(context), color, radius);

  @override
  void updateRenderObject(
    BuildContext context,
    RenderKapyBarGround renderObject,
  ) {
    renderObject
      ..grounds = KapyBarScope.maybeOf(context)
      ..color = color
      ..radius = radius;
  }
}

class RenderKapyBarGround extends RenderProxyBox {
  RenderKapyBarGround(this._grounds, this._color, this._radius);

  KapyBarAsides? _grounds;
  set grounds(KapyBarAsides? value) {
    if (identical(value, _grounds)) return;
    _grounds?._setGround(this, null);
    _grounds = value;
    markNeedsPaint();
  }

  Color _color;
  set color(Color value) {
    if (value == _color) return;
    _color = value;
    markNeedsPaint();
  }

  double _radius;
  set radius(double value) {
    if (value == _radius) return;
    _radius = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    _grounds?._setGround(this, (
      shape: RRect.fromRectAndRadius(
        localToGlobal(Offset.zero) & size,
        Radius.circular(_radius),
      ),
      color: _color,
    ));
  }

  @override
  void detach() {
    _grounds?._setGround(this, null);
    super.detach();
  }
}

/// How much of the page's foot [KapyPageBar] covers, for what scrolls under
/// it to keep its last line, row or total clear of it. Zero where the bar
/// isn't over the page.
class KapyBarRoom extends InheritedWidget {
  const KapyBarRoom({super.key, required this.room, required super.child});

  final double room;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<KapyBarRoom>()?.room ?? 0;

  @override
  bool updateShouldNotify(KapyBarRoom old) => room != old.room;
}

/// What stands at the page's right down to its foot, by who put it there,
/// for the bar to centre on what is left of the page.
class KapyBarAsides extends ChangeNotifier {
  final _widths = <Object, double>{};

  /// The widest of them, or zero with none.
  double get width => _widths.values.fold(0.0, math.max);

  bool _gone = false;

  /// The panes of their own colour that stand down to the foot, where each
  /// was painted last, for [KapyBarEdge].
  final _grounds = <Object, ({RRect shape, Color color})>{};
  final _groundsMoved = ChangeNotifier();
  bool _groundsToTell = false;

  /// Told as a pane paints, so the edge, painted after it in the same
  /// frame or the next, finds it where it is.
  void _setGround(Object owner, ({RRect shape, Color color})? ground) {
    if (_gone || _grounds[owner] == ground) return;
    ground == null ? _grounds.remove(owner) : _grounds[owner] = ground;
    if (_groundsToTell) return;
    _groundsToTell = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _groundsToTell = false;
      if (!_gone) _groundsMoved.notifyListeners();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _set(Object owner, double? width) {
    if (_gone) return;
    final before = this.width;
    width == null ? _widths.remove(owner) : _widths[owner] = width;
    if (this.width != before) notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    _groundsMoved.dispose();
    super.dispose();
  }
}

/// Hands [KapyBarAside] the page's [KapyBarAsides].
class KapyBarScope extends InheritedWidget {
  const KapyBarScope({super.key, required this.asides, required super.child});

  final KapyBarAsides asides;

  static KapyBarAsides? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<KapyBarScope>()?.asides;

  @override
  bool updateShouldNotify(KapyBarScope old) => asides != old.asides;
}

/// A panel standing at the page's right down to its foot, as a notebook's
/// Add notes does: the bar at the page's foot keeps left of its [width]
/// while it is there.
class KapyBarAside extends StatefulWidget {
  const KapyBarAside({super.key, required this.width, required this.child});

  final double width;
  final Widget child;

  @override
  State<KapyBarAside> createState() => _KapyBarAsideState();
}

class _KapyBarAsideState extends State<KapyBarAside> {
  KapyBarAsides? _asides;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final asides = KapyBarScope.maybeOf(context);
    if (asides != _asides) _say(null);
    _asides = asides;
    _say(widget.width);
  }

  @override
  void didUpdateWidget(KapyBarAside old) {
    super.didUpdateWidget(old);
    if (old.width != widget.width) _say(widget.width);
  }

  @override
  void dispose() {
    _say(null);
    super.dispose();
  }

  /// After the frame, since the bar is built beside this, not under it.
  void _say(double? width) {
    final asides = _asides;
    if (asides == null) return;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => asides._set(this, width),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The bar's words, the shorter ones where the whole would be cut.
class _Words extends StatelessWidget {
  const _Words({required this.asks, required this.style});

  final bool asks;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final whole = kapyAskWords(asks: asks, short: false);
        final painter = TextPainter(
          text: TextSpan(text: whole, style: style),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        final fits = painter.width <= constraints.maxWidth;
        painter.dispose();
        return Text(
          fits ? whole : kapyAskWords(asks: asks, short: true),
          key: const ValueKey('kapy-ask-bar-words'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        );
      },
    );
  }
}

/// A note's way to Kapy while it is read (B4): a small glass pill at the
/// page's foot, Ask about this note and the mic, which opens the box with the
/// note attached. It goes while the keyboard is up, where the format bar's
/// first button does the same.
class KapyNotePill extends StatelessWidget {
  const KapyNotePill({super.key, required this.onAsk, this.onListen});

  final VoidCallback onAsk;

  /// The mic: the box, about the note, listening. Null leaves it off.
  final VoidCallback? onListen;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final onListen = this.onListen;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: SizedBox(
        height: 44,
        child: FloatingGlass(
          key: const ValueKey('kapy-note-pill'),
          role: GlassRole.bar,
          look: GlassLook.of(context),
          child: Material(
            type: MaterialType.transparency,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  button: true,
                  label: 'Ask about this note',
                  excludeSemantics: true,
                  onTap: onAsk,
                  child: GestureDetector(
                    key: const ValueKey('kapy-note-pill-ask'),
                    behavior: HitTestBehavior.opaque,
                    onTap: onAsk,
                    child: Padding(
                      padding: EdgeInsets.only(
                        left: 16,
                        right: onListen == null ? 16 : 12,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 8,
                        children: [
                          KapyIcon(
                            KapyIcons.sparklesOutlined,
                            size: 16,
                            color: palette.textSecondary,
                          ),
                          Text(
                            'Ask about this note',
                            maxLines: 1,
                            style: TextRole.body.inColor(
                              palette.textSecondary,
                              touch: true,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (onListen != null) ...[
                  Container(width: 1, height: 20, color: palette.separator),
                  Tooltip(
                    message: 'Speak',
                    child: InkWell(
                      key: const ValueKey('kapy-note-pill-mic'),
                      customBorder: const CircleBorder(),
                      onTap: onListen,
                      child: SizedBox(
                        width: 48,
                        height: 44,
                        child: Center(
                          child: KapyIcon(
                            KapyIcons.micRounded,
                            size: 18,
                            color: palette.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// What ends the resting bar: the mic, and Call Kapy beside it when a call
/// is offered. Nothing when there is no mic: the call sits beside it.
Widget? kapyAskBarEnd({
  required bool dictate,
  required bool call,
  required VoidCallback onDictate,
  required VoidCallback onCall,
}) {
  if (!dictate) return null;
  final mic = KapyAskMic(onPressed: onDictate);
  if (!call) return mic;
  return Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 4,
    children: [
      KapyAskCall(onPressed: onCall),
      mic,
    ],
  );
}

/// Call Kapy, beside the mic. One tap starts the call the opened bar starts.
class KapyAskCall extends StatelessWidget {
  const KapyAskCall({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: 'Call Kapy',
      child: Material(
        color: palette.controlBackground,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('kapy-ask-bar-call'),
          onTap: onPressed,
          child: SizedBox.square(
            dimension: 36,
            child: Center(
              child: KapyIcon(
                KapyIcons.callOutlined,
                size: 18,
                color: palette.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The mic at the end of the bar: one tap opens the box listening.
class KapyAskMic extends StatelessWidget {
  const KapyAskMic({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Tooltip(
      message: 'Speak',
      child: Material(
        color: palette.controlBackground,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: const ValueKey('kapy-ask-bar-mic'),
          onTap: onPressed,
          child: SizedBox.square(
            dimension: 36,
            child: Center(
              child: KapyIcon(
                KapyIcons.micRounded,
                size: 18,
                color: palette.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A recap's period the box asks about: the period, and how it is named,
/// "This week" while it lasts and its label after.
typedef KapyAskPeriod = ({RecapPeriod period, String label});

/// Opens the box over the page (B1 open): what the page suggests, or what
/// typing finds, above the field, which rides the keyboard. Returns what it
/// was closed with, after it has gone; null when it was put away.
///
/// With [kapyAi] null or off the box only searches: no suggestions, no
/// Chats, no model or attaching, and return opens the first match. [listen]
/// starts the mic as it opens. [viewLabel] names the page's filters, View or
/// Filter, with none where it has none. From a note, [note] is the note open
/// behind it, which nothing tags: a question reads it first when it is about
/// it, and a change goes to it. From a recap, its [period]: the box asks
/// about it, and finds nothing until its chip is taken off. [words] are what
/// its field opens with.
Future<KapyAskOutcome?> showKapyAskBox(
  BuildContext context, {
  required KapyAi? kapyAi,
  required KapyAskMatchesBuilder matches,
  List<KapyPageSuggestion> suggestions = const [],
  String? viewLabel,
  DictationController? dictation,
  bool listen = false,
  KapyNamedNote? note,
  KapyAskPeriod? period,
  String words = '',
  Future<bool> Function()? isOffline,
  VoidCallback? onManageAccounts,
  Future<void> Function()? onUpgrade,
  KapyFilesToNote? onFilesToNote,
  ValueChanged<String>? onOpenNote,
  ValueChanged<String>? onWordsLeft,
  bool talks = false,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  return navigator.push(
    _KapyAskRoute(
      capturedThemes: InheritedTheme.capture(
        from: context,
        to: navigator.context,
      ),
      builder: (context) => KapyAskBox(
        kapyAi: kapyAi,
        matches: matches,
        suggestions: suggestions,
        viewLabel: viewLabel,
        dictation: dictation,
        listen: listen,
        note: note,
        period: period,
        words: words,
        isOffline: isOffline,
        onManageAccounts: onManageAccounts,
        onUpgrade: onUpgrade,
        onFilesToNote: onFilesToNote,
        onOpenNote: onOpenNote,
        onWordsLeft: onWordsLeft,
        talks: talks,
        onDone: (outcome) => Navigator.of(context).pop(outcome),
      ),
    ),
  );
}

/// How the box opens (B6): the bar grows into it in 280 ms on a curve that
/// doesn't overshoot, then what sits above it fades up 12 pt by 400 ms. It
/// folds away in 250 ms. Under reduce motion, a 150 ms cross-fade instead.
class _KapyAskRoute extends PopupRoute<KapyAskOutcome> {
  _KapyAskRoute({required this.builder, required this.capturedThemes})
    : super(settings: const TypingPopupSettings());

  final WidgetBuilder builder;
  final CapturedThemes capturedThemes;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => false;

  @override
  String? get barrierLabel => null;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 400);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 250);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => capturedThemes.wrap(
    _KapyAskMotion(
      animation: animation,
      child: Builder(builder: builder),
    ),
  );
}

/// Hands the box the route's animation, for its parts to move on.
class _KapyAskMotion extends InheritedWidget {
  const _KapyAskMotion({required this.animation, required super.child});

  final Animation<double> animation;

  static Animation<double> of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_KapyAskMotion>()?.animation ??
      kAlwaysCompleteAnimation;

  @override
  bool updateShouldNotify(_KapyAskMotion old) => old.animation != animation;
}

/// The box: [suggestions] or what typing finds, View or Filter beside
/// Chats, and the field with the attach, the model, the mic and send.
class KapyAskBox extends StatefulWidget {
  const KapyAskBox({
    super.key,
    required this.kapyAi,
    required this.matches,
    required this.onDone,
    this.suggestions = const [],
    this.viewLabel,
    this.dictation,
    this.listen = false,
    this.note,
    this.period,
    this.words = '',
    this.isOffline,
    this.onManageAccounts,
    this.onUpgrade,
    this.onFilesToNote,
    this.onOpenNote,
    this.onWordsLeft,
    this.talks = false,
  });

  final KapyAi? kapyAi;
  final KapyAskMatchesBuilder matches;

  /// Talk takes Ask's slot while nothing is typed: this device can talk.
  final bool talks;
  final List<KapyPageSuggestion> suggestions;
  final String? viewLabel;
  final DictationController? dictation;
  final bool listen;

  /// The note open behind the box, which questions read first when they are
  /// about it.
  final KapyNamedNote? note;

  /// From a recap's Ask Kapy AI, the period questions are about until its
  /// chip's × takes it off (B9).
  final KapyAskPeriod? period;

  /// What the field opens with: the words of a search come back to.
  final String words;

  /// Whether the phone has no connection, asked as the box opens: with Kapy
  /// AI Cloud answering, the box says so before anything is asked (B9).
  final Future<bool> Function()? isOffline;
  final VoidCallback? onManageAccounts;
  final Future<void> Function()? onUpgrade;
  final KapyFilesToNote? onFilesToNote;
  final ValueChanged<String>? onOpenNote;

  /// What the field holds as the box goes, for [words] the next time it
  /// opens: empty once they were used, by a question sent or a note opened,
  /// so only words put away unused come back.
  final ValueChanged<String>? onWordsLeft;

  /// Closes the box with what was chosen, or null to put it away.
  final ValueChanged<KapyAskOutcome?> onDone;

  @override
  State<KapyAskBox> createState() => _KapyAskBoxState();
}

class _KapyAskBoxState extends State<KapyAskBox> {
  late final _field = TextEditingController(text: widget.words);
  final _focus = FocusNode(debugLabel: 'kapy-ask-box');
  final _attachments = KapyAttachDraft();
  final _matches = KapyAskMatches();
  bool _picking = false;
  bool _done = false;
  bool _used = false;
  bool _offline = false;
  late KapyAskPeriod? _period = widget.kapyAi?.enabled ?? false
      ? widget.period
      : null;

  /// [label] inside a sentence: "today", "this week", and a date as it is
  /// written, its month and weekday keeping their capitals.
  static String _spoken(String label) =>
      label == 'Today' || label.startsWith('This ')
      ? label.toLowerCase()
      : label;

  /// Whether a chip says what the box asks about, so it finds nothing.
  bool get _about => _period != null;

  /// The note open behind the box, while Kapy AI is on.
  KapyNamedNote? get _note => _ai == null ? null : widget.note;

  KapyAi? get _ai => widget.kapyAi?.enabled ?? false ? widget.kapyAi : null;

  @override
  void initState() {
    super.initState();
    _field.addListener(_changed);
    _attachments.addListener(_changed);
    _matches.ask = () => _ask(_field.text);
    // Listening, the keyboard stays down: the words come from the mic.
    if (!widget.listen) _focus.requestFocus();
    if (_ai != null) unawaited(_checkOffline());
  }

  Future<void> _checkOffline() async {
    final offline = await widget.isOffline?.call() ?? false;
    if (offline && mounted) setState(() => _offline = true);
  }

  /// The model on this phone that answers without a connection, if any.
  static KapyModel? _deviceModel(KapyAi ai) => switch (ai.device.status) {
    DeviceModelStatus.builtIn || DeviceModelStatus.ready => ai.device.model,
    _ => null,
  };

  /// Offline with Kapy AI Cloud chosen, which cannot answer until the
  /// connection is back.
  bool _cloudOffline(KapyAi ai) =>
      _offline && ai.model.kind == KapyModelKind.cloud;

  @override
  void dispose() {
    widget.onWordsLeft?.call(_used ? '' : _field.text);
    _field.dispose();
    _focus.dispose();
    _attachments.dispose();
    super.dispose();
  }

  void _changed() => setState(() {});

  bool get _typing => _field.text.trim().isNotEmpty;

  /// Closes the box, the keyboard first, with [outcome].
  void _close([KapyAskOutcome? outcome]) {
    if (_done) return;
    _done = true;
    _used = outcome != null;
    _focus.unfocus();
    widget.onDone(outcome);
  }

  /// Return: asks Kapy whatever matches; with Kapy AI off it opens the
  /// first match instead.
  void _submit() {
    if (_ai == null) {
      _matches.pickFirst?.call();
      return;
    }
    _ask(_field.text);
  }

  void _ask(String text) {
    final question = text.trim();
    if (_ai == null ||
        (question.isEmpty && _attachments.files.isEmpty) ||
        _attachments.adding) {
      return;
    }
    _close(
      KapyAskQuestion(
        question,
        onScreen: _period == null ? _note?.id : null,
        period: _period?.period,
        attached: _attachments.take(),
      ),
    );
  }

  void _suggest(KapyPageSuggestion suggestion) => _close(
    KapyAskQuestion(
      suggestion.text,
      onScreen: _note?.id,
      pick: suggestion.noteId,
      period: suggestion.period,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final animation = _KapyAskMotion.of(context);
    final still = MediaQuery.disableAnimationsOf(context);
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    final ai = _ai;
    final grown = CurvedAnimation(
      parent: animation,
      curve: still
          ? const Interval(0, 0.375)
          : const Interval(0, 0.7, curve: Curves.easeOutCubic),
      reverseCurve: Curves.easeInCubic,
    );
    final above = CurvedAnimation(
      parent: animation,
      curve: still
          ? const Interval(0, 0.375)
          : const Interval(0.7, 1, curve: Curves.easeOut),
      reverseCurve: Curves.easeIn,
    );
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _done = true;
      },
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          key: const ValueKey('kapy-ask-box'),
          fit: StackFit.expand,
          children: [
            // The page stays, blurred and dimmed, under the box; a tap on it
            // puts the box away.
            GestureDetector(
              key: const ValueKey('kapy-ask-box-scrim'),
              behavior: HitTestBehavior.opaque,
              onTap: _close,
              child: AnimatedBuilder(
                animation: grown,
                builder: (context, _) => BackdropFilter(
                  filter: ui.ImageFilter.blur(
                    sigmaX: 14 * grown.value,
                    sigmaY: 14 * grown.value,
                  ),
                  child: ColoredBox(
                    color: palette.sidebarBackground.withValues(
                      alpha: 0.45 * grown.value,
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(
                12 + media.padding.left,
                media.padding.top + 8,
                12 + media.padding.right,
                keyboard > 0 ? keyboard + 8 : media.padding.bottom + 22,
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Flexible(
                    child: FadeTransition(
                      opacity: above,
                      child: AnimatedBuilder(
                        animation: above,
                        builder: (context, child) => Transform.translate(
                          offset: Offset(0, still ? 0 : 12 * (1 - above.value)),
                          child: child,
                        ),
                        child: _above(palette, ai),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  FadeTransition(
                    opacity: still ? grown : kAlwaysCompleteAnimation,
                    child: ScaleTransition(
                      scale: Tween(
                        begin: still ? 1.0 : 0.94,
                        end: 1.0,
                      ).animate(grown),
                      alignment: Alignment.bottomCenter,
                      child: ToastClearance(child: _box(palette, ai)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Above the field: before typing, Chats and View with what the page
  /// suggests; typing, the matches with Ask last. The model picker or the
  /// quick options for attached files, while they are up, in their place.
  Widget _above(CalcPalette palette, KapyAi? ai) {
    if (_picking && ai != null) {
      return Align(
        alignment: Alignment.bottomCenter,
        child: KapyAiPicker(
          kapyAi: ai,
          onPick: (model) {
            setState(() => _picking = false);
            ai.pickModel(model);
          },
          onUpgrade: switch (widget.onUpgrade) {
            final upgrade? => () {
              setState(() => _picking = false);
              unawaited(
                upgradeToCloud(
                  ai,
                  upgrade,
                  ai.pickModel,
                  mounted: () => mounted,
                ),
              );
            },
            null => null,
          },
          onManageAccounts: () {
            final manage = widget.onManageAccounts;
            _close();
            manage?.call();
          },
        ),
      );
    }
    if (ai != null &&
        _attachments.files.isNotEmpty &&
        !_attachments.adding &&
        !_typing) {
      return Align(
        alignment: Alignment.bottomCenter,
        child: KapyQuickOptions(
          options: kapyQuickOptions(
            _attachments.files,
            notes: widget.onFilesToNote != null,
          ),
          canAsk: !ai.answering,
          bottom: 0,
          onPick: (option) => unawaited(
            kapyUseQuickOption(
              context,
              option: option,
              kapyAi: ai,
              draft: _attachments,
              field: _field,
              focus: _focus,
              ask: _ask,
              toNote: widget.onFilesToNote,
              onOpen: (id) {
                _close();
                widget.onOpenNote?.call(id);
              },
            ),
          ),
        ),
      );
    }
    // About a note, the box only asks.
    final Widget matches = _about
        ? const SizedBox.shrink()
        : widget.matches(
            context,
            _field,
            _matches,
            (choice) => _close(KapyAskPicked(choice, typed: _field.text)),
          );
    if (_typing) return matches;
    final suggestions =
        ai == null || (_cloudOffline(ai) && _deviceModel(ai) == null)
        ? const <KapyPageSuggestion>[]
        : widget.suggestions;
    final view = widget.viewLabel;
    final chips = [
      if (ai != null)
        _Chip(
          key: const ValueKey('kapy-ask-chats'),
          icon: KapyIcons.scheduleRounded,
          label: 'Chats',
          onPressed: () => _close(const KapyAskChats()),
        ),
      if (view != null)
        _Chip(
          key: const ValueKey('kapy-ask-view'),
          icon: KapyIcons.slidersRounded,
          label: view,
          onPressed: () => _close(const KapyAskView()),
        ),
    ];
    return Column(
      mainAxisAlignment: MainAxisAlignment.end,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (chips.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: ToastClearance(child: Wrap(spacing: 8, children: chips)),
          ),
        // At large text with the keyboard up the card can be taller than
        // the room above the box: it opens at its first row and scrolls
        // there, fading where more follows. A message showing takes its room
        // above Chats and View from the card, down to one row and then all.
        if (suggestions.isNotEmpty)
          Flexible(
            child: LayoutBuilder(
              builder: (context, constraints) => ValueListenableBuilder(
                valueListenable: Toast.room,
                builder: (context, room, card) {
                  final height = math.max(0.0, constraints.maxHeight - room);
                  if (room > 0 && height < 56) return const SizedBox.shrink();
                  return ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: height),
                    child: card,
                  );
                },
                child: DecoratedBox(
                  key: const ValueKey('kapy-ask-suggestions'),
                  decoration: kapyCard(palette, radius: 20),
                  child: Material(
                    type: MaterialType.transparency,
                    borderRadius: BorderRadius.circular(20),
                    clipBehavior: Clip.antiAlias,
                    child: FadingScroll(
                      fadeKey: const ValueKey('kapy-ask-suggestions-fade'),
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Column(
                        children: [
                          for (final suggestion in suggestions)
                            _SuggestionRow(
                              suggestion: suggestion,
                              onPressed: () => _suggest(suggestion),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          )
        else if (ai == null)
          Flexible(child: matches),
      ],
    );
  }

  Widget _modelButton(KapyAi ai) => KapyAiModelButton(
    kapyAi: ai,
    open: _picking,
    fontSize: _modelFont,
    whole: true,
    onPressed: () => setState(() => _picking = !_picking),
  );

  static const double _modelFont = 13;

  /// Whether the model's name takes a line of its own: even without its icon
  /// and arrow it does not fit in what the attach button and the mic and
  /// Send, or the call button, leave the row of the box.
  bool _nameAlone(KapyAi ai, {required bool canSend}) {
    final media = MediaQuery.of(context);
    const attach = 28 + 4;
    final talks = widget.talks && !canSend && _period == null;
    final beside =
        (widget.dictation != null ? 36 + (canSend || talks ? 8 : 0) : 0) +
        (canSend || talks || widget.dictation == null ? 36 : 0);
    // The box's margins and padding, and a gap before the buttons it leaves.
    final room =
        media.size.width -
        (12 + media.padding.left) -
        (12 + media.padding.right) -
        (16 + 8) -
        attach -
        beside -
        8;
    return !KapyAiModelButton.nameFits(
      context,
      ai,
      room: room,
      fontSize: _modelFont,
    );
  }

  /// The field, then the attach, the model, the mic and send.
  Widget _box(CalcPalette palette, KapyAi? ai) {
    final canSend =
        ai != null &&
        (_typing || _attachments.files.isNotEmpty) &&
        !_attachments.adding;
    final dictation = widget.dictation;
    final nameAlone = ai != null && _nameAlone(ai, canSend: canSend);
    return GestureDetector(
      key: const ValueKey('kapy-ask-composer'),
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: _focus.requestFocus,
      child: DictationArea(
        decoration: kapyCard(palette, radius: 20),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (ai != null && _cloudOffline(ai))
                _OfflineLine(
                  onUseDevice: switch (_deviceModel(ai)) {
                    final model? => () => setState(() => ai.pickModel(model)),
                    null => null,
                  },
                ),
              if (_period case final period?)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _PeriodChip(
                      title: period.label,
                      onRemove: () => setState(() => _period = null),
                    ),
                  ),
                ),
              if (ai != null) KapyAttachChips(kapyAi: ai, draft: _attachments),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: DictationKeys(
                  dictation: dictation,
                  field: _field,
                  child: TextField(
                    key: const ValueKey('kapy-ask-field'),
                    contextMenuBuilder: kapyTextFieldMenu,
                    controller: _field,
                    focusNode: _focus,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: ai == null
                        ? TextInputAction.search
                        : TextInputAction.send,
                    onSubmitted: (_) => _submit(),
                    cursorColor: palette.accent,
                    style: TextRole.row.inColor(
                      palette.textPrimary,
                      weight: AppWeight.regular,
                      line: 22,
                      touch: true,
                    ),
                    decoration: InputDecoration.collapsed(
                      hintText: _period == null && _note != null
                          ? kapyAiHintBesideNote
                          : _period != null
                          ? 'Ask about ${_spoken(_period!.label)}'
                          : ai != null && _attachments.files.isNotEmpty
                          ? kapyAttachedLine(_attachments)
                          : kapyAskWords(asks: ai != null, short: false),
                      hintStyle: TextRole.row.inColor(
                        palette.textTertiary,
                        weight: AppWeight.regular,
                        line: 22,
                        touch: true,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              if (ai != null && nameAlone) ...[
                Align(alignment: Alignment.centerLeft, child: _modelButton(ai)),
                const SizedBox(height: 4),
              ],
              SizedBox(
                height: 36,
                child: Row(
                  children: [
                    if (ai != null) ...[
                      TouchReach(
                        reach: const EdgeInsets.all(4),
                        child: KapyAttachButton(
                          kapyAi: ai,
                          draft: _attachments,
                          iconSize: 17,
                        ),
                      ),
                      const SizedBox(width: 4),
                      if (nameAlone)
                        const Spacer()
                      else
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: _modelButton(ai),
                          ),
                        ),
                    ] else
                      const Spacer(),
                    if (dictation != null) ...[
                      DictationButton(
                        dictation: dictation,
                        field: _field,
                        focus: _focus,
                        round: true,
                        extent: 36,
                        listenAtOnce: widget.listen,
                      ),
                      if (ai != null && canSend) const SizedBox(width: 8),
                    ],
                    if (ai != null &&
                        widget.talks &&
                        !canSend &&
                        _period == null) ...[
                      if (dictation != null) const SizedBox(width: 8),
                      KapyTalkButton(
                        round: true,
                        extent: 36,
                        iconSize: 18,
                        onPressed: () {
                          if (!ai.inCall && recordingHoldsTalk(context)) return;
                          _close(KapyAskTalk(noteId: _note?.id));
                        },
                      ),
                    ] else if (ai != null && (canSend || dictation == null))
                      KeepsKeyboard(
                        child: Tooltip(
                          message: 'Ask',
                          child: Material(
                            // Send is ink: + stays the only orange (B1).
                            color: canSend
                                ? palette.textPrimary
                                : palette.controlBackground,
                            shape: const CircleBorder(),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              key: const ValueKey('kapy-ask-send'),
                              onTap: canSend ? () => _ask(_field.text) : null,
                              child: SizedBox.square(
                                dimension: 36,
                                child: Center(
                                  child: KapyIcon(
                                    KapyIcons.arrowUpRounded,
                                    size: 18,
                                    color: canSend
                                        ? palette.editorBackground
                                        : palette.textTertiary,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The recap's period the box asks about, with the × that takes it off.
class _PeriodChip extends StatelessWidget {
  const _PeriodChip({required this.title, required this.onRemove});

  final String title;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      key: const ValueKey('kapy-ask-period'),
      height: 30,
      padding: const EdgeInsets.only(left: 10),
      decoration: BoxDecoration(
        color: palette.controlBackground,
        borderRadius: BorderRadius.circular(15),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          KapyIcon(
            KapyIcons.calendarDateOutlined,
            size: 14,
            color: palette.textSecondary,
          ),
          const SizedBox(width: 6),
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 220),
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextRole.body.inColor(palette.textPrimary, touch: false),
              ),
            ),
          ),
          Semantics(
            button: true,
            label: 'Ask about all notes',
            excludeSemantics: true,
            onTap: onRemove,
            child: GestureDetector(
              key: const ValueKey('kapy-ask-period-remove'),
              behavior: HitTestBehavior.opaque,
              onTap: onRemove,
              child: SizedBox(
                width: 30,
                height: 30,
                child: Center(
                  child: KapyIcon(
                    KapyIcons.closeRounded,
                    size: 12,
                    color: palette.textSecondary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Chats, View or Filter, over the box's left edge.
class _Chip extends StatelessWidget {
  const _Chip({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final KapyIconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    // 36 tall as B1 draws it, in a 44 target to a finger, which is also
    // the one button a screen reader finds.
    return Semantics(
      button: true,
      label: label,
      onTap: onPressed,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: onPressed,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Material(
            color: palette.cardBackground,
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onPressed,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 36),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      KapyIcon(icon, size: 16, color: palette.textSecondary),
                      Text(
                        label,
                        style: TextRole.row.inColor(
                          palette.textPrimary,
                          weight: AppWeight.regular,
                          touch: false,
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
    );
  }
}

/// What a page suggests asking, as a row of chips just above its bar: on a
/// meeting's note, the questions about that meeting (board 2). Each chip
/// is one question; the row shortens its words before it ever wraps.
class KapyBarSuggestions extends StatelessWidget {
  const KapyBarSuggestions({
    super.key,
    required this.suggestions,
    required this.onPick,
  });

  final List<KapyPageSuggestion> suggestions;
  final ValueChanged<KapyPageSuggestion> onPick;

  static const double height = 28;

  /// Between the chips and the bar.
  static const double gap = 8;

  static TextStyle wordsStyle(Color color) => kapyText(13, 16, color);

  /// How much more of the page's foot the chips cover, their gap included,
  /// at the reader's text size.
  static double roomOf(BuildContext context) {
    final scale = MediaQuery.textScalerOf(
      context,
    ).clamp(maxScaleFactor: KapyPageBar.maxTextScale);
    return math.max(height, scale.scale(16) + 12) + gap;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: KapyPageBar.maxTextScale,
      child: Row(
        key: const ValueKey('kapy-bar-suggestions'),
        spacing: 6,
        children: [
          for (final suggestion in suggestions)
            Flexible(
              child: Tooltip(
                message: suggestion.text,
                excludeFromSemantics: true,
                child: FloatingGlass(
                  role: GlassRole.bar,
                  look: GlassLook.of(context),
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      key: ValueKey('kapy-bar-suggestion-${suggestion.text}'),
                      borderRadius: BorderRadius.circular(height / 2),
                      mouseCursor: SystemMouseCursors.click,
                      onTap: () => onPick(suggestion),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: (height - 16) / 2,
                        ),
                        child: Text(
                          suggestion.text,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: wordsStyle(palette.textSecondary),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// One suggestion: its mark in a soft square and its words, all one target.
class _SuggestionRow extends StatelessWidget {
  const _SuggestionRow({required this.suggestion, required this.onPressed});

  final KapyPageSuggestion suggestion;
  final VoidCallback onPressed;

  static KapyIconData _icon(KapySuggestionMark mark) => switch (mark) {
    KapySuggestionMark.tasks => KapyIcons.checklistRounded,
    KapySuggestionMark.note => KapyIcons.noteOutlined,
    KapySuggestionMark.catchUp => KapyIcons.sparklesOutlined,
    KapySuggestionMark.meeting => KapyIcons.calendarDateOutlined,
    KapySuggestionMark.day => KapyIcons.scheduleRounded,
    KapySuggestionMark.write => KapyIcons.editOutlined,
  };

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      key: ValueKey('kapy-ask-suggestion-${suggestion.text}'),
      onTap: onPressed,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            spacing: 14,
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: palette.controlBackground,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Center(
                  child: KapyIcon(
                    _icon(suggestion.mark),
                    size: 16,
                    color: palette.textSecondary,
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  suggestion.text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextRole.row.inColor(
                    palette.textPrimary,
                    weight: AppWeight.regular,
                    line: 22,
                    touch: true,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// KAPY-35 L1: offline with Kapy AI Cloud chosen, said in the box before
/// anything is asked, with today's way to the model on this phone.
class _OfflineLine extends StatelessWidget {
  const _OfflineLine({required this.onUseDevice});

  final VoidCallback? onUseDevice;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      key: const ValueKey('kapy-ask-offline'),
      padding: const EdgeInsets.only(right: 8, bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: KapyIcon(
              KapyIcons.wifiOffRounded,
              size: 16,
              color: palette.textSecondary,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'You’re offline. Kapy AI Cloud can answer when you’re '
                  'back.',
                  style: TextRole.row.inColor(
                    palette.textSecondary,
                    weight: AppWeight.regular,
                    line: 20,
                    touch: false,
                  ),
                ),
                if (onUseDevice case final use?)
                  Semantics(
                    button: true,
                    child: GestureDetector(
                      key: const ValueKey('kapy-ask-offline-device'),
                      behavior: HitTestBehavior.opaque,
                      onTap: use,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 44),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          widthFactor: 1,
                          child: Text(
                            'Use this device',
                            style: kapyText(
                              14,
                              20,
                              palette.textPrimary,
                              weight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
