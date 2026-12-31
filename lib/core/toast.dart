import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import 'app_zoom.dart';
import 'platform.dart';
import '../ui/busy_pie.dart';
import '../ui/compact_icon_button.dart';
import '../ui/floating_surface.dart';
import '../ui/regular_width.dart';
import '../ui/store_rating_scope.dart';
import 'theme.dart';

/// A small, transient confirmation that floats above the app.
///
/// Deliberately not a [SnackBar]: on desktop a full-width bar sliding up from
/// the bottom edge reads as a phone pattern, and copying a result should be
/// acknowledged as quietly as possible.
class Toast {
  const Toast._();

  static OverlayEntry? _current;
  static VoidCallback? _currentAction;
  static int _generation = 0;

  /// What the toast showing does once it goes without its action: see
  /// [show]'s onGone. A [Future] is waited on only by [giveUpUndo].
  static FutureOr<void> Function()? _whenGone;

  /// What a toast keeps clear of: above a phone's bar and its +, or the
  /// format bar over the keyboard, whichever reaches highest, and on a
  /// desktop beside the notes list and Kapy AI's panel.
  static final Set<_ToastClearanceState> _clearances = {};

  /// The height a [ToastClearance.room] opens while a toast shows: the
  /// card's own, and 8 above and below it.
  static final ValueNotifier<double> _room = ValueNotifier(0);

  static final ValueNotifier<bool> _hidden = ValueNotifier(false);

  /// Whether a toast is on screen, for what stands in a toast's place
  /// ([ToastPlace]) to wait for it and give way to it.
  static ValueListenable<bool> get up => _up;
  static final ValueNotifier<bool> _up = ValueNotifier(false);

  /// Where the toast keeps: above the highest of what it keeps clear of,
  /// such as a phone's bar or the format bar, or in the room a sheet opens
  /// for it at its foot, by that room's bottom; and on a desktop, from left
  /// to right, the page between what it keeps beside: right of one on the
  /// window's left, as the notes list is, and left of one on its right, as
  /// Kapy AI's panel and a folder's Add notes are. The list slid shut keeps
  /// it nowhere. What it keeps clear of inside what it keeps beside, as the
  /// list's Notes and Folders switch, it keeps above only where it centres
  /// on the window over it.
  static ({double clear, double? room, double left, double right}) _place(
    MediaQueryData media,
  ) {
    final width = media.size.width;
    var clear = 0.0;
    var inside = 0.0;
    var left = 0.0;
    var right = width;
    for (final clearance in _clearances) {
      final box = clearance.context.findRenderObject();
      if (box is! RenderBox || !box.hasSize || !box.attached) continue;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      if (clearance.widget.room) {
        return (clear: 0, room: rect.bottom, left: 0, right: width);
      }
      if (clearance.widget.over) {
        return (
          clear: media.size.height - rect.top + 8,
          room: null,
          left: rect.left,
          right: rect.right,
        );
      }
      if (!clearance.widget.beside) {
        final above = media.size.height - rect.top + 16;
        final outer = clearance.context
            .findAncestorStateOfType<_ToastClearanceState>();
        if (outer == null || !outer.widget.beside) {
          clear = math.max(clear, above);
        } else if (outer.context.findRenderObject() case final RenderBox list
            when list.hasSize && list.size.width > 0) {
          inside = math.max(inside, above);
        }
      } else if (AppPlatform.hasPointer && rect.width > 0) {
        if (rect.center.dx < width / 2) {
          left = math.max(left, rect.right);
        } else {
          right = math.min(right, rect.left);
        }
      }
    }
    if (right - left < _minRoomBeside) {
      return (
        clear: math.max(clear, inside),
        room: null,
        left: 0,
        right: width,
      );
    }
    return (clear: clear, room: null, left: left, right: right);
  }

  /// Hides the toast showing, its time paused, while [hidden]: a row's menu
  /// does while it is open, so the menu never sits under the toast nor uses
  /// up its Undo. A new toast shows, so a menu's own notice replaces it.
  static void hide(bool hidden) {
    _hiddenByMenu = hidden;
    _hidden.value = _hiddenByMenu || _holds > 0;
  }

  static bool _hiddenByMenu = false;

  /// Holds every toast out of sight, its time paused, from [held] true until
  /// it is let go with false, a toast that comes meanwhile too: Quick find
  /// does while it is open, as it lies where a toast would, its field at the
  /// window's foot (KAP-1049). Each comes back, its Undo still there, as
  /// the hold is let go.
  static void hold(bool held) {
    _holds = math.max(0, _holds + (held ? 1 : -1));
    _hidden.value = _hiddenByMenu || _holds > 0;
  }

  static int _holds = 0;

  /// Ends a toast whose [show] onGone is still to run, as its time running
  /// out would, and waits for that work: for the app leaving the foreground,
  /// where a phone stops drawing, and the toast's time with it, and may
  /// close the app unseen, and for a quit, which has only a moment to send
  /// a delete the toast was still holding.
  static Future<void> giveUpUndo() async {
    final whenGone = _whenGone;
    if (whenGone == null) return;
    _whenGone = null;
    _dismiss();
    await whenGone();
  }

