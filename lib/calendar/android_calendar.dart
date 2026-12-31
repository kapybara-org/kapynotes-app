import '../core/permissions.dart';
import '../import/apple_channel.dart';
import '../sync/device_name.dart' show onThisDevice;
import 'calendar_model.dart';
import 'device_calendar.dart';

/// The Android phone's own calendars through CalendarContract: every Google
/// account on the phone and any other calendar app that shares its
/// calendars there (android/.../PhoneCalendar.kt). Changing an event needs
/// WRITE_CALENDAR, which Android asks for apart: `writeStatus` and
/// `requestWrite`.
class AndroidCalendarChannel extends DeviceCalendarChannel {
  AndroidCalendarChannel([super.channel]);

  @override
  CalendarKind get kind => CalendarKind.android;

  @override
  Future<PermissionState> writeStatus() => stateOf('writeStatus');

  @override
  Future<PermissionState> requestWrite() => stateOf('requestWrite');

  @override
  CalendarInfo? calendarFrom(Map<String, Object?> json) =>
      androidCalendarInfo(json);

  @override
  CalendarEvent? eventFrom(Map<String, Object?> json) => androidEvent(json);
}

/// What Settings files a calendar kept on the device alone under: "On this
/// phone" or "On this tablet". Only shown, never kept or matched.
String get androidLocalGroup => onThisDevice;

/// One of the phone's calendars: `{id, name, color, account, accountType,
/// visible, lock}`. It's filed under its account, so a Google calendar shows
/// under the address it belongs to, and a calendar on the phone alone under
/// [androidLocalGroup]. Android's own choice of shown calendars is where it
/// starts.
CalendarInfo? androidCalendarInfo(Map<String, Object?> json) {
  final id = _id(json['id']);
  if (id == null) return null;
  final local = json['accountType'] == 'LOCAL';
  return CalendarInfo(
    kind: CalendarKind.android,
    accountId: deviceAccountId,
    id: id,
    name: appleText(json['name']) ?? 'Calendar',
    color: hexColor(json['color']),
    group: local ? androidLocalGroup : appleText(json['account']),
    shownByDefault: json['visible'] != false,
    exchange: _exchangeAccount(json['accountType']),
    lock: CalendarLock.values.asNameMap()[json['lock']],
  );
}

/// Whether an account of [type] syncs an Exchange or Outlook mailbox to the
/// phone: Android's own Exchange, Gmail's, Samsung's, or Outlook's app.
bool _exchangeAccount(Object? type) {
  if (type is! String) return false;
  final lower = type.toLowerCase();
  return lower.contains('exchange') || lower.startsWith('com.microsoft.');
}

/// One instance from CalendarContract's Instances, with its attendees:
/// `{calendar, id, originalId, begin, end, originalBegin, repeats, allDay,
/// title, location, description, status, selfStatus, organizer, owner, uid,
/// lock, version, attendees: [{name, email, status, relationship}]}`, times in
/// milliseconds since the epoch. `uid` is the event's iCalendar UID, where
/// the account that synced it kept one.
///
/// Instances already has repeats expanded. An occurrence keeps its series'
/// id, and the start the series gave it names it; a moved one has its own
/// row whose `originalId` and `originalBegin` say which it replaced. An
/// all-day instance is stored at midnight UTC of its dates, the end
/// exclusive, and those dates are what it keeps, with no time zone
/// conversion. `owner` is the calendar's own address, which says which
/// attendee is the person.
CalendarEvent? androidEvent(Map<String, Object?> json) {
  final id = _id(json['id']);
  final calendar = _id(json['calendar']);
  final begin = _millis(json['begin']);
  final finish = _millis(json['end']) ?? begin;
  if (id == null || calendar == null || begin == null || finish == null) {
    return null;
  }
  final allDay = json['allDay'] == true || json['allDay'] == 1;
  final DateTime start;
  final DateTime end;
  if (allDay) {
    start = _date(begin);
    final last = _date(finish);
    end = last.isAfter(start) ? last : start.add(const Duration(days: 1));
  } else {
    start = DateTime.fromMillisecondsSinceEpoch(begin, isUtc: true);
    final ends = DateTime.fromMillisecondsSinceEpoch(finish, isUtc: true);
    end = ends.isBefore(start) ? start : ends;
  }
  final originalId = _id(json['originalId']);
  final repeats = json['repeats'] == true || originalId != null;
  final owner = appleText(json['owner'])?.toLowerCase();
  bool isOwner(String? email) => owner != null && email?.toLowerCase() == owner;

  final attendees = <CalendarPerson>[];
  CalendarPerson? organizer;
  for (final who in appleMaps(json['attendees'])) {
    final email = appleText(who['email']);
    final person = CalendarPerson(
      name: appleText(who['name']),
      email: email,
      response: androidResponse(who['status']),
      self: isOwner(email),
      room: who['type'] == _resourceType,
    );
    if (who['relationship'] == _organizerRelationship) {
      organizer = CalendarPerson(
        name: person.name,
        email: person.email,
        response: CalendarResponse.organizer,
        self: person.self,
      );
    } else {
      attendees.add(person);
    }
  }
  final organizerEmail = appleText(json['organizer']);
  if (organizer == null && organizerEmail != null) {
    organizer = CalendarPerson(
      email: organizerEmail,
      response: CalendarResponse.organizer,
      self: isOwner(organizerEmail),
    );
  }
  final response = organizer?.self ?? false
      ? CalendarResponse.organizer
      : androidResponse(json['selfStatus']);
  final location = appleText(json['location']);
  final originalBegin = _millis(json['originalBegin']);
  return CalendarEvent(
    kind: CalendarKind.android,
    accountId: deviceAccountId,
    calendarId: calendar,
    eventId: originalId ?? id,
    occurrence: repeats
        ? DateTime.fromMillisecondsSinceEpoch(
            originalBegin ?? begin,
            isUtc: true,
          )
        : null,
    title: appleText(json['title']) ?? '',
    start: start,
    end: end,
    allDay: allDay,
    location: location,
    videoLink: videoLinkIn([location, appleText(json['description'])]),
    organizer: organizer,
    attendees: attendees,
    response: response,
    cancelled: json['status'] == _cancelledStatus,
    sharedId: appleText(json['uid']),
    lock: CalendarLock.values.asNameMap()[json['lock']],
    version: appleText(json['version']),
    occurrenceId: originalId == null ? null : id,
  );
}

/// An answer as CalendarContract writes it: ATTENDEE_STATUS and
/// SELF_ATTENDEE_STATUS share the codes.
CalendarResponse androidResponse(Object? status) => switch (status) {
  1 => CalendarResponse.accepted,
  2 => CalendarResponse.declined,
  4 => CalendarResponse.tentative,
  _ => CalendarResponse.none,
};

/// Events.STATUS_CANCELED.
const int _cancelledStatus = 2;

/// Attendees.RELATIONSHIP_ORGANIZER.
const int _organizerRelationship = 2;

/// `Attendees.TYPE_RESOURCE`: a room or a thing booked.
const int _resourceType = 3;

String? _id(Object? value) => switch (value) {
  final int id => '$id',
  final String id when id.isNotEmpty => id,
  _ => null,
};

int? _millis(Object? value) => switch (value) {
  final int millis => millis,
  final num millis => millis.toInt(),
  _ => null,
};

/// The date midnight UTC [millis] falls on, as an all-day date.
DateTime _date(int millis) {
  final at = DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);
  return DateTime.utc(at.year, at.month, at.day);
}
