import 'dart:async';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../data/note_days.dart';
import '../meetings/meeting_audio.dart';
import '../meetings/meeting_control.dart';
import '../meetings/meeting_recorder.dart';
import 'meeting_control.dart' show controlTime, meetingRed;

/// Record beside a meeting note's meeting line, for a meeting not over yet,
/// and while anything records, the same recording as the live control at
/// the top of the screen: its time, Off the record or Resume, Stop, and
/// Stop and delete.
class MeetingNoteRecord extends StatelessWidget {
  const MeetingNoteRecord({
    super.key,
    required this.control,
    required this.meeting,
    required this.phone,
  });

  final MeetingControl control;
  final NoteMeeting meeting;
  final bool phone;

  /// Off the record's amber, dark enough on a light chip and light enough
  /// on a dark one to read at 4.5:1.
  static Color _amber(BuildContext context) =>
      context.palette.brightness == Brightness.dark
      ? const Color(0xFFE0A040)
      : const Color(0xFF8F5D14);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: control,
    builder: (context, _) {
      final state = control.recorder.value;
      if (state is InProgress) return _live(context, state);
      if (meeting.allDay || clock.now().millisecondsSinceEpoch >= meeting.end) {
        return const SizedBox.shrink();
      }
      return _Chip(
        key: const ValueKey('note-meeting-record'),
        phone: phone,
        label: 'Record',
        semantics: 'Record this meeting',
        lead: const _Dot(meetingRed),
        onTap: () => unawaited(_quietly(control.record)),
      );
    },
  );

  Widget _live(BuildContext context, InProgress state) {
    final off = state is OffTheRecord;
    final time = switch (control.face) {
      ControlStarted(:final recorded) => recorded,
      ControlLive(:final time) => time,
      ControlStillThere(:final recorded) => recorded,
      _ => Duration.zero,
    };
    final words = controlTime(time);
    final amber = _amber(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        _Chip(
          key: const ValueKey('note-meeting-off-the-record'),
          phone: phone,
          label: off ? 'Off the record · $words' : words,
          semantics: off
              ? 'Off the record, $words. Resume'
              : 'Recording, $words. Off the record',
          tooltip: off ? 'Resume' : 'Go off the record',
          color: off ? amber : null,
          lead: off
              ? KapyIcon(KapyIcons.pauseRounded, size: 13, color: amber)
              : const _Dot(meetingRed),
          tabular: true,
          onTap: () =>
              unawaited(off ? control.resume() : control.offTheRecord()),
        ),
        _Chip(
          key: const ValueKey('note-meeting-stop'),
          phone: phone,
          label: 'Stop',
          semantics: 'Stop recording',
          lead: KapyIcon(
            KapyIcons.stopRounded,
            size: 13,
            color: context.palette.textSecondary,
          ),
          onTap: () => unawaited(control.stop()),
        ),
        _Chip(
          key: const ValueKey('note-meeting-stop-and-delete'),
          phone: phone,
          label: 'Stop and delete',
          semantics:
              'Stop and delete. Deletes what was recorded so far. Your own '
              'notes stay',
          tooltip: 'Deletes what was recorded so far. Your own notes stay',
          color: context.palette.dangerText,
          lead: KapyIcon(
            KapyIcons.deleteOutlined,
            size: 13,
            color: context.palette.dangerText,
          ),
          onTap: () => unawaited(control.stopAndDelete()),
        ),
      ],
    );
  }

  /// A recorder that can't start says so through the control, not as an
  /// error nobody sees.
  static Future<void> _quietly(Future<void> Function() action) async {
    try {
      await action();
    } on MeetingAudioException {
      return;
    }
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    super.key,
    required this.phone,
    required this.label,
    required this.semantics,
    required this.lead,
    required this.onTap,
    this.color,
    this.tooltip,
    this.tabular = false,
  });

  final bool phone;
  final String label;
  final String semantics;
  final Widget lead;
  final VoidCallback onTap;
  final Color? color;
  final String? tooltip;
  final bool tabular;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final chip = Semantics(
      button: true,
      label: semantics,
      excludeSemantics: true,
      child: Material(
        color: palette.controlBackground,
        borderRadius: BorderRadius.circular(AppRadii.small),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: phone ? 30 : 24,
            padding: EdgeInsets.symmetric(horizontal: phone ? 10 : 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: phone ? 7 : 6,
              children: [
                lead,
                Text(
                  label,
                  maxLines: 1,
                  style: chromeStyle(
                    size: phone ? 13 : 12,
                    line: 16,
                    weight: AppWeight.medium,
                    color: color ?? palette.textPrimary,
                    tabular: tabular,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final tooltip = this.tooltip;
    return tooltip == null ? chip : Tooltip(message: tooltip, child: chip);
  }
}

class _Dot extends StatelessWidget {
  const _Dot(this.color);

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 7,
    height: 7,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}