  /// Builds the toast on screen again once the frame has laid out what it
  /// keeps clear of, which has just come or gone: a clearance changes
  /// mid-build or as it goes, too soon to rebuild anything then.
  static void _clearancesChanged() =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _current?.markNeedsBuild();
        for (final place in _places) {
          place._moved();
        }
      });

  /// Every [ToastPlace] on screen, which moves when a toast would.
  static final Set<_ToastPlaceState> _places = {};

  /// Widget tests usually call `pumpAndSettle` before inspecting a toast. A
  /// production lifetime animation would make that helper advance all the way
  /// through dismissal, so tests keep transient messages still unless the
  /// toast-specific suite opts in to exercising their lifetime.
  @visibleForTesting
  static bool debugAnimateLifetimeInTests = false;

  /// How long a plain toast stays, the bar along its foot draining
  /// meanwhile. Every toast's time waits while the pointer is on it or focus
  /// is inside it, and its × closes it at once.
  static const Duration plainLifetime = Duration(seconds: 3);

  /// How long a toast with an action stays, whatever the action: time
  /// enough to see it and reach its Undo. With a screen reader on, it stays
  /// until its action or × is used.
  static const Duration actionLifetime = Duration(seconds: 8);

  /// How long a plain toast marked `long` stays: time enough to read what to
  /// do about a result of several sentences on a phone, where nothing holds
  /// it.
  static const Duration longLifetime = Duration(seconds: 5);

  /// How wide a phone's card grows. A phone's is narrower, so its card runs
  /// the width of its bar and +; from 720 pt, two panes and no bar, the card
  /// stops here, centred.
  static const double _cardMaxWidth = 480;

  /// The least room between what a desktop's toast keeps beside that it
  /// centres in: as much as the notes list always leaves the page beside it,
  /// so beside the list a toast always centres on the page. Where there is
  /// less, as beside the list or Kapy AI over a narrow window's page, it
  /// centres on the window instead.
  static const double _minRoomBeside = 320;

  /// The action's height on a desktop's pill.
  static const double _actionHeight = 28;

  /// A phone's card is this tall inside its padding, the × a 44 pt target,
  /// which the card's icon, first line and action line up with, so every card
  /// is the same height.
  static const double _phoneRow = 44;

  /// [action] names a button at the toast's end that runs [onAction], such
  /// as Undo after a note is deleted. A toast with one stays longer, so
  /// there is time to reach it: see [actionLifetime]. [secondAction] names
  /// one more after it that runs [onSecondAction], as View follows Undo
  /// after a desktop's note is archived.
  ///
  /// [onGone] runs once the toast goes without its action: its time up, its
  /// × pressed, another toast in its place, or the app leaving, including a
  /// quit that waits for it (see [giveUpUndo]). A toast still showing when
  /// the process is killed outright never goes that way, so what [onGone]
  /// would have done stays undone.
  ///
  /// [lifetime], when given, is how long the toast stays instead. [note]
  /// is a quieter line under the message, about what its action does.
  ///
  /// [whole] shows [message] whole, however many lines it takes, without
  /// an error's colours or a tick, for a line that is never cut: why a
  /// change wasn't made. Where it can't sit beside its actions in four
  /// lines, they go under it.
  static void show(
    BuildContext context,
    String message, {
    KapyIconData? icon,
    bool isError = false,
    String? action,
    VoidCallback? onAction,
    String? secondAction,
    VoidCallback? onSecondAction,
    FutureOr<void> Function()? onGone,
    bool long = false,
    Duration? lifetime,
    String? note,
    bool whole = false,
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    showOn(
      overlay,
      message,
      icon: icon,
      isError: isError,
      action: action,
      onAction: onAction,
      secondAction: secondAction,
      onSecondAction: onSecondAction,
      onGone: onGone,
      long: long,
      lifetime: lifetime,
      note: note,
      whole: whole,
    );
  }

  /// [show] on an overlay held from earlier, for a result that comes after
  /// the sheet or page that started the work has closed.
  static void showOn(
    OverlayState overlay,
    String message, {
    KapyIconData? icon,
    bool isError = false,
    String? action,
    VoidCallback? onAction,
    String? secondAction,
    VoidCallback? onSecondAction,
    FutureOr<void> Function()? onGone,
    bool long = false,
    Duration? lifetime,
    String? note,
    bool whole = false,
  }) {
    if (!overlay.mounted) return;
    // After an error, the store's rating request waits a day.
    if (isError) StoreRatingScope.maybeOf(overlay.context)?.holdBack();
    _showOn(
      overlay,
      message,
      icon: icon,
      isError: isError,
      progress: false,
      long: long,
      lifetime: lifetime,
      note: note,
      whole: whole,
      action: action == null || onAction == null ? null : (action, onAction),
      secondAction: secondAction == null || onSecondAction == null
          ? null
          : (secondAction, onSecondAction),
      onGone: onGone,
    );
  }

  /// Asks [question] in the toast's place, with [icon] before it, until it
  /// is answered: [no] as a quiet button and [yes], the main one, filled
  /// after it. There is no × and no time running out. True for [yes], false
  /// for [no], and null once another toast takes its place. The question
  /// shows whole, as a [show] that is `whole` does.
  static Future<bool?> ask(
    BuildContext context,
    String question, {
    required KapyIconData icon,
    required String no,
    required String yes,
  }) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return Future.value();
    final answer = Completer<bool?>();
    void settle(bool? value) {
      if (!answer.isCompleted) answer.complete(value);
    }

    _showOn(
      overlay,
      question,
      icon: icon,
      isError: false,
      progress: false,
      ask: true,
      whole: true,
      action: (no, () => settle(false)),
      secondAction: (yes, () => settle(true)),
      onGone: () => settle(null),
    );
    return answer.future;
  }

  /// Shows a persistent waiting state that the caller resolves explicitly.
  ///
  /// Holding the overlay rather than the caller's [BuildContext] matters for
  /// file pickers and dialogs: either can replace the route that started the
  /// work before the result comes back. A stale handle also cannot overwrite a
  /// newer toast, which keeps two overlapping actions from reporting in the
  /// wrong order.
  static ToastProgress showProgress(BuildContext context, String message) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return const ToastProgress._(null, -1);
    final generation = _showOn(
      overlay,
      message,
      icon: KapyIcons.hourglassRounded,
      isError: false,
      progress: true,
    );
    return ToastProgress._(overlay, generation);
  }

  /// Takes down the toast showing if its button runs [onAction]: an offer of
  /// something since done another way.
  static void withdraw(VoidCallback onAction) {
    if (_current == null || _currentAction != onAction) return;
    _generation++;
    _dismiss();
  }

  static int _showOn(
    OverlayState overlay,
    String message, {
    required KapyIconData? icon,
    required bool isError,
    required bool progress,
    bool ask = false,
    bool whole = false,
    bool long = false,
    Duration? lifetime,
    String? note,
    (String, VoidCallback)? action,
    (String, VoidCallback)? secondAction,
    FutureOr<void> Function()? onGone,
  }) {
    _current?.remove();
    _hiddenByMenu = false;
    _hidden.value = _holds > 0;
    _gone();
    _whenGone = onGone;
    final generation = ++_generation;
    // An action ends the toast, without its onGone, and then runs.
    (String, VoidCallback) ending((String, VoidCallback) action) => (
      action.$1,
      () {
        if (_generation == generation) {
          _whenGone = null;
          _dismiss();
        }
        action.$2();
      },
    );
    late final OverlayEntry entry;
    entry = OverlayEntry(
      builder: (context) => _ToastBody(
        message: message,
        note: note,
        icon: icon,
        isError: isError,
        progress: progress,
        ask: ask,
        whole: whole,
        action: action == null ? null : ending(action),
        secondAction: secondAction == null ? null : ending(secondAction),
        duration:
            progress ||
                ask ||
                AppPlatform.isFlutterTest && !debugAnimateLifetimeInTests
            ? null
            : lifetime ??
                  (action != null
                      ? actionLifetime
                      : long
                      ? longLifetime
                      : plainLifetime),
        onEnd: () {
          if (_generation == generation) _dismiss();
        },
        onDisposed: () {
          if (!identical(_current, entry)) return;
          _current = null;
          _up.value = false;
          _whenGone = null;
          // Its overlay went without [_dismiss], so its room goes once the
          // frame is done, for the next toast to open its own.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_current == null) _room.value = 0;
          });
        },
      ),
    );
    _current = entry;
    _currentAction = action?.$2;
    _up.value = true;
    overlay.insert(entry);
    return generation;
  }

  static void _complete(
    OverlayState? overlay,
    int generation,
    String message, {
    required KapyIconData? icon,
    required bool isError,
    required bool long,
    (String, VoidCallback)? action,
  }) {
    if (overlay == null || !overlay.mounted || generation != _generation) {
      return;
    }
    _showOn(
      overlay,
      message,
      icon: icon,
      isError: isError,
      progress: false,
      long: long,
      action: action,
    );
  }

  static void _dismissProgress(int generation) {
    if (generation != _generation) return;
    _generation++;
    _dismiss();
  }

  static void _dismiss() {
    final entry = _current;
    // An entry inserted and completed in the same event turn is not `mounted`
    // yet, but it is already owned by the overlay and still must be removed.
    // Checking `mounted` here strands exactly those fast progress states as an
    // invisible, endlessly animating spinner.
    entry?.remove();
    _current = null;
    _up.value = false;
    _currentAction = null;
    _room.value = 0;
    _gone();
  }

  static void _gone() {
    final whenGone = _whenGone;
    _whenGone = null;
    final result = whenGone?.call();
    if (result is Future<void>) unawaited(result);
  }

  /// Ends the toast showing as its time running out does, for a test that
  /// keeps toasts still: see [debugAnimateLifetimeInTests].
  @visibleForTesting
  static void debugTimeUp() => _dismiss();
}

