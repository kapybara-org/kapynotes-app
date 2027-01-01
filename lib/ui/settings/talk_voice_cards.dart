import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../ai/kapy_ai.dart';
import '../../ai/talk/talk_protocol.dart';
import '../../audio/in_app_sound.dart';
import '../../audio/voice_player.dart';
import '../../audio/voice_preview.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../settings_rows.dart';

class TalkVoiceCards extends StatefulWidget {
  const TalkVoiceCards({
    super.key,
    required this.ai,
    this.language,
    this.notes,
    this.createPlayer,
  });

  final KapyAi ai;
  final String? language;
  final VoicePlayer? notes;
  final VoicePlayerBackend Function()? createPlayer;

  @override
  State<TalkVoiceCards> createState() => _TalkVoiceCardsState();
}

class _TalkVoiceCardsState extends State<TalkVoiceCards>
    with WidgetsBindingObserver {
  VoicePreview? _preview;
  int _request = 0;
  Future<void>? _stopping;
  String? _playing;
  String? _failed;

  bool get _inCall => widget.ai.inCall || inAppSound.callOn;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.ai.addListener(_callChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (ModalRoute.isCurrentOf(context) == false) _stop();
  }

  @override
  void didUpdateWidget(TalkVoiceCards oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.ai != oldWidget.ai) {
      oldWidget.ai.removeListener(_callChanged);
      widget.ai.addListener(_callChanged);
      _stop();
    }
  }

  void _callChanged() {
    if (_inCall) _finish();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _finish();
  }

  @override
  void dispose() {
    widget.ai.removeListener(_callChanged);
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    super.dispose();
  }

  void _stop() {
    _request++;
    _playing = null;
    if (_preview case final preview?) _stopping = preview.dispose();
    _preview = null;
  }

  void _finish({bool failed = false}) {
    if (_playing == null) return;
    setState(() {
      if (failed) _failed = _playing;
      _stop();
    });
  }

  Future<void> _choose(String name) async {
    final stop = _playing == name;
    _stop();
    widget.ai.talkVoice = name;
    setState(() => _failed = null);
    if (stop || _inCall) return;

    final request = _request;
    _playing = name;
    final asset = voicePreviewAsset(
      name,
      widget.language,
      WidgetsBinding.instance.platformDispatcher.locale.languageCode,
    );
    try {
      await _stopping;
      if (request != _request) return;
      await widget.notes?.pause();
      if (request != _request) return;
      if (_inCall) return _finish();
      final preview = _preview = VoicePreview(
        player: widget.createPlayer?.call(),
      );
      await preview.play(asset).timeout(const Duration(seconds: 20));
      if (request == _request) _finish();
    } catch (_) {
      if (request == _request) _finish(failed: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final calling = _inCall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final voice in talkVoices.entries) ...[
          if (voice.key != talkVoices.keys.first) const SizedBox(height: 8),
          _VoiceCard(
            name: voice.key,
            description: voice.value,
            selected: voice.key == widget.ai.talkVoice,
            playing: voice.key == _playing,
            calling: calling,
            failed: voice.key == _failed,
            onTap: () => _choose(voice.key),
          ),
        ],
      ],
    );
  }
}

class _VoiceCard extends StatelessWidget {
  const _VoiceCard({
    required this.name,
    required this.description,
    required this.selected,
    required this.playing,
    required this.calling,
    required this.failed,
    required this.onTap,
  });

  final String name;
  final String description;
  final bool selected;
  final bool playing;
  final bool calling;
  final bool failed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final pointer = AppPlatform.hasPointer;
    final message = calling && selected
        ? 'For your next call'
        : failed
        ? 'Couldn’t play the preview. Try again.'
        : null;
    return Semantics(
      key: ValueKey('kapy-ai-voice-$name'),
      button: true,
      selected: selected,
      label: '$name, $description',
      value: playing ? 'Playing' : message,
      hint: calling
          ? 'Choose for your next call'
          : playing
          ? 'Stop preview'
          : selected
          ? 'Play preview'
          : 'Choose and play preview',
      onTap: onTap,
      excludeSemantics: true,
      child: Material(
        color: palette.cardBackground,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SettingsMetrics.cardRadius),
          side: selected
              ? palette.focusEdge
              : BorderSide(
                  color: palette.increasedContrast
                      ? palette.controlBorder
                      : palette.pageBorder,
                ),
        ),
        child: InkWell(
          onTap: onTap,
          hoverColor: palette.hoverWash,
          focusColor: palette.highlightOn(palette.cardBackground),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: SettingsMetrics.inset,
              vertical: pointer ? 12 : 16,
            ),
            child: Row(
              children: [
                if (!calling) ...[
                  Container(
                    width: pointer ? 36 : 42,
                    height: pointer ? 36 : 42,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: selected ? palette.accentFill : palette.hoverWash,
                    ),
                    child: KapyIcon(
                      playing ? KapyIcons.stopRounded : KapyIcons.playRounded,
                      color: selected ? palette.onAccent : palette.textPrimary,
                      size: pointer ? 20 : 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: SettingsRowCopy(
                    title: playing ? '$name · Playing' : name,
                    titleWeight: AppWeight.semibold,
                    subtitle: message == null
                        ? description
                        : '$description\n$message',
                    subtitleColor: palette.textSecondary,
                    maxSubtitleLines: null,
                  ),
                ),
                const SizedBox(width: 8),
                KapyIcon(
                  selected
                      ? KapyIcons.checkCircleRounded
                      : KapyIcons.radioUncheckedRounded,
                  size: pointer ? 20 : 24,
                  color: selected ? palette.accentText : palette.textTertiary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
