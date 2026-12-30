import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../data/note_attachment.dart';
import '../../meetings/meeting_folder.dart';
import '../../meetings/meeting_player.dart';
import '../../meetings/meeting_timeline.dart';
import '../../meetings/meeting_words.dart';
import '../compact_icon_button.dart';
import '../side_panel.dart';
import 'meeting_block.dart'
    show
        meetingClockTime,
        meetingSoundGone,
        meetingSoundKept,
        meetingUnwrittenIn;

/// Kept together on one line, so "stay." is never left on its own.
const String _wordsStay = 'The\u00A0words\u00A0stay.';

/// One row of the words: a run of lines by one speaker, or a stretch that
/// wasn't recorded.
class _Run {
  _Run.said(this.speaker, this.ms, this.text) : gap = null;
  _Run.gap(this.ms, int length) : speaker = null, text = '', gap = length;

  final int? speaker;
  final int ms;
  final String text;
  final int? gap;
}

/// Runs by one speaker are joined while they follow within this long.
const int _joinWithin = 20000;

List<_Run> _runs(NoteMeetingRef ref) {
  final runs = <_Run>[];
  final gaps = [...ref.gaps];
  int? speaker;
  var end = 0;
  final buffer = StringBuffer();
  var start = 0;
  void flush() {
    if (speaker != null && buffer.isNotEmpty) {
      runs.add(_Run.said(speaker, start, buffer.toString()));
    }
    buffer.clear();
    speaker = null;
  }

  for (final segment
      in ref.transcript?.segments ?? const <TranscriptSegment>[]) {
    while (gaps.isNotEmpty && gaps.first.$1 <= segment.s) {
      flush();
      final (at, length) = gaps.removeAt(0);
      runs.add(_Run.gap(at, length));
    }
    final who = segment.speaker ?? meetingOthers;
    if (who != speaker || segment.s - end > _joinWithin) {
      flush();
      speaker = who;
      start = segment.s;
    } else {
      buffer.write(' ');
    }
    buffer.write(segment.t.trim());
    end = segment.e;
  }
  flush();
  for (final (at, length) in gaps) {
    runs.add(_Run.gap(at, length));
  }
  return runs;
}

/// A meeting's words, with who said them and when, and its sound where this
/// computer still has it: the Transcript panel beside the meeting's note.
class MeetingTranscript extends StatefulWidget {
  const MeetingTranscript({
    super.key,
    required this.ref,
    required this.thisDevice,
    required this.sound,
    required this.player,
    required this.onClose,
    this.atMs,
    this.keptDays,
    this.displayTime = _local,
  });

  static DateTime _local(DateTime instant) => instant.toLocal();

  /// An instant in the time zone the person's notes are dated in.
  final DateTime Function(DateTime instant) displayTime;

  final NoteMeetingRef ref;

  /// Where to start: a timeline row's or a decision's moment.
  final int? atMs;

  /// What this computer is called, to tell whether it holds the sound.
  final String thisDevice;

  /// The meeting's tracks on this computer, or null where they aren't.
  final Future<MeetingTracks?> Function(NoteMeetingRef ref) sound;

  /// Makes the player the sound plays through.
  final MeetingPlayer Function() player;

  final VoidCallback onClose;

  /// How many days this computer keeps a meeting's sound, or null for
  /// always.
  final int? keptDays;

  @override
  State<MeetingTranscript> createState() => _MeetingTranscriptState();
}

enum _Sound { looking, here, elsewhere, gone }

class _MeetingTranscriptState extends State<MeetingTranscript> {
  late final MeetingPlayer _player = widget.player();
  _Sound _sound = _Sound.looking;
  final _target = GlobalKey();
  late List<_Run> _rows = _runs(widget.ref);