/// The lifecycle of one user-visible asynchronous action.
class ToastProgress {
  const ToastProgress._(this._overlay, this._generation);

  final OverlayState? _overlay;
  final int _generation;

  /// [long] keeps the result longer: see [Toast.longLifetime]. [action]
  /// names a button at the toast's end and what it does, as [Toast.show]'s.
  void success(
    String message, {
    KapyIconData? icon,
    bool long = false,
    (String, VoidCallback)? action,
  }) => Toast._complete(
    _overlay,
    _generation,
    message,
    icon: icon,
    isError: false,
    long: long,
    action: action,
  );

  void error(
    String message, {
    bool long = false,
    (String, VoidCallback)? action,
  }) => Toast._complete(
    _overlay,
    _generation,
    message,
    icon: KapyIcons.errorOutlined,
    isError: true,
    long: long,
    action: action,
  );

  /// Removes the waiting state without replacing it, for a cancelled picker or
  /// a route that went away before the work had a result to announce.
  void dismiss() => Toast._dismissProgress(_generation);
}

class _ToastBody extends StatefulWidget {
  const _ToastBody({
    required this.message,
    this.note,
    this.icon,
    required this.isError,
    required this.progress,
    required this.duration,
    required this.onEnd,
    required this.onDisposed,
    this.ask = false,
    this.whole = false,
    this.action,
    this.secondAction,
  });

