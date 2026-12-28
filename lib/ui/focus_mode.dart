import 'dart:async';

import 'package:flutter/semantics.dart' show SemanticsService;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/escape_key.dart';
import '../core/theme.dart';
import 'compact_icon_button.dart';
import 'floating_glass.dart';
import 'keycap.dart';

/// One part of the window that Focus mode hides, brought back over the
/// note for a while, as the Dock comes back when it hides: the rail with the
/// notes list at the window's left edge, or the row over the note at its top.
///
/// It never takes the keyboard. It leaves shortly after the pointer does, at
/// Escape and as soon as the person types into the note, and stays while a
/// menu or a dialog is open over the window or the keyboard is inside it.
class EdgeReveal extends ChangeNotifier {
  EdgeReveal();

  /// How long it stays once the pointer has left it.
  static const leaveAfter = Duration(milliseconds: 300);

  bool _shown = false;

  /// Whether it is over the note now.
  bool get shown => _shown;

  /// Whether something holds it on screen past the pointer and keeps keys
  /// from sending it away: a menu or a dialog over the window.
  bool Function() holds = _never;

  /// Whether the keyboard is inside it, so what is typed is meant for it.
  bool Function() focused = _never;

  /// How far it reaches into the window from its edge, in logical pixels.
  double extent = 0;

  static bool _never() => false;

  Timer? _leaving;

  /// Brings it over the note, or keeps it there.
  void show() {
    stay();
    if (_shown) return;
    _shown = true;
    HardwareKeyboard.instance.addHandler(_onKey);
    EscapeKey.takeLast(_onEscape);
    notifyListeners();
  }

  /// Sends it away at once.
  void hide() {
    stay();
    if (!_shown) return;
    _shown = false;
    HardwareKeyboard.instance.removeHandler(_onKey);
    EscapeKey.releaseLast(_onEscape);
    notifyListeners();
  }

  /// Keeps it, if it was about to leave.
  void stay() {
    _leaving?.cancel();
    _leaving = null;
  }

  /// Sends it away after [leaveAfter], unless the pointer comes back first,
  /// or later still while something holds it.
  void leave() {
    if (!_shown || _leaving != null) return;
    _leaving = Timer(leaveAfter, () {
      _leaving = null;
      if (holds() || focused()) return leave();
      hide();
    });
  }

  /// Escape that nothing nearer the person used, such as the find bar or
  /// a field inside it, sends it away, and goes no further.
  bool _onEscape() {
    if (holds()) return false;
    hide();
    return true;
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent ||
        holds() ||
        event.logicalKey == LogicalKeyboardKey.escape) {
      return false;
    }
    final keyboard = HardwareKeyboard.instance;
    if (_modifiers.contains(event.logicalKey) ||
        keyboard.isMetaPressed ||
        keyboard.isControlPressed ||
        focused()) {
      return false;
    }
    hide();
    return false;
  }

  static final _modifiers = {
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.shiftRight,
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.metaRight,
    LogicalKeyboardKey.capsLock,
    LogicalKeyboardKey.fn,
  };

  @override
  void dispose() {
    stay();
    if (_shown) {
      HardwareKeyboard.instance.removeHandler(_onKey);
      EscapeKey.releaseLast(_onEscape);
    }
    super.dispose();
  }
}

/// A part of the window put away while only the note shows, such as the row
/// over the note, and brought back over the note by [reveal]. It fades and
/// drops in, or with Reduce Motion only fades, and takes no clicks or keys
/// while away.
class HidingPart extends StatelessWidget {
  const HidingPart({
    super.key,
    required this.hides,
    required this.reveal,
    required this.child,
  });

  /// Whether it is put away, unless [reveal] brings it back.
  final bool hides;
  final EdgeReveal reveal;
  final Widget child;

  static const duration = Duration(milliseconds: 180);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: reveal,
    builder: (context, child) {
      final shown = !hides || reveal.shown;
      final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      return IgnorePointer(
        ignoring: !shown,
        child: ExcludeFocus(
          excluding: !shown,
          child: AnimatedOpacity(
            opacity: shown ? 1 : 0,
            duration: duration,
            curve: Curves.easeOutCubic,
            child: AnimatedSlide(
              offset: shown || still ? Offset.zero : const Offset(0, -0.2),
              duration: still ? Duration.zero : duration,
              curve: Curves.easeOutCubic,
              child: child,
            ),
          ),
        ),
      );
    },
    child: child,
  );
}