  bool get _here =>
      widget.ref.device.isEmpty || widget.ref.device == widget.thisDevice;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
    _scrollToTarget();
  }

  @override
  void didUpdateWidget(MeetingTranscript oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.ref.hash != widget.ref.hash) {
      _rows = _runs(widget.ref);
      unawaited(_open());
    } else if (oldWidget.ref.transcript != widget.ref.transcript) {
      _rows = _runs(widget.ref);
    }
    if (oldWidget.atMs != widget.atMs ||
        oldWidget.ref.hash != widget.ref.hash) {
      _scrollToTarget();
      final at = widget.atMs;
      if (at != null && _player.ready) unawaited(_player.play(fromMs: at));
    }
  }

  void _scrollToTarget() {
    if (widget.atMs == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _target.currentContext;
      if (target != null && target.mounted) {
        unawaited(
          Scrollable.ensureVisible(
            target,
            alignment: 0.2,
            duration: Duration.zero,
          ),
        );
      }
    });
  }

  Future<void> _open() async {
    if (widget.ref.stage == MeetingNoteStage.soundGone) {
      return setState(() => _sound = _Sound.gone);
    }
    setState(() => _sound = _here ? _Sound.looking : _Sound.elsewhere);
    if (!_here) return;
    final tracks = await widget.sound(widget.ref);
    final opened = tracks != null && await _player.open(tracks);
    if (!mounted) return;
    setState(() => _sound = opened ? _Sound.here : _Sound.gone);
    final at = widget.atMs;
    if (opened && at != null) await _player.seek(at);
  }

  @override
  void dispose() {
    unawaited(_player.pause());
    _player.dispose();
    super.dispose();
  }

  int? get _targetRow {
    final at = widget.atMs;
    if (at == null) return null;
    int? found;
    for (var i = 0; i < _rows.length; i++) {
      if (_rows[i].ms <= at) found = i;
    }
    return found ?? 0;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ref = widget.ref;
    String clock(int ms) => meetingClockTime(ref, ms, widget.displayTime);
    final target = _targetRow;
    final segments = ref.transcript?.segments ?? const [];
    // Over the whole page of a narrow window it leads with the way back to
    // the note, in place of the ×.
    final back = SidePanelDock.fills(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SidePanelHeader(
          leading: back
              ? CompactIconButton(
                  key: const ValueKey('meeting-transcript-close'),
                  tooltip: 'Back to note',
                  extent: SidePanelHeader.button.extent,
                  radius: SidePanelHeader.button.radius,
                  onPressed: widget.onClose,
                  icon: const KapyIcon(KapyIcons.arrowBackRounded, size: 16),
                )
              : null,
          title: 'Transcript',
          actions: [
            if (segments.isNotEmpty)
              CompactIconButton(
                key: const ValueKey('meeting-transcript-copy'),
                tooltip: 'Copy what was said',
                extent: SidePanelHeader.button.extent,
                radius: SidePanelHeader.button.radius,
                onPressed: () => unawaited(
                  Clipboard.setData(
                    ClipboardData(
                      text: meetingScript(
                        segments,
                        time: (ms) => meetingSoundAt(ref, ms),
                      ),
                    ),
                  ),
                ),
                icon: const KapyIcon(KapyIcons.copyRounded, size: 16),
              ),
            if (!back)
              CompactIconButton(
                key: const ValueKey('meeting-transcript-close'),
                tooltip: 'Close',
                extent: SidePanelHeader.button.extent,
                radius: SidePanelHeader.button.radius,
                onPressed: widget.onClose,
                icon: const KapyIcon(KapyIcons.closeRounded, size: 16),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: _soundRow(context),
        ),
        Container(height: AppHairline.of(context), color: palette.pageBorder),
        Expanded(
          child: _rows.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      _empty(ref),
                      textAlign: TextAlign.center,
                      style: chromeStyle(
                        size: 13,
                        line: 18,
                        weight: AppWeight.regular,
                        color: palette.textSecondary,
                      ),
                    ),
                  ),
                )
              : SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
                  child: ValueListenableBuilder<int>(
                    valueListenable: _player.position,
                    builder: (context, position, _) {
                      final playing = _player.playing;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < _rows.length; i++)
                            _RunRow(
                              key: i == target ? _target : null,
                              run: _rows[i],
                              clock: clock(_rows[i].ms),
                              current:
                                  playing &&
                                  _rows[i].gap == null &&
                                  _rows[i].ms <= position &&
                                  (i + 1 == _rows.length ||
                                      _rows[i + 1].ms > position),
                              onTap:
                                  _sound == _Sound.here && _rows[i].gap == null
                                  ? () => unawaited(
                                      _player.play(fromMs: _rows[i].ms),
                                    )
                                  : null,
                            ),
                        ],
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }

  String _empty(NoteMeetingRef ref) => switch (ref.stage) {
    MeetingNoteStage.words => 'Writing down what was said…',
    MeetingNoteStage.needsSpeech when ref.language != null =>
      '${meetingUnwrittenIn(ref.language!, _here ? 'this computer' : ref.device)}.',
    MeetingNoteStage.needsSpeech =>
      'What was said gets written down once ${_here ? 'this computer' : ref.device} is set up for it.',
    MeetingNoteStage.nothingSaid => 'Nothing anyone said was heard.',
    MeetingNoteStage.unwritten => 'What was said couldn’t be written down.',
    MeetingNoteStage.soundGone => '${meetingSoundGone(ref)}.',
    _ => 'Nothing was written down.',
  };

  Widget _soundRow(BuildContext context) {
    final palette = context.palette;
    final quiet = chromeStyle(
      size: 12.5,
      line: 16,
      weight: AppWeight.regular,
      color: palette.textSecondary,
    );
    final days = widget.keptDays;
    switch (_sound) {
      case _Sound.looking:
        return const SizedBox(height: 36);
      case _Sound.elsewhere:
        return Text(
          '${meetingSoundKept(widget.ref, widget.ref.device, widget.displayTime)}.',
          key: const ValueKey('meeting-sound-elsewhere'),
          style: quiet,
        );
      case _Sound.gone:
        return Text(
          widget.ref.stage == MeetingNoteStage.soundGone
              ? switch (widget.ref.soundUntil) {
                  final until? =>
                    'The sound was kept '
                        '${Duration(milliseconds: until - widget.ref.startedAt).inDays}'
                        ' days and is gone now.',
                  null => 'The sound is gone now.',
                }
              : days == null
              ? 'The sound is no longer on this computer. $_wordsStay'
              : 'The sound was kept $days days and is gone now. $_wordsStay',
          key: const ValueKey('meeting-sound-gone'),
          style: quiet,
        );
      case _Sound.here:
        return ListenableBuilder(
          listenable: _player,
          builder: (context, _) => _PlayerRow(player: _player, ref: widget.ref),
        );
    }
  }
}

