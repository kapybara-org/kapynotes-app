import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../audio/dictation.dart';
import '../audio/microphone_settings.dart';
import '../core/permissions.dart';
import '../core/phone_keyboard.dart';
import '../core/platform.dart';
import '../core/theme.dart';
import '../speech/local_model_store.dart';
import '../speech/local_models.dart';
import 'busy_pie.dart';
import 'kapy_ai/kapy_ai_parts.dart';
import 'model_download.dart';

/// Writes what dictation hears into a composer's field: at the caret, in
/// place of a selection, with a space either side where the words beside it
/// need one.
///
/// Live words arrive whole each time, the newest revision of everything
/// heard so far, so each write replaces only the range the last one wrote,
/// and the rest of the question stays as it was typed. Words the person
/// edits while listening are theirs: what is heard after goes at the caret.
class DictationInsertion {
  DictationInsertion(this.field, {this.maxLength}) {
    _anchor();
  }

  final TextEditingController field;

  /// The field's own limit, which a write never takes it past.
  final int? maxLength;

  late int _start;
  String _written = '';

  /// Words already written somewhere the person has since edited, which
  /// later writes leave out.
  int _settledWords = 0;

  void _anchor() {
    final value = field.value;
    final selection = value.selection;
    if (selection.isValid && selection.end <= value.text.length) {
      _start = selection.start;
      if (!selection.isCollapsed) {
        field.value = TextEditingValue(
          text: value.text.replaceRange(selection.start, selection.end, ''),
          selection: TextSelection.collapsed(offset: selection.start),
        );
      }
    } else {
      _start = value.text.length;
    }
    _written = '';
  }

  void write(String words) {
    var text = field.text;
    final end = _start + _written.length;
    if (end > text.length || text.substring(_start, end) != _written) {
      _settledWords += _wordsIn(_written);
      _anchor();
      text = field.text;
    }
    var piece = _after(words.trim(), _settledWords);
    final before = _start > 0 ? text[_start - 1] : '';
    final rest = _start + _written.length;
    final after = rest < text.length ? text[rest] : '';
    if (piece.isNotEmpty) {
      if (before.trim().isNotEmpty) piece = ' $piece';
      if (after.trim().isNotEmpty) piece = '$piece ';
    }
    final limit = maxLength;
    if (limit != null) {
      final room = math.max(0, limit - (text.length - _written.length));
      if (piece.length > room) piece = piece.substring(0, room);
    }
    field.value = TextEditingValue(
      text: text.replaceRange(_start, rest, piece),
      selection: TextSelection.collapsed(offset: _start + piece.length),
    );
    _written = piece;
  }

  static int _wordsIn(String text) =>
      text.trim().isEmpty ? 0 : text.trim().split(RegExp(r'\s+')).length;

  static String _after(String words, int skip) {
    if (skip == 0 || words.isEmpty) return words;
    final all = words.split(RegExp(r'\s+'));
    return all.length <= skip ? '' : all.skip(skip).join(' ');
  }
}

/// Stops dictation with Esc while it listens for [field], before the
/// composer's own Esc closes anything. Wraps the composer's text field.
class DictationKeys extends StatelessWidget {
  const DictationKeys({
    super.key,
    required this.dictation,
    required this.field,
    required this.child,
  });

  final DictationController? dictation;
  final TextEditingController field;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dictation = this.dictation;
    if (dictation == null) return child;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent ||
            event.logicalKey != LogicalKeyboardKey.escape ||
            !dictation.isActive(field)) {
          return KeyEventResult.ignored;
        }
        unawaited(dictation.stop());
        return KeyEventResult.handled;
      },
      child: child,
    );
  }
}

/// A composer's box, drawn with [decoration], whose mic shows its card above
/// the whole box rather than above the mic, so the card never covers what's
/// being typed in a field above the mic.
class DictationArea extends StatefulWidget {
  const DictationArea({
    super.key,
    required this.decoration,
    required this.child,
  });

  final Decoration decoration;
  final Widget child;

  @override
  State<DictationArea> createState() => _DictationAreaState();
}

class _DictationAreaState extends State<DictationArea> {
  final _link = LayerLink();

  @override
  Widget build(BuildContext context) => _DictationAreaScope(
    link: _link,
    child: CompositedTransformTarget(
      link: _link,
      child: DecoratedBox(decoration: widget.decoration, child: widget.child),
    ),
  );
}

class _DictationAreaScope extends InheritedWidget {
  const _DictationAreaScope({required this.link, required super.child});

  final LayerLink link;

  @override
  bool updateShouldNotify(_DictationAreaScope old) => link != old.link;
}

