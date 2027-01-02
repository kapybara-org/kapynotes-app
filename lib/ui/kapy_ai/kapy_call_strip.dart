import 'dart:async';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/kapy_ai.dart';
import '../../ai/talk/kapy_talk.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../floating_glass.dart';
import '../meeting_control.dart' show controlTime;
import '../page_row_chip.dart';
import '../split_view.dart' show PageStart;
import 'kapy_call_inset.dart';
import 'kapy_ai_panel.dart' show KapyAiPanelController;

/// A call that goes on away from its own view.
class KapyCallStrip extends StatefulWidget {
  const KapyCallStrip({
    super.key,
    required this.talk,
    required this.onShow,
    required this.onEnd,
  });

  final KapyTalk talk;
  final VoidCallback onShow;
  final VoidCallback onEnd;

  @override
  State<KapyCallStrip> createState() => _KapyCallStripState();
}

class _KapyCallStripState extends State<KapyCallStrip> {
  late final Timer _tick;

  /// End's red, on which its white word reads in the light and the dark.
  static const _endRed = Color(0xFFC0332E);

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  String? get _time {
    final talk = widget.talk;
    final began = talk.began;
    if (began == null) return null;
    final time = clock.now().difference(began);
    return controlTime(time.isNegative ? Duration.zero : time);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ListenableBuilder(
      listenable: widget.talk,
      builder: (context, _) {
        final talk = widget.talk;
        final time = _time;
        final status = talk.reconnecting
            ? 'Reconnecting'
            : time == null
            ? 'Ringing Kapy…'
            : talk.phase == TalkPhase.paused
            ? 'Paused'
            : null;
        final held = talk.recording
            ? 'Muted while you record'
            : talk.heldOff
            ? 'Muted while this plays'
            : null;
        if (AppPlatform.isMobile) {
          return _CallPill(
            talk: talk,
            time: time,
            status: status ?? held ?? (talk.muted ? 'Muted' : null),
            held: held,
            onShow: widget.onShow,
            onEnd: widget.onEnd,
          );
        }
        // The phone's pill has a second line for the status. This chip has
        // one, and the time stays in it: a reconnect or a pause must not
        // hide how long the call has gone on.
        final where = time == null
            ? status!
            : status == null
            ? time
            : '$time · $status';
        return Padding(
          key: const ValueKey('kapy-call-strip'),
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
          child: Center(
            child: Wrap(
              spacing: 6,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: [
                PageRowChip(
                  key: const ValueKey('kapy-call-show'),
                  phone: false,
                  label: 'Kapy · $where',
                  semantics: 'Talking with Kapy, $where. Show the call',
                  tooltip: 'Show the call',
                  lead: KapyIcon(
                    KapyIcons.sparklesOutlined,
                    size: 13,
                    color: palette.textSecondary,
                  ),
                  tabular: true,
                  onTap: widget.onShow,
                ),
                PageRowChip(
                  key: const ValueKey('kapy-call-mute'),
                  phone: false,
                  label: talk.silent ? 'Muted' : 'Mute',
                  semantics: held ?? 'Mute',
                  toggled: talk.silent,
                  tooltip: held ?? (talk.muted ? 'Unmute' : 'Mute'),
                  lead: KapyIcon(
                    talk.silent
                        ? KapyIcons.micOffRounded
                        : KapyIcons.micRounded,
                    size: 13,
                    color: palette.textSecondary,
                  ),
                  onTap: talk.heldOff ? null : () => talk.mute(!talk.muted),
                ),
                PageRowChip(
                  key: const ValueKey('kapy-call-end'),
                  phone: false,
                  label: 'End',
                  semantics: 'End the call',
                  fill: _endRed,
                  color: Colors.white,
                  lead: const KapyIcon(
                    KapyIcons.callEndOutlined,
                    size: 13,
                    color: Colors.white,
                  ),
                  onTap: widget.onEnd,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _CallPill extends StatelessWidget {
  const _CallPill({
    required this.talk,
    required this.time,
    required this.status,
    required this.held,
    required this.onShow,
    required this.onEnd,
  });

  final KapyTalk talk;
  final String? time;
  final String? status;
  final String? held;
  final VoidCallback onShow;
  final VoidCallback onEnd;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ink = palette.textPrimary;
    final muted = talk.silent;
    final where = [time, status].nonNulls.join(', ');
    return FloatingGlass(
      key: const ValueKey('kapy-call-strip'),
      role: GlassRole.bar,
      look: GlassLook.of(context),
      child: SizedBox(
        height: KapyCallInset.height,
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                key: const ValueKey('kapy-call-show'),
                button: true,
                label: 'Talking with Kapy, $where. Show the call',
                excludeSemantics: true,
                onTap: onShow,
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    onTap: onShow,
                    customBorder: const StadiumBorder(),
                    child: Container(
                      height: double.infinity,
                      padding: const EdgeInsets.only(left: 20, right: 8),
                      child: Row(
                        children: [
                          if (held == null) ...[
                            _Voice(talk: talk),
                            const SizedBox(width: 12),
                          ],
                          Expanded(
                            child: FittedBox(
                              alignment: Alignment.centerLeft,
                              fit: BoxFit.scaleDown,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        time == null ? status! : 'Kapy',
                                        style: TextRole.title.style(palette),
                                      ),
                                      if (time case final elapsed?) ...[
                                        const SizedBox(width: 10),
                                        Text(
                                          elapsed,
                                          style: TextRole.row.inColor(
                                            palette.textSecondary,
                                            tabular: true,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  if (time != null && status != null)
                                    Text(
                                      status!,
                                      style: TextRole.secondary.inColor(ink),
                                    ),
                                ],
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
            _Circle(
              key: const ValueKey('kapy-call-mute'),
              label: held ?? 'Mute',
              toggled: muted,
              fill: muted ? ink : palette.fillControl,
              icon: muted ? KapyIcons.micOffRounded : KapyIcons.micRounded,
              color: muted ? palette.cardBackground : ink,
              onTap: held != null ? null : () => talk.mute(!talk.muted),
            ),
            const SizedBox(width: 14),
            _Circle(
              key: const ValueKey('kapy-call-end'),
              label: 'End the call',
              fill: Theme.of(context).colorScheme.error,
              icon: KapyIcons.callEndOutlined,
              color: Colors.white,
              onTap: onEnd,
            ),
            const SizedBox(width: 8),
          ],
        ),
      ),
    );
  }
}

class _Circle extends StatelessWidget {
  const _Circle({
    super.key,
    required this.label,
    required this.fill,
    required this.color,
    required this.icon,
    required this.onTap,
    this.toggled,
  });

  final String label;
  final Color fill;
  final Color color;
  final KapyIconData icon;
  final VoidCallback? onTap;
  final bool? toggled;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    button: true,
    toggled: toggled,
    enabled: onTap != null,
    excludeSemantics: true,
    onTap: onTap,
    child: Material(
      color: fill,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox.square(
          dimension: 44,
          child: Center(child: KapyIcon(icon, color: color, size: 22)),
        ),
      ),
    ),
  );
}

class _Voice extends StatefulWidget {
  const _Voice({required this.talk});
  final KapyTalk talk;

  @override
  State<_Voice> createState() => _VoiceState();
}

class _VoiceState extends State<_Voice> {
  Timer? _sample;
  final _levels = List<double>.filled(5, 0, growable: true);
  bool _kapy = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sample?.cancel();
    if (MediaQuery.disableAnimationsOf(context)) return;
    _sample = Timer.periodic(const Duration(milliseconds: 80), (_) {
      final voice = widget.talk.voiceLevel;
      if (voice.level == 0 && _levels.every((level) => level == 0)) return;
      setState(() {
        _kapy = voice.kapy;
        _levels.removeAt(0);
        _levels.add(voice.level);
      });
    });
  }

  @override
  void dispose() {
    _sample?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final quiet = MediaQuery.disableAnimationsOf(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 5; i++)
          AnimatedContainer(
            duration: quiet ? Duration.zero : const Duration(milliseconds: 100),
            margin: const EdgeInsets.symmetric(horizontal: 1.5),
            width: 3,
            height:
                [7.0, 15.0, 23.0, 13.0, 7.0][i] + (quiet ? 0 : 12 * _levels[i]),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(2),
              color: _kapy ? palette.accentText : palette.textPrimary,
            ),
          ),
      ],
    );
  }
}

/// The call's strip at the top of a computer's page.
class KapyCallRow extends StatelessWidget {
  const KapyCallRow({
    super.key,
    required this.kapyAi,
    required this.panel,
    required this.onShow,
    required this.onEnd,
  });

  final KapyAi? kapyAi;
  final KapyAiPanelController panel;
  final VoidCallback onShow;
  final VoidCallback onEnd;

  /// Whether the strip stands there now.
  static bool shows(KapyAi? kapyAi, KapyAiPanelController panel) =>
      AppPlatform.hasPointer &&
      kapyAi != null &&
      kapyAi.inCall &&
      !panel.isOpen;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([?kapyAi, panel]),
    builder: (context, _) {
      final talk = kapyAi?.talk;
      if (talk == null || !shows(kapyAi, panel)) return const SizedBox.shrink();
      return Padding(
        padding: EdgeInsets.only(left: PageStart.of(context)),
        child: KapyCallStrip(talk: talk, onShow: onShow, onEnd: onEnd),
      );
    },
  );
}