class _PlayerRow extends StatelessWidget {
  const _PlayerRow({required this.player, required this.ref});

  final MeetingPlayer player;
  final NoteMeetingRef ref;

  static const _speeds = [1.0, 1.5, 2.0];

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final playing = player.playing;
    // Beside the sound, the sound's own time: a stretch off the record isn't
    // in it, and the bar and the clock go on past it where the sound does.
    final length = meetingSoundMs(ref);
    final touch = !AppPlatform.hasPointer;
    return ValueListenableBuilder<int>(
      valueListenable: player.position,
      builder: (context, at, _) {
        // A file a little longer than the note says never reads past it.
        final place = meetingSoundAt(ref, at).clamp(0, length);
        return Row(
          spacing: 10,
          children: [
            IconButton.filled(
              key: const ValueKey('meeting-play'),
              tooltip: playing ? 'Pause' : 'Play',
              iconSize: 16,
              constraints: BoxConstraints.tight(Size.square(touch ? 44 : 32)),
              padding: EdgeInsets.zero,
              onPressed: () =>
                  unawaited(playing ? player.pause() : player.play()),
              icon: KapyIcon(
                playing ? KapyIcons.pauseRounded : KapyIcons.playRounded,
                size: 16,
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  LayoutBuilder(
                    builder: (context, box) {
                      void seekTo(double dx) => unawaited(
                        player.seek(
                          meetingAtSound(
                            ref,
                            (dx / box.maxWidth * length).round(),
                          ),
                        ),
                      );
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapDown: (d) => seekTo(d.localPosition.dx),
                        onHorizontalDragUpdate: (d) =>
                            seekTo(d.localPosition.dx),
                        child: SizedBox(
                          height: 16,
                          child: Center(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(2),
                              child: LinearProgressIndicator(
                                value: length == 0 ? 0 : place / length,
                                minHeight: 4,
                                backgroundColor: palette.controlBackground,
                                color: palette.textSecondary,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                  Text(
                    '${meetingClock(place)} of ${meetingClock(length)}',
                    style: chromeStyle(
                      size: 12,
                      line: 16,
                      weight: AppWeight.regular,
                      color: palette.textSecondary,
                      tabular: true,
                    ),
                  ),
                ],
              ),
            ),
            TextButton(
              key: const ValueKey('meeting-speed'),
              onPressed: () {
                final next =
                    _speeds[(_speeds.indexOf(player.speed) + 1) %
                        _speeds.length];
                unawaited(player.setSpeed(next));
              },
              style: TextButton.styleFrom(
                minimumSize: const Size(36, 28),
                padding: const EdgeInsets.symmetric(horizontal: 6),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                '${player.speed == player.speed.roundToDouble() ? player.speed.round() : player.speed}×',
              ),
            ),
          ],
        );
      },
    );
  }
}

class _RunRow extends StatelessWidget {
  const _RunRow({
    super.key,
    required this.run,
    required this.clock,
    required this.current,
    required this.onTap,
  });

  final _Run run;
  final String clock;
  final bool current;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final gap = run.gap;
    if (gap != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        child: Text(
          '$clock · Not recorded · ${meetingSpan(gap)}',
          style: chromeStyle(
            size: 12,
            line: 16,
            weight: AppWeight.regular,
            color: palette.textTertiary,
            tabular: true,
          ),
        ),
      );
    }
    final you = run.speaker == meetingYou;
    return Material(
      color: current ? palette.selectedBackground : Colors.transparent,
      borderRadius: BorderRadius.circular(AppRadii.group),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.group),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Row(
                spacing: 6,
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: you ? palette.clay : palette.textTertiary,
                    ),
                  ),
                  Text(
                    meetingSpeaker(run.speaker),
                    style: chromeStyle(
                      size: 13,
                      line: 16,
                      weight: AppWeight.semibold,
                      color: palette.textPrimary,
                    ),
                  ),
                  Text(
                    clock,
                    style: chromeStyle(
                      size: 12,
                      line: 16,
                      weight: AppWeight.regular,
                      color: palette.textTertiary,
                      tabular: true,
                    ),
                  ),
                ],
              ),
              Text(
                run.text,
                style: chromeStyle(
                  size: 13.5,
                  line: 20,
                  weight: AppWeight.regular,
                  color: palette.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
