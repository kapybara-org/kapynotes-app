import 'dart:async';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';

import '../calendar/meeting_notes.dart';
import '../core/platform.dart';
import '../core/theme.dart';
import '../data/note_days.dart';
import '../meetings/meeting_audio.dart';
import '../meetings/meeting_control.dart';
import '../meetings/meeting_recorder.dart';
import 'meeting_control.dart' show controlTime, deletedWords, meetingRed;
import 'split_view.dart' show PageStart;

/// Whether [control] is recording [meeting], the one a note was made from,
/// or a copy of it in another calendar.
bool recordsMeeting(MeetingControl control, NoteMeeting meeting) {
  final recorded = control.meeting;
  return recorded != null &&
      eventMeetingKeys(recorded).contains(meetingKey(meeting));
}

/// Record beside a meeting note's meeting line, for a meeting not over yet,
/// and while that meeting records, the same recording as the live control
/// at the top of the screen: its time, Off the record or Resume, Stop, and
/// Stop and delete. Any other recording is [MeetingPageRow]'s.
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

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: control,
    builder: (context, _) {
      final state = control.recorder.value;
      if (state is InProgress) {
        return recordsMeeting(control, meeting)
            ? MeetingLiveChips(control: control, phone: phone)
            : const SizedBox.shrink();
      }
      if (meeting.allDay || clock.now().millisecondsSinceEpoch >= meeting.end) {
        return const SizedBox.shrink();
      }
      return _Chip(
        key: const ValueKey('note-meeting-record'),
        phone: phone,
        label: 'Record',
        semantics: 'Record this meeting',
        lead: const _Dot(meetingRed),
        onTap: () => unawaited(
          _quietly(() => control.record(meeting: eventFromCopy(meeting))),
        ),
      );
    },
  );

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

/// The recording under way, as the live control shows it: its time with Off
/// the record or Resume, Stop, and Stop and delete. In a row, onto as many
/// lines as it needs where room runs short, each line [centered] or from
/// the start.
class MeetingLiveChips extends StatelessWidget {
  const MeetingLiveChips({
    super.key,
    required this.control,
    required this.phone,
    this.centered = false,
  });

  final MeetingControl control;
  final bool phone;
  final bool centered;

  /// Off the record's amber, dark enough on a light chip and light enough
  /// on a dark one to read at 4.5:1. The ended notice uses it too.
  static Color amber(BuildContext context) =>
      context.palette.brightness == Brightness.dark
      ? const Color(0xFFE0A040)
      : const Color(0xFF8F5D14);

  @override
  Widget build(BuildContext context) {
    final off = control.recorder.value is OffTheRecord;
    final time = switch (control.face) {
      ControlStarted(:final recorded) => recorded,
      ControlLive(:final time) => time,
      ControlStillThere(:final recorded) => recorded,
      _ => Duration.zero,
    };
    final words = controlTime(time);
    final amber = MeetingLiveChips.amber(context);
    final chips = <Widget>[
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
        onTap: () => unawaited(off ? control.resume() : control.offTheRecord()),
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
    ];
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      alignment: centered ? WrapAlignment.center : WrapAlignment.start,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: chips,
    );
  }
}

/// The recording at the top of the page, on Notes, Tasks and Calendar
/// alike, while one goes on that the note in front ([ownInFront]) doesn't
/// show under its meeting line: a call Kapy noticed by itself has no note
/// until it ends. A recording that just ended silent or deleted stands
/// here too, below the tabs, so the overlay can step aside and leave
/// Ctrl+K and Alt+6 to the note. Not on a Mac whose live control is its
/// own window, which stands over every other and can't be covered.
class MeetingPageRow extends StatelessWidget {
  const MeetingPageRow({
    super.key,
    required this.control,
    required this.ownInFront,
    this.lineSight,
  });

  final MeetingControl? control;

  /// Whether the note in front is the recorded meeting's own, with its
  /// meeting line in sight.
  final bool Function() ownInFront;

  /// Tells when the note in front scrolls its meeting line out of sight or
  /// back, which [ownInFront] then says otherwise.
  final Listenable? lineSight;

  /// Whether the row stands at the top of the page now.
  static bool shows(MeetingControl? control, {required bool ownInFront}) {
    if (control == null) return false;
    if (AppPlatform.isMacOS && !control.prefs.controlIsNotification) {
      return false;
    }
    if (control.face is ControlDeleted) return true;
    return control.recorder.value is InProgress && !ownInFront;
  }

  @override
  Widget build(BuildContext context) {
    final control = this.control;
    return ListenableBuilder(
      listenable: Listenable.merge([?control, ?lineSight]),
      builder: (context, _) {
        if (!shows(control, ownInFront: ownInFront())) {
          return const SizedBox.shrink();
        }
        final ended = control!.face;
        return Padding(
          key: const ValueKey('page-meeting-row'),
          padding: EdgeInsets.fromLTRB(PageStart.of(context) + 16, 6, 16, 6),
          child: Center(
            child: ended is ControlDeleted
                ? _EndedNotice(ended)
                : MeetingLiveChips(
                    control: control,
                    phone: !AppPlatform.hasPointer,
                    centered: true,
                  ),
          ),
        );
      },
    );
  }
}

/// The short notice a silent or deleted recording leaves below the tabs.
/// Words only: no button, and nothing here takes the keyboard, so the note
/// keeps Ctrl+K and Alt+6.
class _EndedNotice extends StatelessWidget {
  const _EndedNotice(this.deleted);

  final ControlDeleted deleted;

  @override
  Widget build(BuildContext context) {
    final words = deletedWords(deleted);
    final palette = context.palette;
    final heard = deleted.nothingHeard;
    return ExcludeFocus(
      child: Row(
        key: const ValueKey('page-meeting-notice'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: KapyIcon(
              heard ? KapyIcons.micOffRounded : KapyIcons.deleteOutlined,
              size: 16,
              color: heard
                  ? MeetingLiveChips.amber(context)
                  : palette.dangerText,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  words.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextRole.body.inColor(palette.textPrimary),
                ),
                Text(
                  words.sub,
                  style: TextRole.secondary.inColor(palette.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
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
            constraints: BoxConstraints(minHeight: phone ? 30 : 24),
            padding: EdgeInsets.symmetric(horizontal: phone ? 10 : 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: phone ? 7 : 6,
              children: [
                lead,
                Flexible(
                  child: Text(
                    label,
                    style: chromeStyle(
                      size: phone ? 13 : 12,
                      line: 16,
                      weight: AppWeight.medium,
                      color: color ?? palette.textPrimary,
                      tabular: tabular,
                    ),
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