/// Watches the pointer over the whole window for Focus mode: resting at
/// the left edge brings back [rail], resting at the top edge brings back
/// [row], and moving away or pressing elsewhere sends them off. A part that
/// is null stays as it is. Both wait for the rest, so a pointer only passing,
/// as on its way to a Mac's menu bar, brings nothing.
class RevealEdges extends StatefulWidget {
  const RevealEdges({
    super.key,
    this.rail,
    this.row,
    this.rowExtent = 0,
    required this.child,
  });

  final EdgeReveal? rail;
  final EdgeReveal? row;

  /// How far down the row reaches once it is back, its tabs' own row too.
  final double rowExtent;
  final Widget child;

  /// How far in from the window's left the edge that brings the rail back
  /// reaches.
  static const double edge = 10;

  /// How far down from the window's top the edge that brings the row back
  /// reaches.
  static const double topEdge = 8;

  /// How long the pointer rests at an edge before its part comes.
  static const rest = Duration(milliseconds: 200);

  /// How far past a part the pointer may stray before it starts to leave.
  static const double slack = 16;

  @override
  State<RevealEdges> createState() => _RevealEdgesState();
}

class _RevealEdgesState extends State<RevealEdges> {
  Timer? _resting;
  Timer? _restingAtTop;

  @override
  void didUpdateWidget(RevealEdges oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.rail == null) _stopResting();
    if (widget.row == null) _stopRestingAtTop();
  }

  @override
  void dispose() {
    _stopResting();
    _stopRestingAtTop();
    super.dispose();
  }

  void _stopResting() {
    _resting?.cancel();
    _resting = null;
  }

  void _stopRestingAtTop() {
    _restingAtTop?.cancel();
    _restingAtTop = null;
  }

  void _pointed(PointerEvent event) {
    final at = event.localPosition;
    final rail = widget.rail;
    final row = widget.row;
    if (rail != null) {
      if (rail.shown) {
        _stopResting();
        if (at.dx > rail.extent + RevealEdges.slack) {
          rail.leave();
        } else {
          rail.stay();
          return;
        }
      } else if (at.dx <= RevealEdges.edge) {
        _resting ??= Timer(RevealEdges.rest, () {
          _resting = null;
          if (!mounted) return;
          widget.row?.hide();
          widget.rail?.show();
        });
      } else {
        _stopResting();
      }
    }
    if (row == null) return;
    if (row.shown) {
      _stopRestingAtTop();
      at.dy > widget.rowExtent + RevealEdges.slack ? row.leave() : row.stay();
    } else if (at.dy <= RevealEdges.topEdge) {
      _restingAtTop ??= Timer(RevealEdges.rest, () {
        _restingAtTop = null;
        if (mounted) widget.row?.show();
      });
    } else {
      _stopRestingAtTop();
    }
  }

  void _left(PointerExitEvent event) {
    _stopResting();
    _stopRestingAtTop();
    widget.rail?.leave();
    widget.row?.leave();
  }

  void _pressed(PointerDownEvent event) {
    _stopResting();
    _stopRestingAtTop();
    final at = event.localPosition;
    final rail = widget.rail;
    if (rail != null && rail.shown && at.dx > rail.extent) rail.hide();
    final row = widget.row;
    if (row != null && row.shown && at.dy > widget.rowExtent) row.hide();
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _pressed,
    child: MouseRegion(
      opaque: false,
      hitTestBehavior: HitTestBehavior.translucent,
      onEnter: _pointed,
      onHover: _pointed,
      onExit: _left,
      child: widget.child,
    ),
  );
}

/// Focus mode's one tip (KAP-1032), at the foot of the page where toasts
/// show ([ToastPlace]): what Focus mode does, its [keys], and a button that
/// turns it on. In a wide page it lies flat, the words at its start and the
/// button, its keys and × at its end; where that has no room, as in a narrow
/// window or with large text, the button goes under the words. It rises into
/// place, or with Reduce Motion fades in, and goes with its ×, Escape, or the
/// button.
///
/// It takes no keyboard from the note, so typing goes on where it was; its
/// own keys turn Focus mode on, Escape closes it, Tab reaches its button and
/// ×, and a screen reader hears it once, as it comes.
class FocusTip extends StatefulWidget {
  const FocusTip({
    super.key,
    required this.keys,
    required this.onTurnOn,
    required this.onClose,
  });

