import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../audio/voice_recording_controller.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../speech/moments.dart' show formatVoiceDuration;
import '../compact_icon_button.dart';
import '../tonal_button.dart';

/// The strip that replaces the formatting row while a recording is running.
///
/// It takes the footer's place rather than floating over the note, because a
/// recording is a thing the note is doing, not a modal state of the app — and
/// because anything overlaying the text would cover the words being described.
class VoiceRecordingBar extends StatefulWidget {
  const VoiceRecordingBar({
    super.key,
    required this.session,
    this.onPause,
    this.onResume,
    this.onStop,
    this.onCancel,
    this.onKeep,
    this.onChooseMicrophone,
  });

  final VoiceRecordingSession session;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final VoidCallback? onStop;
  final VoidCallback? onCancel;

  /// Keep recording through a silent microphone; see
  /// [VoiceRecordingSession.heldAt].
  final VoidCallback? onKeep;
  final VoidCallback? onChooseMicrophone;

  @override
  State<VoiceRecordingBar> createState() => _VoiceRecordingBarState();
}

class _VoiceRecordingBarState extends State<VoiceRecordingBar> {
  /// Four seconds at the recorder's 10 Hz sampling cadence.
  ///
  /// Fixed for the whole session, so a thirty-minute recording costs exactly
  /// the same to draw as its first second.
  static const int _historyLength = 40;

  late final List<double> _levels = List.filled(
    _historyLength,
    0,
    growable: true,
  );
  late int _sampleSequence = widget.session.sampleSequence;
  late String _noteId = widget.session.noteId;

  @override
  void initState() {
    super.initState();
    if (_sampleSequence > 0) _pushLevel(widget.session.level);
  }

  @override
  void didUpdateWidget(VoiceRecordingBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final session = widget.session;
    if (session.noteId != _noteId || session.sampleSequence < _sampleSequence) {
      _levels.fillRange(0, _levels.length, 0);
      _noteId = session.noteId;
      _sampleSequence = 0;
    }
    if (session.sampleSequence != _sampleSequence) {
      _pushLevel(session.level);
      _sampleSequence = session.sampleSequence;
    }
  }

  void _pushLevel(double value) {
    _levels.removeAt(0);
    _levels.add(value.clamp(0.0, 1.0));
  }

