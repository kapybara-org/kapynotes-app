import 'dart:async';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../../ai/kapy_ai.dart';
import '../../ai/talk/kapy_talk.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../meeting_control.dart' show controlTime;
import '../page_row_chip.dart';
import '../split_view.dart' show PageStart;
import 'kapy_ai_panel.dart' show KapyAiPanelController;

/// A call with Kapy that goes on away from its own view: its time, which
/// leads back to it, Mute and End, on the recording row's chips.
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

  String get _where {
    final talk = widget.talk;
    final began = talk.began;
    if (talk.reconnecting) return 'Reconnecting';
    if (began == null) return 'Ringing Kapy…';
    if (talk.phase == TalkPhase.paused) return 'Paused';
    final time = clock.now().difference(began);
    return controlTime(time.isNegative ? Duration.zero : time);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = !AppPlatform.hasPointer;
    return ListenableBuilder(
      listenable: widget.talk,
      builder: (context, _) {
        final talk = widget.talk;
        final where = _where;
        final held = talk.recording
            ? 'Muted while you record'
            : talk.heldOff
            ? 'Muted while this plays'
            : null;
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
                  phone: phone,
                  label: 'Kapy · $where',
                  semantics: 'Talking with Kapy, $where. Show the call',
                  tooltip: phone ? null : 'Show the call',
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
                  phone: phone,
                  label: talk.silent ? 'Muted' : 'Mute',
                  semantics: held ?? 'Mute',
                  toggled: talk.silent,
                  tooltip: phone
                      ? null
                      : held ?? (talk.muted ? 'Unmute' : 'Mute'),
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
                  phone: phone,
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

/// The call's strip at the top of the page, or of a phone's app, while a call
/// goes on and Kapy AI is put away.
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
      kapyAi != null && kapyAi.inCall && !panel.isOpen;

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
