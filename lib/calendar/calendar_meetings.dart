import '../notify/meeting_reminders.dart';
import 'calendar_model.dart';
import 'calendar_source.dart';

/// The meetings a meeting-start reminder is for, read from [source]: each
/// shown meeting that starts in the span asked, once per occurrence, with
/// its title and start. All-day events and meetings the person declined are
/// left out. A read widens nothing and opens nothing beyond itself; what it
/// finds stays in memory.
class CalendarMeetings implements UpcomingMeetings {
  CalendarMeetings(this.source);

  final CalendarSource source;

  @override
  Future<List<UpcomingMeeting>> between(DateTime from, DateTime to) async {
    final watching = source.watchRange(from, to);
    try {
      await source.refresh();
      return [
        for (final event in source.eventsBetween(from, to))
          if (!event.allDay &&
              event.response != CalendarResponse.declined &&
              !event.start.isBefore(from) &&
              event.start.isBefore(to))
            (id: event.key, title: event.title, start: event.start),
      ];
    } finally {
      watching.dispose();
    }
  }
}