  /// What the bar says it is doing. The distinction that matters is between a
  /// pause the user chose and one a phone call forced: only the second needs
  /// telling, because only it requires an action to undo. A microphone that
  /// gives no sound is told too, while there is still time to fix it.
  String get _status {
    final session = widget.session;
    if (session.finishing) return 'Saving voice note…';
    if (session.starting) return 'Starting…';
    if (session.interrupted) return 'Recording interrupted';
    if (session.paused) return 'Recording paused';
    if (session.silent) return 'No sound coming in';
    final left = VoiceRecordingController.maxDuration - session.elapsed;
    if (session.elapsed >= VoiceRecordingController.warnAfter) {
      return '${formatVoiceDuration(left)} left';
    }
    return 'Recording';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final session = widget.session;
    final active =
        !session.starting &&
        !session.paused &&
        !session.interrupted &&
        !session.finishing;
    final heldAt = active ? session.heldAt : null;
    final elapsed = formatVoiceDuration(heldAt ?? session.elapsed);
    final barHeight = AppControlMetrics.scaleBar(
      context,
      AppControlMetrics.footerHeight,
    );
    // It takes the footer's place, so it takes the footer's edge with it: the
    // strip runs to the bottom of the screen and holds its controls above the
    // home indicator.
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: '$_status, $elapsed',
      // Once, as the clock stops: kept on, the label would be spoken again
      // with every second.
      liveRegion: session.interrupted || session.finishing || heldAt != null,
      child: Container(
        height: heldAt == null ? barHeight + bottomInset : null,
        constraints: heldAt == null
            ? null
            : BoxConstraints(minHeight: barHeight + bottomInset),
        padding: heldAt == null
            ? EdgeInsets.fromLTRB(12, 0, 12, bottomInset)
            : EdgeInsets.fromLTRB(12, 6, 12, bottomInset + 6),
        decoration: BoxDecoration(
          color: palette.surfaceBackground.withMultipliedAlpha(0.98),
          border: Border(
            top: BorderSide(
              color: palette.separator,
              width: AppHairline.of(context),
            ),
          ),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 440;
            if (heldAt != null) {
              return _SilentHold(
                status: _status,
                elapsed: elapsed,
                // Its choices and Stop need more room than the live bar's.
                compact: constraints.maxWidth < 540,
                onKeep: widget.onKeep,
                onChooseMicrophone: widget.onChooseMicrophone,
                onDiscard: widget.onCancel,
                onStop: widget.onStop,
              );
            }
            return Row(
              children: [
                _RecordingDot(level: session.level, active: active),
                const SizedBox(width: 8),
                if (!compact) ...[
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 150),
                    child: Text(
                      _status,
                      key: const ValueKey('recording-status'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppTypeScale.control,
                        fontWeight: AppWeight.font(AppWeight.regular),
                        fontVariations: AppWeight.wght(AppWeight.regular),
                        color: active
                            ? palette.textPrimary
                            : palette.textSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: _LiveWaveform(
                    levels: List.unmodifiable(_levels),
                    active: active,
                    finishing: session.finishing,
                    silent: session.silent,
                    status: _status,
                    showStatus: compact,
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  elapsed,
                  key: const ValueKey('recording-elapsed'),
                  style: TextStyle(
                    fontSize: AppTypeScale.control,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    fontWeight: AppWeight.font(AppWeight.regular),
                    fontVariations: AppWeight.wght(AppWeight.regular),
                    color: palette.textPrimary,
                  ),
                ),
                if (!session.finishing) ...[
                  const SizedBox(width: 8),
                  _RecordingActions(
                    paused: session.paused || session.interrupted,
                    onPause: widget.onPause,
                    onResume: widget.onResume,
                    onCancel: widget.onCancel,
                    onStop: widget.onStop,
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

/// A microphone that has given no sound at all: the clock stops where it was
/// and the bar asks what to do, rather than counting up over nothing. Never
/// decided for the person, because the recording carries on underneath and
/// sound arriving takes the bar back to recording by itself. Stop stays
/// where it always is, so one press there still ends the recording.
class _SilentHold extends StatelessWidget {
  const _SilentHold({
    required this.status,
    required this.elapsed,
    required this.compact,
    this.onKeep,
    this.onChooseMicrophone,
    this.onDiscard,
    this.onStop,
  });

  final String status;
  final String elapsed;

  /// Too narrow for the words and the three choices on one line, as a phone
  /// is, so the choices go on a line of their own.
  final bool compact;
  final VoidCallback? onKeep;
  final VoidCallback? onChooseMicrophone;
  final VoidCallback? onDiscard;
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final stop = _StopButton(onPressed: onStop);
    final style = TextStyle(
      fontSize: AppTypeScale.control,
      fontWeight: AppWeight.font(AppWeight.regular),
      fontVariations: AppWeight.wght(AppWeight.regular),
      color: palette.textPrimary,
    );
    Widget words({required bool withStop}) => Row(
      children: [
        const _RecordingDot(level: 0, active: false),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            status,
            key: const ValueKey('recording-status'),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
        const SizedBox(width: 12),
        Text(
          elapsed,
          key: const ValueKey('recording-elapsed'),
          style: style.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
            color: palette.textSecondary,
          ),
        ),
        if (withStop) ...[const SizedBox(width: 8), stop],
      ],
    );
    final discard = TonalButton(
      key: const ValueKey('recording-discard-silent'),
      label: 'Discard',
      quiet: true,
      onPressed: onDiscard,
    );
    final onward = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TonalButton(
          key: const ValueKey('recording-choose-microphone'),
          // A phone picks its microphone itself; its Settings page is where
          // the app is allowed one.
          label: AppPlatform.isMobile ? 'Open Settings' : 'Choose microphone',
          quiet: true,
          onPressed: onChooseMicrophone,
        ),
        const SizedBox(width: 6),
        TonalButton(
          key: const ValueKey('recording-keep'),
          label: 'Keep recording',
          onPressed: onKeep,
        ),
      ],
    );
    if (compact) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              discard,
              const SizedBox(width: 6),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(fit: BoxFit.scaleDown, child: onward),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          words(withStop: true),
        ],
      );
    }
    return Row(
      children: [
        Expanded(child: words(withStop: false)),
        const SizedBox(width: 12),
        discard,
        const SizedBox(width: 6),
        onward,
        SizedBox(width: AppControlMetrics.footerButtonGap),
        stop,
      ],
    );
  }
}

/// The recording light responds to the same level as the waveform but never
/// blinks, so it confirms the microphone without becoming a distraction.
class _RecordingDot extends StatelessWidget {
  const _RecordingDot({required this.level, required this.active});

  final double level;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final recording = Theme.of(context).colorScheme.error;
    final response = active ? level.clamp(0.0, 1.0) : 0.0;
    return SizedBox.square(
      dimension: 12,
      child: Center(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          curve: Curves.easeOutCubic,
          width: 8 + response * 3,
          height: 8 + response * 3,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: active ? recording : palette.textTertiary,
          ),
        ),
      ),
    );
  }
}

