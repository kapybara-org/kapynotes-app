import 'dart:convert';

import 'package:http/http.dart' as http;

import '../data/time_zones.dart';
import 'calendar_http.dart';
import 'calendar_model.dart';

/// What an event becomes when it's changed: the five things a change can
/// touch, as the person left them. Times as [CalendarEvent] keeps them: an
/// instant for a timed event, the dates at midnight UTC for an all-day one,
/// the end exclusive.
class CalendarChange {
  const CalendarChange({
    required this.title,
    required this.start,
    required this.end,
    this.allDay = false,
    this.location,
  });

  /// [event] as it is, to change from.
  CalendarChange.of(CalendarEvent event)
    : title = event.title,
      start = event.start,
      end = event.end,
      allDay = event.allDay,
      location = event.location;

  final String title;
  final DateTime start;
  final DateTime end;
  final bool allDay;
  final String? location;
}

/// Which of a repeating event's occurrences a change or a delete is for.
/// For an event that doesn't repeat, both are the event.
enum CalendarSpan {
  /// The occurrence the person has open.
  one,

  /// Every occurrence: the series. Only its time of day, length, title and
  /// place move this way; a different day or all day is refused.
  all,
}

/// How a write ended. A fixed set: nothing is queued or tried again.
enum CalendarWriteOutcome {
  /// Written; [CalendarWriteResult.version] is what the calendar now has.
  done,

  /// Changed somewhere else since it was read, so nothing was written;
  /// [CalendarWriteResult.event] is how it is now, where that was read.
  changedElsewhere,

  /// No longer there.
  gone,

  /// The calendar or its organizer doesn't let the person change it.
  notAllowed,

  /// The app's access only reads: the person has to let it change events.
  needsPermission,

  /// The calendar couldn't be reached.
  noConnection,

  /// Not a change this event can take here: a series moved to another day,
  /// an end before its start, or the calendar turning it down.
  refused,
}

class CalendarWriteResult {
  const CalendarWriteResult(
    this.outcome, {
    this.version,
    this.event,
    this.otherDay = false,
    this.zone,
  });

  final CalendarWriteOutcome outcome;

  /// The version written, with [CalendarWriteOutcome.done]. For all of a
  /// series, the series' own.
  final String? version;

  /// The event as it is now, with [CalendarWriteOutcome.changedElsewhere].
  final CalendarEvent? event;

  /// With [CalendarWriteOutcome.refused]: all of a series would have moved
  /// to another day in the series' own [zone], as the calendar names it,
  /// where its rule names its days.
  final bool otherDay;

  final String? zone;

  static const CalendarWriteResult gone = CalendarWriteResult(
    CalendarWriteOutcome.gone,
  );
  static const CalendarWriteResult notAllowed = CalendarWriteResult(
    CalendarWriteOutcome.notAllowed,
  );
  static const CalendarWriteResult needsPermission = CalendarWriteResult(
    CalendarWriteOutcome.needsPermission,
  );
  static const CalendarWriteResult noConnection = CalendarWriteResult(
    CalendarWriteOutcome.noConnection,
  );
  static const CalendarWriteResult refused = CalendarWriteResult(
    CalendarWriteOutcome.refused,
  );
}

/// How guests hear about a change or a cancellation.
enum CalendarGuestNotice {
  /// The app chooses: the writer's `tellGuests` says whether they're told.
  asked,

  /// The calendar tells them itself, whatever the app asks; `tellGuests`
  /// changes nothing.
  byCalendar,
}

/// Changes and deletes events in one source, each written only over the
/// version it was read at.
abstract class CalendarWriter {
  CalendarGuestNotice get guestNotice;

  Future<CalendarWriteResult> change(
    CalendarEvent event,
    CalendarChange to, {
    CalendarSpan span = CalendarSpan.one,
    bool tellGuests = true,
  });

  Future<CalendarWriteResult> delete(
    CalendarEvent event, {
    CalendarSpan span = CalendarSpan.one,
    bool tellGuests = true,
  });
}

/// [span] as it applies to [event]: one, for an event that doesn't repeat.
CalendarSpan spanOf(CalendarEvent event, CalendarSpan span) =>
    event.occurrence == null ? CalendarSpan.one : span;

/// Why [event] can't be written as [span], before asking its calendar, or
/// null when it can: locked, cancelled or never given a version, and with
/// [to], an end before the start, or a series made all day, or timed, or
/// sent to other dates. A timed series sent to another day is refused by
/// each writer, which alone knows the series' own zone.
CalendarWriteResult? calendarRefusal(
  CalendarEvent event,
  CalendarSpan span, [
  CalendarChange? to,
]) {
  if (event.lock != null) return CalendarWriteResult.notAllowed;
  if (!event.canChange) return CalendarWriteResult.refused;
  if (to == null) return null;
  if (to.allDay ? !to.end.isAfter(to.start) : to.end.isBefore(to.start)) {
    return CalendarWriteResult.refused;
  }
  if (spanOf(event, span) == CalendarSpan.all &&
      (to.allDay != event.allDay || (to.allDay && to.start != event.start))) {
    return CalendarWriteResult.refused;
  }
  return null;
}

/// How far all of a series moves when the person moves [event] to [to]: only
/// its time, as each writer refuses a move to another day.
Duration seriesShift(CalendarEvent event, CalendarChange to) =>
    to.start.difference(event.start);

/// Whether a series' start [from] moved to [to] keeps its day in [zone], the
/// IANA zone the series repeats in, so its rule still names its days; false
/// for a zone this doesn't know.
bool sameDayIn(String? zone, DateTime from, DateTime to) {
  final id = AppTimeZones.normalize(zone);
  if (id == null) return false;
  return calendarDayText(AppTimeZones.convert(from, id)) ==
      calendarDayText(AppTimeZones.convert(to, id));
}

/// `YYYY-MM-DD` for an all-day date.
String calendarDayText(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-'
    '${day.month.toString().padLeft(2, '0')}-'
    '${day.day.toString().padLeft(2, '0')}';

/// Runs [write], with what stopped it before the calendar answered said as
/// a result: no connection, a sign-in to renew, or an admin's rule.
Future<CalendarWriteResult> calendarWriting(
  Future<CalendarWriteResult> Function() write,
) async {
  try {
    return await write();
  } on CalendarReadException catch (error) {
    return switch (error.problem) {
      CalendarReadProblem.offline => CalendarWriteResult.noConnection,
      CalendarReadProblem.needsReconnecting =>
        CalendarWriteResult.needsPermission,
      CalendarReadProblem.notAllowed => CalendarWriteResult.notAllowed,
    };
  }
}

/// The calendar [event] is in, as far as reading it back needs: one the
/// person may write to, or nothing would have been written.
CalendarInfo calendarOf(CalendarEvent event) => CalendarInfo(
  kind: event.kind,
  accountId: event.accountId,
  id: event.calendarId,
  name: event.calendarId,
);

/// The answer's JSON object, or an empty one.
Map<String, Object?> writeAnswer(http.Response response) {
  try {
    final body = jsonDecode(response.body);
    if (body is Map<String, Object?>) return body;
  } on FormatException {
    // Nothing to read.
  }
  return const {};
}