  /// Focus mode's keys as a keycap prints them, or null when it has none.
  final String? keys;
  final VoidCallback onTurnOn;
  final VoidCallback onClose;

  /// The widest it grows, flat, at the text size the app is drawn at.
  static const double maxWidth = 480;

  /// The least room it lies flat in, at that text size.
  static const double flatFrom = 440;

  static const String title = 'Focus mode';
  static const String message = 'Hide everything but the note while you write.';

  @override
  State<FocusTip> createState() => _FocusTipState();
}

class _FocusTipState extends State<FocusTip>
    with SingleTickerProviderStateMixin {
  late final AnimationController _rise = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 200),
  )..forward();
  late final CurvedAnimation _risen = CurvedAnimation(
    parent: _rise,
    curve: Curves.easeOutCubic,
  );

  @override
  void initState() {
    super.initState();
    EscapeKey.takeLast(_onEscape);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final keys = widget.keys;
      SemanticsService.sendAnnouncement(
        View.of(context),
        'Tip: ${FocusTip.title}. ${FocusTip.message}'
        '${keys == null ? '' : ' $keys turns it on.'}',
        Directionality.of(context),
      );
    });
  }

  @override
  void dispose() {
    EscapeKey.releaseLast(_onEscape);
    _risen.dispose();
    _rise.dispose();
    super.dispose();
  }

  /// Escape closes it once nothing nearer the person, such as the find bar
  /// or a menu in the note, has used the press.
  bool _onEscape() {
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return false;
    widget.onClose();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final scaler = MediaQuery.textScalerOf(context);
    final keys = widget.keys;
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          FocusTip.title,
          style: TextRole.body.style(
            palette,
            weight: AppWeight.medium,
            touch: false,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          FocusTip.message,
          style: TextRole.secondary.style(palette, touch: false),
        ),
      ],
    );
    final turnOn = TextButton(
      key: const ValueKey('focus-tip-turn-on'),
      onPressed: widget.onTurnOn,
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 26),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: palette.tonalBackground,
        foregroundColor: palette.accentText,
        textStyle: TextRole.secondary.style(
          palette,
          color: palette.accentText,
          weight: AppWeight.medium,
          touch: false,
        ),
        shape: const StadiumBorder(),
      ),
      child: const Text('Turn on'),
    );
    final keycap = keys == null ? null : ExcludeSemantics(child: Keycap(keys));
    final close = CompactIconButton(
      key: const ValueKey('focus-tip-close'),
      icon: KapyIcon(
        KapyIcons.closeRounded,
        size: 14,
        color: palette.textTertiary,
      ),
      tooltip: 'Close',
      semanticLabel: 'Close tip',
      extent: 28,
      radius: AppRadii.control,
      foregroundColor: palette.textTertiary,
      onPressed: widget.onClose,
    );
    final icon = KapyIcon(
      KapyIcons.fullScreenRounded,
      size: 16,
      color: palette.textSecondary,
    );
    final card = LayoutBuilder(
      builder: (context, constraints) {
        final flat = constraints.maxWidth >= scaler.scale(FocusTip.flatFrom);
        final content = flat
            ? Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                child: Row(
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: icon,
                    ),
                    Expanded(child: words),
                    const SizedBox(width: 10),
                    turnOn,
                    if (keycap != null) ...[const SizedBox(width: 8), keycap],
                    const SizedBox(width: 4),
                    close,
                  ],
                ),
              )
            : Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 6, 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 5, right: 10),
                      child: icon,
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            words,
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [turnOn, ?keycap],
                            ),
                          ],
                        ),
                      ),
                    ),
                    close,
                  ],
                ),
              );
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: scaler.scale(FocusTip.maxWidth),
          ),
          child: FloatingGlass(
            role: GlassRole.thick,
            look: GlassLook.of(context),
            radius: 18,
            child: Material(type: MaterialType.transparency, child: content),
          ),
        );
      },
    );
    return Semantics(
      key: const ValueKey('focus-tip'),
      container: true,
      explicitChildNodes: true,
      label: 'Tip',
      child: FadeTransition(
        opacity: _risen,
        child: still
            ? card
            : SlideTransition(
                position: Tween(
                  begin: const Offset(0, 0.35),
                  end: Offset.zero,
                ).animate(_risen),
                child: card,
              ),
      ),
    );
  }
}
