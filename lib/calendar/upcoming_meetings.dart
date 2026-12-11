import '../notify/meeting_reminders.dart';
import 'calendar_model.dart';
import 'calendar_source.dart';
import 'meeting_notes.dart';

/// [event]'s meeting-start reminder id: which meeting it is and when it
/// starts, so a tap finds it again by reading that one minute alone. Null
/// where the meeting can't be linked.
String? meetingReminderId(CalendarEvent event) =>
    switch (eventMeetingKey(event)) {
      final key? => '$key@${event.start.millisecondsSinceEpoch}',
      null => null,
    };

/// The meeting a reminder's [id] names, as [meetingReminderId] wrote it, or
/// null for one this build didn't write.
({String key, DateTime start})? meetingOfReminder(String id) {
  final at = id.lastIndexOf('@');
  final start = at <= 0 ? null : int.tryParse(id.substring(at + 1));
  if (start == null) return null;
  return (
    key: id.substring(0, at),
    start: DateTime.fromMillisecondsSinceEpoch(start, isUtc: true),
  );
}

/// The person's calendars as the meeting-start reminder reads them: the
/// timed meetings on shown calendars, each by its reminder id.
class CalendarMeetings implements UpcomingMeetings {
  const CalendarMeetings(this.source);

  final CalendarSource source;

  @override
  Future<List<UpcomingMeeting>> between(DateTime from, DateTime to) async => [
    for (final event in await source.readMeetings(from, to))
      if (meetingReminderId(event) case final id?)
        (id: id, title: event.title, start: event.start),
  ];
}