  final String message;

  /// A quieter line under [message].
  final String? note;

  /// Null for the notice's own: a tick, or a warning for an error, on a
  /// desktop, and on a phone a warning for an error and nothing otherwise.
  /// A [whole] line has none.
  final KapyIconData? icon;
  final bool isError;
  final bool progress;

  /// A question, [Toast.ask]'s: its icon plain, [secondAction] filled as
  /// the main answer, and no ×.
  final bool ask;

  /// [message] shows whole, its actions under it where it can't sit beside
  /// them in four lines: see [Toast.show].
  final bool whole;
  final (String, VoidCallback)? action;
  final (String, VoidCallback)? secondAction;
  final Duration? duration;

  /// Ends the toast, as its time up and its × both do.
  final VoidCallback onEnd;
  final VoidCallback onDisposed;

  @override
  State<_ToastBody> createState() => _ToastBodyState();
}

class _ToastBodyState extends State<_ToastBody> with TickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
  )..forward();
  AnimationController? _lifetimeController;
  final _card = GlobalKey();
  bool _hidden = Toast._hidden.value;

  @override
  void initState() {
    super.initState();
    final duration = widget.duration;
    if (duration != null) {
      _lifetimeController =
          AnimationController(
              vsync: this,
              duration: duration,
              animationBehavior: AnimationBehavior.preserve,
            )
            ..addStatusListener((status) {
              if (status == AnimationStatus.completed) widget.onEnd();
            })
            ..forward();
    }
    Toast._hidden.addListener(_hiddenChanged);
  }

  /// Whether the pointer is on the card, or focus is inside it. Its time
  /// stands still meanwhile, so a notice being reached for, by mouse or by
  /// Tab, is never taken from under the person reaching.
  bool _pointerOn = false;
  bool _focusIn = false;

  /// Whether a screen reader is on and the toast offers an action: moving it
  /// to the action can take longer than any time the toast has, so it stays
  /// until the action or the × is used.
  bool _stays = false;

  void _holdChanged() {
    final lifetime = _lifetimeController;
    if (lifetime == null || lifetime.isCompleted) return;
    if (_pointerOn || _focusIn || _stays || Toast._hidden.value) {
      lifetime.stop();
    } else {
      lifetime.forward();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _stays =
        widget.action != null && MediaQuery.accessibleNavigationOf(context);
    _holdChanged();
  }

  void _hiddenChanged() {
    _holdChanged();
    if (Toast._hidden.value) {
      setState(() => _hidden = true);
      return;
    }
    // What it keeps clear of comes back with the route under the menu in
    // the next frame, so the card shows the frame after, in its place.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted) setState(() => _hidden = false);
      })
      ..scheduleFrame();
  }

  @override
  void dispose() {
    Toast._hidden.removeListener(_hiddenChanged);
    _lifetimeController?.dispose();
    _controller.dispose();
    widget.onDisposed();
    super.dispose();
  }

  /// Whether [widget]'s message sits whole, in [maxLines], beside its
  /// actions in a card [width] wide inside its padding.
  bool _fitsBeside(
    MediaQueryData media, {
    required bool desktop,
    required bool icon,
    required TextStyle style,
    required int maxLines,
    required double width,
  }) {
    double wide(String label, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: style),
        textDirection: TextDirection.ltr,
        textScaler: media.textScaler,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    final medium = style.copyWith(
      fontWeight: AppWeight.font(AppWeight.medium),
      fontVariations: AppWeight.wght(AppWeight.medium),
    );
    var room = width;
    if (icon) room -= desktop ? 22 + 9 : 18 + 8;
    if (!widget.ask) room -= desktop ? 2 + 22 : Toast._phoneRow;
    if (widget.action case (final label, _)) {
      room -= (desktop ? 4 : 8) + wide(label, style) + 16;
    }
    if (widget.secondAction case (final label, _)) {
      room -= widget.ask
          ? (desktop ? 6 : 0) + wide(label, medium) + 32
          : wide(label, style) + 16;
    }
    if (room <= 0) return false;
    final painter = TextPainter(
      text: TextSpan(text: widget.message, style: style),
      textDirection: TextDirection.ltr,
      textScaler: media.textScaler,
      maxLines: maxLines,
    )..layout(maxWidth: room);
    final fits = !painter.didExceedMaxLines;
    painter.dispose();
    return fits;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final scheme = Theme.of(context).colorScheme;
    final curve = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
    final dark = Theme.of(context).brightness == Brightness.dark;
    // A desktop's toast is a pill sized to its words. A phone's is a card as
    // wide as the bar and its +, with an icon only where the notice brings
    // one and no colour for an error but its words.
    final desktop = AppPlatform.hasPointer;
    final statusColor = widget.isError ? scheme.error : scheme.primary;
    final surfaceColor = Color.alphaBlend(
      palette.textPrimary.withValues(alpha: dark ? 0.055 : 0.035),
      palette.surfaceBackground,
    );

    final media = MediaQuery.of(context);
    final place = Toast._place(media);
    final (:clear, :room, :left, :right) = place;
    // What it keeps clear of was laid out a frame ago, so once this frame is,
    // a toast whose clearance moved under it, as a format bar does with the
    // keyboard and the notes list as it slides open, takes its new place. A
    // sheet's room opens to the card's height once the card has one.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final card = _card.currentContext?.size?.height;
      if (card != null) Toast._room.value = card + 16;
      if (Toast._place(MediaQuery.of(context)) != place) setState(() {});
    });
    final textStyle = Theme.of(context).textTheme.bodyMedium?.copyWith(
      fontSize: AppTypeScale.body,
      color: palette.textPrimary,
      fontWeight: AppWeight.font(AppWeight.regular),
      fontVariations: AppWeight.wght(AppWeight.regular),
      height: 1.2,
    );
    final maxLines = widget.isError || widget.whole ? 4 : 2;
    final words = Text(
      widget.message,
      maxLines: widget.whole ? null : maxLines,
      overflow: widget.whole ? null : TextOverflow.ellipsis,
      style: textStyle,
    );
    final text = switch (widget.note) {
      null => words,
      final note => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          words,
          const SizedBox(height: 2),
          Text(
            note,
            key: const ValueKey('toast-note'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: textStyle?.copyWith(
              fontSize: AppTypeScale.caption,
              color: palette.textSecondary,
            ),
          ),
        ],
      ),
    };
    Widget? actionButton(
      (String, VoidCallback)? action,
      String key, {
      bool main = false,
    }) => switch (action) {
      (final label, final onPressed) when main => FilledButton(
        key: ValueKey(key),
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          minimumSize: Size(0, desktop ? 32 : 36),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          shape: const StadiumBorder(),
          textStyle: textStyle?.copyWith(
            fontWeight: AppWeight.font(AppWeight.medium),
            fontVariations: AppWeight.wght(AppWeight.medium),
          ),
        ),
        child: Text(label),
      ),
      (final label, final onPressed) => TextButton(
        key: ValueKey(key),
        onPressed: onPressed,
        style: TextButton.styleFrom(
          foregroundColor: widget.ask
              ? palette.textPrimary
              : palette.accentText,
          minimumSize: const Size(0, Toast._actionHeight),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          textStyle: textStyle?.copyWith(
            fontWeight: AppWeight.font(AppWeight.regular),
            fontVariations: AppWeight.wght(AppWeight.regular),
          ),
        ),
        child: Text(label),
      ),
      null => null,
    };
    final button = actionButton(widget.action, 'toast-action');
    final second = actionButton(
      widget.secondAction,
      'toast-second-action',
      main: widget.ask,
    );
    final close = CompactIconButton(
      key: const ValueKey('toast-close'),
      icon: KapyIcon(
        KapyIcons.closeRounded,
        size: desktop ? 12 : 16,
        color: palette.textTertiary,
      ),
      tooltip: 'Close',
      semanticLabel: 'Close',
      extent: desktop ? 22 : Toast._phoneRow,
      radius: desktop ? 11 : Toast._phoneRow / 2,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      foregroundColor: palette.textTertiary,
      onPressed: widget.onEnd,
    );

    final phoneIcon =
        widget.icon ?? (widget.isError ? KapyIcons.errorOutlined : null);
    final bare = widget.whole && widget.icon == null && !widget.isError;
    final under =
        widget.whole &&
        (button != null || second != null) &&
        !_fitsBeside(
          media,
          desktop: desktop,
          icon: (desktop && !bare) || widget.progress || phoneIcon != null,
          style: FloatingSurface.textStyle(context).merge(textStyle),
          maxLines: maxLines,
          width:
              math.min(right - left - 32, desktop ? 400 : Toast._cardMaxWidth) -
              1.5 -
              (desktop ? 18 : 20),
        );
    final radius = BorderRadius.circular(
      desktop && !under ? AppRadii.pill : AppRadii.surface,
    );

    final Widget content;
    if (desktop) {
      final beside = <Widget>[
        if (button != null) ...[const SizedBox(width: 4), button],
        if (widget.ask && second != null) const SizedBox(width: 6),
        ?second,
      ];
      final top = Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: under
            ? CrossAxisAlignment.start
            : CrossAxisAlignment.center,
        children: [
          if (!bare) ...[
            Container(
              width: 22,
              height: 22,
              alignment: Alignment.center,
              decoration: widget.ask
                  ? null
                  : BoxDecoration(
                      shape: BoxShape.circle,
                      color: statusColor.withValues(alpha: dark ? 0.14 : 0.10),
                    ),
              child: widget.progress
                  ? SizedBox.square(
                      key: const ValueKey('toast-progress-indicator'),
                      dimension: 12,
                      child: _SteppedSpinner(color: statusColor),
                    )
                  : KapyIcon(
                      widget.icon ??
                          (widget.isError
                              ? KapyIcons.errorOutlined
                              : KapyIcons.checkRounded),
                      key: const ValueKey('toast-status-icon'),
                      size: widget.ask ? 18 : 14,
                      color: widget.ask ? palette.textSecondary : statusColor,
                    ),
            ),
            const SizedBox(width: 9),
          ],
          Flexible(
            child: under
                ? Padding(padding: const EdgeInsets.only(top: 2), child: text)
                : text,
          ),
          if (!under) ...beside,
          if (!widget.ask) ...[const SizedBox(width: 2), close],
        ],
      );
      content = under
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                top,
                const SizedBox(height: 6),
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 6,
                  runSpacing: 4,
                  children: [?button, ?second],
                ),
              ],
            )
          : top;
    } else {
      final icon = phoneIcon;
      // The icon and the first line of words sit level with the action, so
      // words that wrap keep the action at the top.
      final line = media.textScaler.scale(AppTypeScale.body) * 1.2;
      final beside = <Widget>[
        if (button != null) ...[
          const SizedBox(width: 8),
          SizedBox(
            height: Toast._phoneRow,
            child: Center(child: button),
          ),
        ],
        if (second != null)
          SizedBox(
            height: Toast._phoneRow,
            child: Center(child: second),
          ),
      ];
      final top = ConstrainedBox(
        constraints: const BoxConstraints(minHeight: Toast._phoneRow),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.progress || icon != null) ...[
              SizedBox(
                height: Toast._phoneRow,
                child: Center(
                  child: widget.progress
                      ? SizedBox.square(
                          key: const ValueKey('toast-progress-indicator'),
                          dimension: 16,
                          child: _SteppedSpinner(color: palette.textSecondary),
                        )
                      : KapyIcon(
                          icon!,
                          key: const ValueKey('toast-status-icon'),
                          size: 18,
                          color: palette.textSecondary,
                        ),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  0,
                  math.max(0, (Toast._phoneRow - line) / 2),
                  under && widget.ask ? 12 : 0,
                  math.max(0, (Toast._phoneRow - line) / 2),
                ),
                child: text,
              ),
            ),
            if (!under) ...beside,
            if (!widget.ask) close,
          ],
        ),
      );
      content = under
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                top,
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  children: [
                    for (final action in [?button, ?second])
                      SizedBox(
                        height: Toast._phoneRow,
                        child: Center(widthFactor: 1, child: action),
                      ),
                  ],
                ),
              ],
            )
          : top;
    }

    // The card takes every tap on it, so none lands on what is under it,
    // and it keeps clear of what can be tapped instead.
    return Positioned(
      top: room == null ? null : 0,
      bottom: room == null
          ? math.max(
              clear,
              (desktop ? 24 : 16) +
                  math.max(media.padding.bottom, media.viewInsets.bottom),
            )
          : 0,
      left: left + 16,
      right: media.size.width - right + 16,
      child: Offstage(
        offstage: _hidden,
        child: _placed(
          room,
          FadeTransition(
            opacity: curve,
            child: SlideTransition(
              position: Tween(
                begin: const Offset(0, 0.35),
                end: Offset.zero,
              ).animate(curve),
              child: Center(
                child: Semantics(
                  liveRegion: true,
                  label: widget.message,
                  child: MouseRegion(
                    onEnter: (_) {
                      _pointerOn = true;
                      _holdChanged();
                    },
                    onExit: (_) {
                      _pointerOn = false;
                      _holdChanged();
                    },
                    child: Focus(
                      canRequestFocus: false,
                      skipTraversal: true,
                      onFocusChange: (focused) {
                        _focusIn = focused;
                        _holdChanged();
                      },
                      child: ConstrainedBox(
                        key: _card,
                        constraints: BoxConstraints(
                          minHeight: desktop ? 40 : 0,
                          maxWidth: desktop ? 400 : Toast._cardMaxWidth,
                        ),
                        child: RepaintBoundary(
                          key: const ValueKey('toast-repaint-boundary'),
                          // The toast is an overlay entry too, with no route above
                          // it to hand its text a style: see [FloatingSurface]. Its
                          // own is complete enough today, and this is what keeps
                          // the next line added here from arriving underlined.
                          child: DefaultTextStyle(
                            style: FloatingSurface.textStyle(context),
                            child: Stack(
                              fit: StackFit.passthrough,
                              children: [
                                Container(
                                  key: const ValueKey('toast-surface'),
                                  padding: desktop
                                      ? const EdgeInsets.fromLTRB(10, 8, 8, 8)
                                      : const EdgeInsets.fromLTRB(16, 4, 4, 4),
                                  decoration: BoxDecoration(
                                    color: surfaceColor,
                                    borderRadius: radius,
                                    border: Border.all(
                                      color: desktop
                                          ? palette.controlBorder.withValues(
                                              alpha: dark ? 0.95 : 0.72,
                                            )
                                          : palette.edge,
                                      width: 0.75,
                                    ),
                                  ),
                                  child: content,
                                ),
                                if (_lifetimeController case final lifetime?
                                    when !_stays &&
                                        !MediaQuery.disableAnimationsOf(
                                          context,
                                        ))
                                  _Countdown(
                                    lifetime: lifetime,
                                    radius: radius,
                                    color: palette.textTertiary.withValues(
                                      alpha: dark ? 0.55 : 0.45,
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
    );
  }

  /// Sets the card in the room a sheet opens for it, 8 above that room's
  /// [bottom].
  static Widget _placed(double? bottom, Widget toast) => bottom == null
      ? toast
      : CustomSingleChildLayout(delegate: _InRoom(bottom), child: toast);
}

/// Sets [child] where a toast shows, centred on the page above what toasts
/// keep clear of, for a card that stands in a toast's place inside the page
/// rather than over it, so the keyboard reaches it: Focus mode's tip. A
/// direct child of the window's [Stack].
class ToastPlace extends StatefulWidget {
  const ToastPlace({super.key, required this.child});

  final Widget child;

  @override
  State<ToastPlace> createState() => _ToastPlaceState();
}

class _ToastPlaceState extends State<ToastPlace> {
  @override
  void initState() {
    super.initState();
    Toast._places.add(this);
  }

  @override
  void dispose() {
    Toast._places.remove(this);
    super.dispose();
  }

  void _moved() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final place = Toast._place(media);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && Toast._place(MediaQuery.of(context)) != place) {
        setState(() {});
      }
    });
    final room = place.room;
    final foot =
        (AppPlatform.hasPointer ? 24.0 : 16.0) +
        math.max(media.padding.bottom, media.viewInsets.bottom);
    return Positioned(
      bottom: room == null
          ? math.max(place.clear, foot)
          : media.size.height - room + 8,
      left: place.left + 16,
      right: media.size.width - place.right + 16,
      child: Center(child: widget.child),
    );
  }
}

/// The thin bar along a toast's foot that shows the time left, draining
/// toward the ×. A toast leaves it out while the person has motion turned
/// down, as one that stays for a screen reader has no time to show.
class _Countdown extends StatelessWidget {
  const _Countdown({
    required this.lifetime,
    required this.radius,
    required this.color,
  });

  final Animation<double> lifetime;
  final BorderRadius radius;
  final Color color;

  @override
  Widget build(BuildContext context) => Positioned.fill(
    // Inside the card's hairline.
    left: 0.75,
    top: 0.75,
    right: 0.75,
    bottom: 0.75,
    child: IgnorePointer(
      child: ExcludeSemantics(
        child: ClipRRect(
          borderRadius: radius,
          child: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              height: 2,
              child: AnimatedBuilder(
                animation: lifetime,
                builder: (context, _) => Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: FractionallySizedBox(
                    key: const ValueKey('toast-countdown'),
                    widthFactor: 1 - lifetime.value,
                    heightFactor: 1,
                    child: ColoredBox(color: color),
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

class _InRoom extends SingleChildLayoutDelegate {
  const _InRoom(this.bottom);

  final double bottom;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(maxWidth: constraints.maxWidth);

  @override
  Offset getPositionForChild(Size size, Size childSize) =>
      Offset(0, bottom - 8 - childSize.height);

  @override
  bool shouldRelayout(_InRoom old) => bottom != old.bottom;
}

/// Keeps toasts above [child], such as a phone's bar and its + or the format
/// bar over the keyboard, the highest of them on screen, while its
/// route is the one on top, or on a desktop or a tablet has a menu or a
/// popover over it
/// (see [ToastMenuRoute]), and the page around its navigator too when a
/// [ToastClearanceScope] marks one. A sheet over it takes the toast back down
/// to the bottom edge.
///
/// [ToastClearance.room] instead opens room for the toast at a sheet's foot
/// while one shows, under its last controls, and the toast sits in it.
///
/// [ToastClearance.beside] keeps a desktop's toasts beside [child] instead,
/// as the notes list, Kapy AI's panel and a folder's Add notes do, so a
/// toast centres on the page between them and follows the list as it slides
/// open or shut. A dialog over them takes it back to the middle of the
/// window, and so does a page too narrow between them, where a toast also
/// keeps above a [ToastClearance] inside [child], as the list's Notes and
/// Folders switch. A menu or a popover over them leaves it where it is.
///
/// [ToastClearance.over] keeps toasts on the panel [child] foots, above
/// it and no wider, as a phone's notebooks sidebar does while it is open.
///
/// It lets go as its route starts to leave, so a toast still showing goes
/// straight to its next place rather than follow a closing sheet.
class ToastClearance extends StatefulWidget {
  const ToastClearance({super.key, required Widget this.child})
    : room = false,
      beside = false,
      over = false;

  const ToastClearance.room({super.key})
    : room = true,
      beside = false,
      over = false,
      child = null;

  const ToastClearance.beside({super.key, required Widget this.child})
    : room = false,
      beside = true,
      over = false;

  const ToastClearance.over({super.key, required Widget this.child})
    : room = false,
      beside = false,
      over = true;

  final bool room;
  final bool beside;
  final bool over;
  final Widget? child;

  @override
  State<ToastClearance> createState() => _ToastClearanceState();
}

class _ToastClearanceState extends State<ToastClearance> {
  /// Every clearance on screen, kept or not, for a menu to look at again.
  static final _all = <_ToastClearanceState>{};

  bool _onTop = true;
  ModalRoute<Object?>? _route;
  double _height = 0;

  double get _room => Toast._current == null ? 0 : Toast._room.value;

  @override
  void initState() {
    super.initState();
    _all.add(this);
    if (widget.room) Toast._room.addListener(_roomChanged);
  }

  /// A room under another route keeps its height until its own is on top
  /// again, so nothing moves behind the scrim.
  void _roomChanged() {
    if (!Toast._clearances.contains(this)) return;
    setState(() => _height = _room);
    Toast._clearancesChanged();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _onTop = _OnTop.of(context);
    final route = ModalRoute.of(context);
    if (route != _route) {
      _route?.animation?.removeStatusListener(_update);
      _route = route?..animation?.addStatusListener(_update);
    }
    _update();
  }

  void _update([AnimationStatus? _]) {
    final route = _route;
    final keep =
        _onTop &&
        (route == null ||
            (route.isCurrent || ToastMenuRoute._showing) &&
                route.animation?.status != AnimationStatus.reverse);
    if (keep) _height = _room;
    if (keep ? Toast._clearances.add(this) : Toast._clearances.remove(this)) {
      Toast._clearancesChanged();
    }
  }

  @override
  void dispose() {
    _all.remove(this);
    Toast._room.removeListener(_roomChanged);
    _route?.animation?.removeStatusListener(_update);
    if (Toast._clearances.remove(this)) Toast._clearancesChanged();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => switch (widget.child) {
    final child? when widget.beside =>
      NotificationListener<SizeChangedLayoutNotification>(
        onNotification: (_) {
          if (Toast._clearances.contains(this)) Toast._clearancesChanged();
          return true;
        },
        child: SizeChangedLayoutNotifier(child: child),
      ),
    final child? => child,
    null => AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      height: _height,
    ),
  };
}

/// Wraps a navigator nested in a page, so a [ToastClearance] inside it also
/// steps aside while a sheet from an outer navigator covers that page.
class ToastClearanceScope extends StatelessWidget {
  const ToastClearanceScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => _OnTop(
    onTop: _OnTop.of(context) && (ModalRoute.of(context)?.isCurrent ?? true),
    child: child,
  );
}

/// A menu, or a popover such as the tag list, which leaves a desktop's or a
/// tablet's toasts where they are: what they keep clear of or beside keeps them
/// while one is on top. They look again after the frame whenever what is
/// over one changes, so a dialog that a shortcut opens over it still takes
/// them to the middle of the window, and they come back once it closes.
mixin ToastMenuRoute<T> on PopupRoute<T> {
  static final _open = <ToastMenuRoute<Object?>>{};

  /// Whether, on a desktop or a tablet, a menu or a popover is the route on
  /// top.
  static bool get _showing => _keeps && _open.any((menu) => menu.isCurrent);

  /// A phone's toasts go down to the bottom edge under a menu; a computer's
  /// and a tablet's stay above the search bar (KAP-1008).
  static bool get _keeps {
    if (AppPlatform.hasPointer) return true;
    final view = WidgetsBinding.instance.platformDispatcher.views.firstOrNull;
    return view != null &&
        !phoneWindowOf(zoomedSizeOf(view), view.displayFeatures);
  }

  static void _lookAgain() => WidgetsBinding.instance.addPostFrameCallback((_) {
    for (final clearance in _ToastClearanceState._all.toList()) {
      clearance._update();
    }
  });

  @override
  void install() {
    super.install();
    _open.add(this);
  }

  @override
  void didChangeNext(Route<dynamic>? nextRoute) {
    super.didChangeNext(nextRoute);
    _lookAgain();
  }

  @override
  void didPopNext(Route<dynamic> nextRoute) {
    super.didPopNext(nextRoute);
    _lookAgain();
  }

  @override
  void dispose() {
    _open.remove(this);
    super.dispose();
  }
}

class _OnTop extends InheritedWidget {
  const _OnTop({required this.onTop, required super.child});

  final bool onTop;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_OnTop>()?.onTop ?? true;

  @override
  bool updateShouldNotify(_OnTop old) => onTop != old.onTop;
}

/// A notice's spinner, the same drawing, moved on in steps a few times a
/// second, as [BusyPie] is, and repainting only itself: what it waits on, an
/// export or many files coming in, can go on for minutes, and turned
/// smoothly it would ask for every frame the screen shows.
class _SteppedSpinner extends StatefulWidget {
  const _SteppedSpinner({required this.color});

  final Color color;

  @override
  State<_SteppedSpinner> createState() => _SteppedSpinnerState();
}

class _SteppedSpinnerState extends State<_SteppedSpinner>
    with SingleTickerProviderStateMixin {
  static final double _step =
      BusyPie.step.inMicroseconds /
      CircularProgressIndicator.defaultAnimationDuration.inMicroseconds;

  late final AnimationController _turn = AnimationController(
    vsync: this,
    value: _step,
  );
  late final Timer _stepper;

  @override
  void initState() {
    super.initState();
    _stepper = Timer.periodic(
      BusyPie.step,
      (_) => _turn.value = (_turn.value + _step) % 1,
    );
  }

  @override
  void dispose() {
    _stepper.cancel();
    _turn.dispose();
    super.dispose();
  }

  // The spinner's own turning is held still, and it is drawn where this
  // one has moved to.
  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: TickerMode(
      enabled: false,
      child: CircularProgressIndicator(
        controller: _turn,
        strokeWidth: 1.75,
        color: widget.color,
      ),
    ),
  );
}
