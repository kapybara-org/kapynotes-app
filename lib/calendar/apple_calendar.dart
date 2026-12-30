import '../import/apple_channel.dart';
import 'calendar_model.dart';
import 'device_calendar.dart';

/// Apple Calendar on a Mac or an iPhone: iCloud, the Google and Exchange
/// accounts added in Settings, and those on the device alone, through
/// EventKit (macos/Runner/AppleCalendar.swift, ios/Runner/AppleCalendar.swift).
class AppleCalendarChannel extends DeviceCalendarChannel {
  AppleCalendarChannel([super.channel]);

  @override
  CalendarKind get kind => CalendarKind.apple;

  @override
  CalendarInfo? calendarFrom(Map<String, Object?> json) =>
      appleCalendarInfo(json);

  @override
  CalendarEvent? eventFrom(Map<String, Object?> json) => appleEvent(json);
}

/// One of the channel's calendars.
CalendarInfo? appleCalendarInfo(Map<String, Object?> json) {
  final id = appleText(json['id']);
  if (id == null) return null;
  return CalendarInfo(
    kind: CalendarKind.apple,
    accountId: deviceAccountId,
    id: id,
    name: appleText(json['name']) ?? 'Calendar',
    color: hexColor(json['color']),
    group: appleText(json['group']),
    exchange: json['groupKind'] == 'exchange',
    lock: CalendarLock.values.asNameMap()[json['lock']],
  );
}

/// One of the channel's events. An all-day event also comes with the dates
/// Calendar gives it, `startDay` and the exclusive `endDay`, which are what
/// it keeps. `lock` says why the person can't change it, and `version` is
/// the digest of it a change is written over.
CalendarEvent? appleEvent(Map<String, Object?> json) {
  final id = appleText(json['id']);
  final calendar = appleText(json['calendar']);
  final start = appleDate(json['start']);
  final end = appleDate(json['end']) ?? start;
  if (id == null || calendar == null || start == null || end == null) {
    return null;
  }
  final allDay = json['allDay'] == true;
  final startDay = calendarDay(json['startDay']);
  final endDay = calendarDay(json['endDay']);
  if (allDay && (startDay == null || endDay == null)) return null;
  CalendarPerson person(Map<String, Object?> who) => CalendarPerson(
    name: appleText(who['name']),
    email: appleText(who['email']),
    response: switch (who['status']) {
      'accepted' => CalendarResponse.accepted,
      'tentative' => CalendarResponse.tentative,
      'declined' => CalendarResponse.declined,
      _ => CalendarResponse.none,
    },
    self: who['self'] == true,
    room: who['room'] == true,
  );
  final attendees = [
    for (final who in appleMaps(json['attendees'])) person(who),
  ];
  final organizerJson = appleMap(json['organizer']);
  final organizer = organizerJson.isEmpty ? null : person(organizerJson);
  var response = CalendarResponse.none;
  for (final attendee in attendees) {
    if (attendee.self) response = attendee.response;
  }
  if (organizer?.self ?? false) response = CalendarResponse.organizer;
  final location = appleText(json['location']);
  return CalendarEvent(
    kind: CalendarKind.apple,
    accountId: deviceAccountId,
    calendarId: calendar,
    eventId: id,
    occurrence: appleDate(json['occurrence'])?.toUtc(),
    title: appleText(json['title']) ?? '',
    start: allDay ? startDay! : start.toUtc(),
    end: allDay ? endDay! : end.toUtc(),
    allDay: allDay,
    location: location,
    videoLink:
        isVideoLink(appleText(json['url']) ?? '') ??
        videoLinkIn([location, appleText(json['notes'])]),
    organizer: organizer == null
        ? null
        : CalendarPerson(
            name: organizer.name,
            email: organizer.email,
            response: CalendarResponse.organizer,
            self: organizer.self,
          ),
    attendees: attendees,
    response: response,
    cancelled: json['cancelled'] == true,
    sharedId: appleText(json['sharedId']),
    lock: CalendarLock.values.asNameMap()[json['lock']],
    version: appleText(json['version']),
  );
}
