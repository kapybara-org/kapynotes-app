import 'package:material_ui/material_ui.dart';

import '../../calendar/calendar_region.dart';
import '../../calendar/meeting_notes.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../data/note_days.dart';
import '../../meetings/meeting_control.dart';
import '../meeting_note_record.dart';
import '../note_day_scope.dart';
import 'calendar_parts.dart';

/// Where a note's meeting line leads, wired by the window: the meeting's
/// Details, in the panel on a computer and as a sheet on a phone.
class MeetingLineScope extends InheritedWidget {
  const MeetingLineScope({
    super.key,
    required this.open,
    required this.colorOf,
    this.recording,
    this.sight,
    required super.child,
  });

  /// Opens the Details of [meeting], the one [noteId] was made from.
  final void Function(String noteId, NoteMeeting meeting) open;

  /// The colour of the calendar [meeting] is on, where this device has it.
  final Color Function(NoteMeeting meeting) colorOf;

  /// Meeting recording, on a computer that records meetings: Record beside
  /// the line, and the recording while it goes on.
  final MeetingControl? recording;

  /// Told whether the note's line has scrolled out of sight.
  final MeetingLineSight? sight;

  static MeetingLineScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MeetingLineScope>();

  @override
  bool updateShouldNotify(MeetingLineScope oldWidget) =>
      open != oldWidget.open ||
      colorOf != oldWidget.colorOf ||
      recording != oldWidget.recording ||
      sight != oldWidget.sight;
}

/// Whether the note in front has scrolled its meeting line, and the
/// recording under it, out of sight: the top of the page then shows the
/// recording instead (MeetingPageRow).
class MeetingLineSight extends ChangeNotifier {
  Object? _offBy;
  bool _disposed = false;

  /// Whether a note's meeting line is out of sight.
  bool get off => _offBy != null;

  /// [note]'s line has gone out of sight, or come back. Only the note that
  /// put it out brings it back, so a note opening as another closes can't
  /// undo what the new one says.
  void report(Object note, {required bool off}) {
    if (_disposed) return;
    if (off) {
      if (_offBy == note) return;
      final was = this.off;
      _offBy = note;
      if (!was) notifyListeners();
    } else if (_offBy == note) {
      _offBy = null;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// The words of a note's meeting line: the meeting's title where the note
/// is named otherwise, its time and its people, "Standup · 9:30–9:45 · Asha,
/// Ben, Nadia and 3 more", all from the note's own copy.
String meetingLineWords(
  NoteMeeting meeting,
  String noteTitle,
  CalendarRegion region,
) {
  final people = meetingPeople(meeting.people, named: 3);
  return [
    if (meeting.title.trim() != noteTitle.trim() && meeting.title.isNotEmpty)
      meeting.title,
    meetingTime(meeting, region),
    if (people.isNotEmpty) people,
  ].join(' · ');
}

/// How a list row or a Day row names a note's meeting after its dot: the
/// meeting's title, or for a note named after it, its time and people, so
/// the row never says the title twice.
String meetingMention(
  NoteMeeting meeting,
  String noteTitle,
  CalendarRegion region,
) => meeting.title.trim() == noteTitle.trim() || meeting.title.isEmpty
    ? meetingLineWords(meeting, noteTitle, region)
    : meeting.title;

/// The meeting line under a meeting note's title (V08, P04): a quiet chip
/// with the meeting's time and people that opens its Details, and
/// [recorded], the meeting's recording, after it, or under it where they
/// don't fit side by side. Only [recorded] for a
/// note made from no meeting, and null without either.
Widget? noteMeetingLine(
  BuildContext context, {
  required String noteId,
  required String noteTitle,
  required bool phone,
  Widget? recorded,
}) {
  final meeting = NoteDayScope.maybeOf(context)?.meetingOf(noteId);
  final scope = MeetingLineScope.maybeOf(context);
  if (meeting == null || scope == null) return recorded;
  final line = MeetingLine(
    meeting: meeting,
    noteTitle: noteTitle,
    color: scope.colorOf(meeting),
    phone: phone,
    onTap: () => scope.open(noteId, meeting),
  );
  final recording = scope.recording;
  if (recording == null && recorded == null) return line;
  // Where they don't fit side by side, the recording goes under the line,
  // so the meeting's time and its chips stay whole.
  return Wrap(
    spacing: 6,
    runSpacing: 6,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      line,
      if (recording != null)
        MeetingNoteRecord(control: recording, meeting: meeting, phone: phone),
      ?recorded,
    ],
  );
}

class MeetingLine extends StatelessWidget {
  const MeetingLine({
    super.key,
    required this.meeting,
    required this.noteTitle,
    required this.color,
    required this.onTap,
    this.phone,
  });

  final NoteMeeting meeting;
  final String noteTitle;
  final Color color;
  final VoidCallback onTap;
  final bool? phone;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = this.phone ?? !AppPlatform.hasPointer;
    final words = meetingLineWords(
      meeting,
      noteTitle,
      CalendarRegion.of(context),
    );
    return Align(
      alignment: Alignment.centerLeft,
      widthFactor: 1,
      child: CalendarTap(
        key: const ValueKey('note-meeting-line'),
        onTap: onTap,
        label: words,
        radius: AppRadii.small,
        child: Container(
          height: phone ? 30 : 24,
          padding: EdgeInsets.symmetric(horizontal: phone ? 10 : 8),
          decoration: BoxDecoration(
            color: palette.controlBackground,
            borderRadius: BorderRadius.circular(AppRadii.small),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: phone ? 8 : 7,
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              Flexible(
                child: Text(
                  words,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextRole.meta.inColor(
                    palette.textSecondary,
                    line: phone ? 16 : 16,
                    touch: phone,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