/// The composer's mic: tap and speak, and the words go into [field] at its
/// caret; tap again, or press Esc, to stop. Nothing is sent: the words stay
/// in the field to be edited, and Send is still the only way they leave.
///
/// Listening shows in the mic itself: it turns to Stop, with a ring that
/// moves with the voice, and to the small clock face while the words are
/// written out. What it has to say about why it can't is a small card above
/// it, in the style of the credits card beside it.
class DictationButton extends StatefulWidget {
  const DictationButton({
    super.key,
    required this.dictation,
    required this.field,
    required this.focus,
    this.enabled = true,
    this.maxLength,
    this.round = false,
    this.extent = 28,
    this.listenAtOnce = false,
  });

  final DictationController dictation;
  final TextEditingController field;
  final FocusNode focus;
  final bool enabled;
  final int? maxLength;

  /// Round, beside a round Send; otherwise the panel's rounded square.
  final bool round;
  final double extent;

  /// Starts listening as it first shows, as the ask bar's mic opens the box
  /// with it (KAP-1000).
  final bool listenAtOnce;

  @override
  State<DictationButton> createState() => _DictationButtonState();
}

class _DictationButtonState extends State<DictationButton>
    with WidgetsBindingObserver {
  final _portal = OverlayPortalController();
  final _link = LayerLink();
  LayerLink? _area;
  DictationInsertion? _insertion;
  Timer? _fade;
  String? _fading;

  /// A download this mic started, whose progress its card follows.
  bool _downloading = false;

  DictationController get _dictation => widget.dictation;
  Object get _owner => widget.field;

  @override
  void initState() {
    super.initState();
    _dictation.addListener(_changed);
    _dictation.models?.addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
    if (widget.listenAtOnce) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _tap();
      });
    }
  }

  @override
  void didUpdateWidget(DictationButton old) {
    super.didUpdateWidget(old);
    if (!identical(old.dictation, widget.dictation)) {
      old.dictation.removeListener(_changed);
      old.dictation.models?.removeListener(_changed);
      _dictation.addListener(_changed);
      _dictation.models?.addListener(_changed);
    }
  }

  @override
  void dispose() {
    _fade?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _dictation.removeListener(_changed);
    _dictation.models?.removeListener(_changed);
    unawaited(_dictation.cancel(_owner));
    super.dispose();
  }

  /// A phone put away keeps what it heard.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!AppPlatform.isMobile) return;
    if (state != AppLifecycleState.paused &&
        state != AppLifecycleState.hidden) {
      return;
    }
    if (_dictation.isActive(_owner) &&
        _dictation.phase == DictationPhase.listening) {
      unawaited(_dictation.stop());
    }
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    final card = _card();
    if (card?.key != _fading) {
      _fade?.cancel();
      _fading = null;
      if (card != null && card.fades) {
        _fading = card.key;
        _fade = Timer(const Duration(seconds: 5), _dismiss);
      }
    }
    if (card != null && !_portal.isShowing) {
      _portal.show();
    } else if (card == null && _portal.isShowing) {
      _portal.hide();
    }
  }

  void _dismiss() {
    _downloading = false;
    _dictation.dismiss(_owner);
    _changed();
  }

  void _tap() {
    if (!widget.enabled) return;
    _downloading = false;
    if (_dictation.isActive(_owner)) {
      if (_dictation.phase == DictationPhase.listening) {
        unawaited(_dictation.stop());
      }
      return;
    }
    _dictation.dismiss(_owner);
    // Where there is a pointer, the caret is where the words go. On a phone
    // the keyboard stays down: there is no caret to aim until it is tapped.
    if (AppPlatform.hasPointer && !widget.focus.hasFocus) {
      widget.focus.requestFocus();
    }
    final insertion = _insertion = DictationInsertion(
      widget.field,
      maxLength: widget.maxLength,
    );
    unawaited(
      _dictation.start(_owner, (words, {required done}) {
        if (identical(_insertion, insertion)) insertion.write(words);
      }),
    );
  }

  Future<void> _download() async {
    final store = _dictation.models;
    final model = _dictation.speechModel;
    if (store == null || model == null) return;
    _downloading = true;
    _changed();
    await startModelDownload(
      context,
      store: store,
      model: model,
      prefs: _dictation.prefs,
    );
  }

  Future<void> _openMicrophone() async {
    if (AppPlatform.isMacOS) {
      await const Permissions().openSettings(AppPermission.microphone);
    } else {
      await openMicrophoneSettings();
    }
  }

  /// What the card says, or null for no card.
  _Card? _card() {
    final problem = _dictation.problemFor(_owner);
    if (problem == DictationProblem.needsDownload || _downloading) {
      return _downloadCard();
    }
    if (problem != null) return _problemCard(problem);
    return null;
  }

  _Card _problemCard(DictationProblem problem) => switch (problem) {
    DictationProblem.recordingOn => const _Card(
      'dictation-recording-on',
      'Stop the recording first',
      fades: true,
    ),
    DictationProblem.noMicrophone => _Card(
      'dictation-no-microphone',
      'No microphone found',
      actions: [('Sound settings', () => unawaited(openMicrophoneSettings()))],
    ),
    DictationProblem.microphoneDenied when AppPlatform.isSnap => const _Card(
      'dictation-microphone-denied',
      'Kapy Notes can’t use the microphone',
      detail: snapMicrophoneOff,
    ),
    DictationProblem.microphoneDenied => _Card(
      'dictation-microphone-denied',
      'Kapy Notes can’t use the microphone',
      actions: [('Open Settings', () => unawaited(_openMicrophone()))],
    ),
    DictationProblem.speechDenied => _Card(
      'dictation-speech-denied',
      'Kapy Notes can’t use speech recognition',
      actions: [
        (
          'Open Settings',
          () => unawaited(
            const Permissions().openSettings(AppPermission.speechRecognition),
          ),
        ),
      ],
    ),
    DictationProblem.preparing => const _Card(
      'dictation-preparing',
      'Getting ready to listen. Try again in a minute',
      fades: true,
    ),
    DictationProblem.nothingHeard => const _Card(
      'dictation-nothing-heard',
      'Didn’t catch anything. Try again',
      fades: true,
    ),
    DictationProblem.failed => const _Card(
      'dictation-failed',
      'Couldn’t turn that into words. Try again',
      fades: true,
    ),
    DictationProblem.unavailable || DictationProblem.needsDownload => _Card(
      'dictation-unavailable',
      'Typing with your voice isn’t available on $kapyThisDevice',
      fades: true,
    ),
  };

  _Card _downloadCard() {
    final store = _dictation.models;
    final model = _dictation.speechModel;
    if (store == null || model == null) {
      return _problemCard(DictationProblem.unavailable);
    }
    final state = store.stateOf(model);
    if (state.isBusy) {
      return _Card(
        'dictation-downloading',
        'Downloading the speech model… ${(state.progress * 100).floor()}%',
        actions: [('Hide', _dismiss)],
      );
    }
    return switch (state.status) {
      LocalModelStatus.ready => _Card(
        'dictation-download-ready',
        AppPlatform.hasPointer
            ? 'Ready. Click the mic and speak'
            : 'Ready. Tap the mic and speak',
        fades: true,
      ),
      LocalModelStatus.waitingForWifi => _Card(
        'dictation-download-wifi',
        'The speech model downloads when you’re on Wi-Fi',
        actions: [('Hide', _dismiss)],
      ),
      LocalModelStatus.failed => _Card(
        'dictation-download-failed',
        'Couldn’t download the speech model',
        actions: [
          ('Try again', () => unawaited(_download())),
          ('Not now', _dismiss),
        ],
      ),
      _ => _Card(
        'dictation-download',
        'To type with your voice on $kapyThisDevice, download the speech '
            'model',
        detail: 'A one-time ${fileSize(model.bytes)} download',
        actions: [
          ('Download', () => unawaited(_download())),
          ('Not now', _dismiss),
        ],
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final active = _dictation.isActive(_owner);
    final phase = active ? _dictation.phase : DictationPhase.idle;
    final listening =
        phase == DictationPhase.listening || phase == DictationPhase.starting;
    final recording = Theme.of(context).colorScheme.error;
    final enabled = widget.enabled;
    final tooltip = switch (phase) {
      DictationPhase.listening ||
      DictationPhase.starting => AppPlatform.hasPointer ? 'Stop  Esc' : 'Stop',
      DictationPhase.working => 'Writing it out…',
      DictationPhase.idle => 'Type with your voice',
    };
    final ShapeBorder shape = widget.round
        ? const CircleBorder()
        : RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.control),
          );
    final Widget face = switch (phase) {
      DictationPhase.working => const BusyPie(),
      DictationPhase.listening || DictationPhase.starting => DecoratedBox(
        key: const ValueKey('dictation-stop'),
        decoration: BoxDecoration(
          color: recording,
          borderRadius: BorderRadius.circular(2),
        ),
        child: const SizedBox.square(dimension: 10),
      ),
      DictationPhase.idle => KapyIcon(
        KapyIcons.micRounded,
        size: 16,
        color: enabled ? palette.textSecondary : palette.textTertiary,
      ),
    };
    final level = phase == DictationPhase.listening ? _dictation.level : 0.0;
    _area = context
        .dependOnInheritedWidgetOfExactType<_DictationAreaScope>()
        ?.link;
    final button = Tooltip(
      message: tooltip,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: listening ? 'Stop dictating' : 'Type with your voice',
        child: Material(
          key: const ValueKey('dictation-mic'),
          color: listening
              ? recording.withValues(alpha: 0.12)
              : Colors.transparent,
          shape: shape,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            canRequestFocus: false,
            onTap: enabled && phase != DictationPhase.working ? _tap : null,
            child: SizedBox.square(
              dimension: widget.extent,
              child: Center(child: face),
            ),
          ),
        ),
      ),
    );
    return TapRegion(
      groupId: _link,
      onTapOutside: (_) {
        final card = _card();
        if (card != null && card.actions.isNotEmpty && !_isDownloadBusy) {
          _dismiss();
        }
      },
      child: OverlayPortal(
        controller: _portal,
        overlayChildBuilder: (context) {
          final card = _card();
          if (card == null) return const SizedBox.shrink();
          return CompositedTransformFollower(
            link: _area ?? _link,
            targetAnchor: Alignment.topRight,
            followerAnchor: Alignment.bottomRight,
            offset: const Offset(0, -6),
            child: Align(
              alignment: Alignment.bottomRight,
              child: TapRegion(groupId: _link, child: _cardView(card)),
            ),
          );
        },
        child: CompositedTransformTarget(
          link: _link,
          child: KeepsKeyboard(
            child: CustomPaint(
              foregroundPainter: level > 0
                  ? _LevelRing(
                      color: recording,
                      level: level,
                      round: widget.round,
                    )
                  : null,
              child: button,
            ),
          ),
        ),
      ),
    );
  }

  bool get _isDownloadBusy {
    final model = _dictation.speechModel;
    final store = _dictation.models;
    return model != null && store != null && store.stateOf(model).isBusy;
  }

  Widget _cardView(_Card card) {
    final palette = context.palette;
    return KeepsKeyboard(
      child: Container(
        key: ValueKey(card.key),
        constraints: const BoxConstraints(maxWidth: 260),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: palette.menuBackground,
          border: Border.fromBorderSide(palette.menuEdge),
          borderRadius: BorderRadius.circular(AppRadii.surface),
          boxShadow: AppPlatform.hasPointer
              ? palette.menuShadow
              : [
                  BoxShadow(
                    color: palette.shadowAt(0x80),
                    offset: const Offset(0, 16),
                    blurRadius: 32,
                    spreadRadius: -16,
                  ),
                ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              card.text,
              style: TextRole.body.inColor(palette.textPrimary, touch: false),
            ),
            if (card.detail case final detail?)
              Text(detail, style: TextRole.meta.inColor(palette.textTertiary)),
            if (card.actions.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Wrap(
                  spacing: 14,
                  children: [
                    for (final (index, (label, onTap)) in card.actions.indexed)
                      InkWell(
                        key: ValueKey('${card.key}-$index'),
                        canRequestFocus: false,
                        borderRadius: BorderRadius.circular(AppRadii.control),
                        onTap: onTap,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text(
                            label,
                            style: TextRole.secondary.inColor(
                              index == 0
                                  ? palette.accentText
                                  : palette.textSecondary,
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
    );
  }
}

/// One thing the mic says: its words, a quieter line under them, and what
/// can be done about it, the first of which is the one to do.
class _Card {
  const _Card(
    this.key,
    this.text, {
    this.detail,
    this.actions = const [],
    this.fades = false,
  });

  final String key;
  final String text;
  final String? detail;
  final List<(String, VoidCallback)> actions;

  /// Goes by itself after a few seconds, as there's nothing to do about it.
  final bool fades;
}

/// A ring just outside the mic that widens as the voice gets louder, so a
/// person can see they are heard before any words appear.
class _LevelRing extends CustomPainter {
  const _LevelRing({
    required this.color,
    required this.level,
    required this.round,
  });

  final Color color;
  final double level;
  final bool round;

  @override
  void paint(Canvas canvas, Size size) {
    final spread = 1 + 2.5 * level;
    final rect = (Offset.zero & size).inflate(spread);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..color = color.withValues(alpha: 0.25 + 0.45 * level);
    if (round) {
      canvas.drawOval(rect, paint);
    } else {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          rect,
          Radius.circular(AppRadii.control + spread),
        ),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_LevelRing old) =>
      old.level != level || old.color != color || old.round != round;
}