class _LiveWaveform extends StatelessWidget {
  const _LiveWaveform({
    required this.levels,
    required this.active,
    required this.finishing,
    required this.silent,
    required this.status,
    required this.showStatus,
  });

  final List<double> levels;
  final bool active;
  final bool finishing;

  /// A silent microphone draws a flat line, so on a narrow bar the warning
  /// takes the waveform's place.
  final bool silent;
  final String status;
  final bool showStatus;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final recording = Theme.of(context).colorScheme.error;
    final showOverlay = finishing || (showStatus && (!active || silent));
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      height: AppControlMetrics.footerButtonExtent - 8,
      decoration: BoxDecoration(
        color: active
            ? recording.withValues(alpha: 0.055)
            : palette.controlBackground.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(AppRadii.control),
        border: Border.all(
          color: active
              ? recording.withValues(alpha: 0.12)
              : palette.controlBorder.withValues(alpha: 0.72),
          width: AppHairline.of(context),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: RepaintBoundary(
              child: CustomPaint(
                key: const ValueKey('recording-waveform'),
                painter: RecordingWaveformPainter(
                  levels: levels,
                  color: recording,
                  active: active,
                ),
              ),
            ),
          ),
          if (showOverlay)
            ColoredBox(
              color: palette.controlBackground.withValues(alpha: 0.88),
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (finishing) ...[
                      SizedBox.square(
                        dimension: AppControlMetrics.iconInline,
                        child: CircularProgressIndicator(
                          strokeWidth: 1.75,
                          color: palette.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 7),
                    ],
                    if (showStatus)
                      Flexible(
                        child: Text(
                          status,
                          key: const ValueKey('recording-status'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppTypeScale.caption,
                            fontWeight: AppWeight.font(AppWeight.regular),
                            fontVariations: AppWeight.wght(
                              AppWeight.regular,
                              size: AppTypeScale.caption,
                            ),
                            color: palette.textSecondary,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _RecordingActions extends StatelessWidget {
  const _RecordingActions({
    required this.paused,
    this.onPause,
    this.onResume,
    this.onCancel,
    this.onStop,
  });

  final bool paused;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final VoidCallback? onCancel;
  final VoidCallback? onStop;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      _ActionSlot(
        child: CompactIconButton(
          extent: AppControlMetrics.footerButtonExtent,
          icon: KapyIcon(
            paused ? KapyIcons.playRounded : KapyIcons.pauseRounded,
            size: AppControlMetrics.footerIconAction,
          ),
          tooltip: paused ? 'Resume recording' : 'Pause recording',
          onPressed: paused ? onResume : onPause,
          foregroundColor: context.palette.textPrimary,
        ),
      ),
      _ActionSlot(
        child: CompactIconButton(
          extent: AppControlMetrics.footerButtonExtent,
          icon: KapyIcon(
            KapyIcons.deleteOutlined,
            size: AppControlMetrics.footerIconAction,
          ),
          tooltip: 'Discard recording',
          onPressed: onCancel,
          foregroundColor: context.palette.textSecondary,
        ),
      ),
      _StopButton(onPressed: onStop),
    ],
  );
}

class _ActionSlot extends StatelessWidget {
  const _ActionSlot({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(right: AppControlMetrics.footerButtonGap),
    child: child,
  );
}

class _StopButton extends StatelessWidget {
  const _StopButton({this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final extent = AppControlMetrics.footerButtonExtent;
    final recording = Theme.of(context).colorScheme.error;
    return Tooltip(
      message: 'Stop and keep recording',
      child: Semantics(
        button: true,
        label: 'Stop and keep recording',
        child: IconButton(
          key: const ValueKey('recording-stop'),
          onPressed: onPressed,
          icon: KapyIcon(
            KapyIcons.stopRounded,
            size: AppControlMetrics.footerIconAction,
          ),
          color: recording,
          padding: EdgeInsets.zero,
          constraints: BoxConstraints.tightFor(width: extent, height: extent),
          visualDensity: VisualDensity.standard,
          style: ButtonStyle(
            minimumSize: WidgetStatePropertyAll(Size.square(extent)),
            maximumSize: WidgetStatePropertyAll(Size.square(extent)),
            tapTargetSize: AppControlMetrics.iconButtonTapTargetSize,
            foregroundColor: WidgetStatePropertyAll(recording),
            backgroundColor: WidgetStateProperty.resolveWith((states) {
              final alpha = states.contains(WidgetState.pressed)
                  ? 0.22
                  : states.contains(WidgetState.hovered)
                  ? 0.17
                  : 0.12;
              return recording.withValues(alpha: alpha);
            }),
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            shape: WidgetStatePropertyAll(
              RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.control),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A bounded, live microphone history. New sound is brightest on the right;
/// older sound recedes so the direction is legible without an animated cursor.
class RecordingWaveformPainter extends CustomPainter {
  RecordingWaveformPainter({
    required this.levels,
    required this.color,
    required this.active,
  });

  final List<double> levels;
  final Color color;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    if (levels.isEmpty || size.width <= 0 || size.height <= 0) return;
    final slot = size.width / levels.length;
    final strokeWidth = math.min(3.0, math.max(1.0, slot * 0.52));
    final usableHeight = math.max(2.0, size.height - 2);
    final paint = Paint()
      ..strokeCap = StrokeCap.round
      ..strokeWidth = strokeWidth;

    for (var index = 0; index < levels.length; index++) {
      final level = levels[index].clamp(0.0, 1.0);
      // Square root expansion makes ordinary speech visible without making a
      // loud syllable slam into the edge of the meter.
      final height = 2 + math.sqrt(level) * (usableHeight - 2);
      final age = (index + 1) / levels.length;
      final alpha = (0.18 + age * 0.72) * (active ? 1 : 0.42);
      final x = slot * index + slot / 2;
      paint.color = color.withValues(alpha: alpha);
      canvas.drawLine(
        Offset(x, (size.height - height) / 2),
        Offset(x, (size.height + height) / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(RecordingWaveformPainter oldDelegate) {
    return !identical(levels, oldDelegate.levels) ||
        color != oldDelegate.color ||
        active != oldDelegate.active;
  }
}
