import 'package:flutter/painting.dart' show Color;

import '../sync/device_name.dart' show thisPhoneWord;

/// Where a calendar comes from: Apple Calendar on a Mac or an iPhone through
/// EventKit, an Android phone's own calendars through CalendarContract, or an
/// account connected straight to Google or Microsoft.
enum CalendarKind {
  apple,
  android,
  google,
  outlook;

  /// The name a person knows it by, kept as its maker writes it, or for
  /// Android's own calendars the device's: "This tablet's calendars".
  String get label => switch (this) {
    apple => 'Apple Calendar',
    android => "This $thisPhoneWord's calendars",
    google => 'Google Calendar',
    outlook => 'Outlook',
  };

  static CalendarKind? named(Object? name) {
    for (final kind in values) {
      if (kind.name == name) return kind;
    }
    return null;
  }
}

/// A connected Google or Outlook account, as Settings lists it.
///
/// [label] is the address the person signed in with. It is shown, and kept
/// in the keychain with the account's tokens, but never logged and never
/// written anywhere else.
class CalendarAccount {
  const CalendarAccount({
    required this.kind,
    required this.id,
    required this.label,
    this.needsReconnecting = false,
  });

  final CalendarKind kind;

  /// The provider's own stable id for the person (the sign-in's `sub`).
  final String id;
  final String label;

  /// The provider stopped accepting the saved sign-in: the person changed
  /// their password, removed access, or an admin did. The account's show
  /// choices stay, so reconnecting picks up where it left off.
  final bool needsReconnecting;

  String get key => '${kind.name}:$id';

  CalendarAccount copyWith({bool? needsReconnecting, String? label}) =>
      CalendarAccount(
        kind: kind,
        id: id,
        label: label ?? this.label,
        needsReconnecting: needsReconnecting ?? this.needsReconnecting,
      );

  @override
  bool operator ==(Object other) =>
      other is CalendarAccount &&
      other.kind == kind &&
      other.id == id &&
      other.label == label &&
      other.needsReconnecting == needsReconnecting;

  @override
  int get hashCode => Object.hash(kind, id, label, needsReconnecting);
}

/// The id every calendar the device itself has is filed under: EventKit and
/// CalendarContract each have one store, whatever accounts Settings holds.
const String deviceAccountId = 'this-device';

/// One calendar in an account.
class CalendarInfo {
  const CalendarInfo({
    required this.kind,
    required this.accountId,
    required this.id,
    required this.name,
    this.color,
    this.group,
    this.shownByDefault = true,
    this.exchange = false,
    this.lock,
  });

  final CalendarKind kind;
  final String accountId;
  final String id;
  final String name;

  /// The colour the calendar has where it lives, or null when it has none.
  final Color? color;

  /// For a calendar the device itself has, the account Settings files it
  /// under: iCloud, a Google or Exchange account, or the device alone.
  final String? group;

  /// Whether it starts out shown: Google says which calendars the person
  /// shows in Google Calendar itself.
  final bool shownByDefault;

  /// For a calendar the device itself has, whether an Exchange or Outlook
  /// account on the device holds it: the same events a connected Outlook
  /// account may also give.
  final bool exchange;

  /// Why nothing in it can be changed from here, or null when its events
  /// can be, as far as the calendar says.
  final CalendarLock? lock;

  String get accountKey => '${kind.name}:$accountId';
  String get key => '$accountKey:$id';

  @override
  bool operator ==(Object other) =>
      other is CalendarInfo &&
      other.kind == kind &&
      other.accountId == accountId &&
      other.id == id &&
      other.name == name &&
      other.color == color &&
      other.group == group &&
      other.shownByDefault == shownByDefault &&
      other.exchange == exchange &&
      other.lock == lock;

  @override
  int get hashCode => Object.hash(
    kind,
    accountId,
    id,
    name,
    color,
    group,
    shownByDefault,
    exchange,
    lock,
  );
}

/// Why an event can't be changed from here.
enum CalendarLock {
  /// Someone else's meeting: only its organizer changes it.
  organizer,

  /// Holidays or birthdays, which the calendar fills in itself.
  holidays,

  /// A calendar the person subscribed to.
  subscribed,

  /// A calendar shared with the person to read only.
  readOnly,
}

/// How someone answered an invitation.
enum CalendarResponse { none, accepted, tentative, declined, organizer }

/// Someone on an event: its organizer or one of the people invited.
class CalendarPerson {
  const CalendarPerson({
    this.name,
    this.email,
    this.response = CalendarResponse.none,
    this.self = false,
    this.room = false,
  });

  final String? name;
  final String? email;
  final CalendarResponse response;

  /// The person this device belongs to.
  final bool self;

  /// A room or another thing booked, which the calendar lists among the
  /// people: never a guest.
  final bool room;
}

/// One meeting, or one occurrence of a repeating one.
///
/// Held in memory only. Events are read from the calendars each time they
/// are needed and are never written to disk, preferences, logs or sync, so
/// nothing here has a `toString` that would print what they say.
class CalendarEvent {
  const CalendarEvent({
    required this.kind,
    required this.accountId,
    required this.calendarId,
    required this.eventId,
    required this.title,
    required this.start,
    required this.end,
    this.occurrence,
    this.allDay = false,
    this.location,
    this.videoLink,
    this.organizer,
    this.attendees = const [],
    this.response = CalendarResponse.none,
    this.cancelled = false,
    this.sharedId,
    this.copies = const [],
    this.lock,
    this.version,
    this.occurrenceId,
  });

  final CalendarKind kind;
  final String accountId;
  final String calendarId;

  /// The event's id where it lives. For an occurrence of a repeating event,
  /// the series' id, so [occurrence] tells the occurrences apart.
  final String eventId;

  /// For an occurrence of a repeating event, the start it was given by the
  /// series, before anyone moved it: with [eventId], what names this one
  /// occurrence for good. Null for an event that doesn't repeat.
  final DateTime? occurrence;

  final String title;

  /// For a timed event, the instants it starts and ends, in UTC.
  ///
  /// For an all-day event, dates rather than instants: midnight UTC of the
  /// first day, and of the day after the last (the end is exclusive), as the
  /// calendar wrote them, with no time zone conversion. A holiday on the 25th
  /// is the 25th wherever the computer is.
  final DateTime start;
  final DateTime end;
  final bool allDay;
  final String? location;

  /// The Meet, Teams or Zoom link to join it.
  final Uri? videoLink;
  final CalendarPerson? organizer;
  final List<CalendarPerson> attendees;

  /// What the person this device belongs to answered.
  final CalendarResponse response;
  final bool cancelled;

  /// The id the event has in every calendar it's in, as its calendar gives
  /// it: the iCalendar UID Google, Outlook, Apple Calendar and Android each
  /// keep. For an occurrence, the series' or the occurrence's own. Null
  /// where the calendar gives none.
  final String? sharedId;

  /// The same event in the other calendars shown, when more than one has it:
  /// what [oneOfEach] folded into this one.
  final List<CalendarEvent> copies;

  /// Why the person can't change it from here, or null when they can: in a
  /// calendar they may write to, and their own meeting or one whose
  /// organizer lets guests change it.
  final CalendarLock? lock;

  /// The version its calendar gave it when it was read: Google's etag,
  /// Outlook's change key, or on Apple and Android a digest of what it says.
  /// A change is written only over this version.
  final String? version;

  /// For an occurrence, its own id where it lives, where a change to this one
  /// alone goes: Google's and Outlook's id for the occurrence, Android's row
  /// for one already moved. Null for an event that doesn't repeat, and where
  /// the series and [occurrence] are all there is to name it by.
  final String? occurrenceId;

  bool get canChange => lock == null && version != null && !cancelled;

  /// The series it's one of: [eventId], for an occurrence.
  String? get seriesId => occurrence == null ? null : eventId;

  /// Whether the person this device belongs to organizes it: their own
  /// meeting, or an event with no one else on it.
  bool get organizing => switch (organizer) {
    final CalendarPerson who => who.self,
    null =>
      response == CalendarResponse.organizer ||
          !attendees.any((person) => !person.self && !person.room),
  };

  /// How many people a change would reach: everyone on it but the person,
  /// rooms, and the person's other addresses in [own], each once.
  int guests([Iterable<String> own = const []]) {
    final mine = {for (final address in own) address.toLowerCase()};
    final seen = <String>{};
    var count = 0;
    for (final person in [?organizer, ...attendees]) {
      if (person.self || person.room) continue;
      final email = person.email?.toLowerCase();
      if (email == null) {
        count++;
      } else if (!mine.contains(email) && seen.add(email)) {
        count++;
      }
    }
    return count;
  }

  /// [key] for this event and for each of its [copies].
  Iterable<String> get keys sync* {
    yield key;
    for (final copy in copies) {
      yield copy.key;
    }
  }

  /// Whether [key] names this event, or one of its [copies].
  bool answersTo(String key) => keys.contains(key);

  /// This event, standing for itself and [copies].
  CalendarEvent withCopies(List<CalendarEvent> copies) => CalendarEvent(
    kind: kind,
    accountId: accountId,
    calendarId: calendarId,
    eventId: eventId,
    title: title,
    start: start,
    end: end,
    occurrence: occurrence,
    allDay: allDay,
    location: location,
    videoLink: videoLink,
    organizer: organizer,
    attendees: attendees,
    response: response,
    cancelled: cancelled,
    sharedId: sharedId,
    copies: copies,
    lock: lock,
    version: version,
    occurrenceId: occurrenceId,
  );

  String get calendarKey => '${kind.name}:$accountId:$calendarId';

  /// What names this one event, or this one occurrence, across reads.
  String get key =>
      '$calendarKey:$eventId:${occurrence?.toUtc().toIso8601String() ?? ''}';

  /// Whether any of it falls between the instants [from] and [to]. An
  /// all-day event falls on the local days those instants touch.
  bool overlaps(DateTime from, DateTime to) {
    if (allDay) {
      final first = calendarDate(from);
      final last = calendarDate(to.subtract(const Duration(microseconds: 1)));
      return start.isBefore(last.add(const Duration(days: 1))) &&
          end.isAfter(first);
    }
    return start.isBefore(to) && end.isAfter(from) ||
        (start == end && !start.isBefore(from) && start.isBefore(to));
  }
}

/// [event]'s start and end on this device's clock: an all-day event's dates
/// as they are.
DateTime eventStart(CalendarEvent event) =>
    event.allDay ? event.start : event.start.toLocal();
DateTime eventEnd(CalendarEvent event) =>
    event.allDay ? event.end : event.end.toLocal();

/// The span of time events are read for.
class CalendarWindow {
  CalendarWindow(DateTime start, DateTime end)
    : start = start.toUtc(),
      end = end.toUtc();

  final DateTime start;
  final DateTime end;

  bool covers(CalendarWindow other) =>
      !other.start.isBefore(start) && !other.end.isAfter(end);

  CalendarWindow union(CalendarWindow other) => CalendarWindow(
    other.start.isBefore(start) ? other.start : start,
    other.end.isAfter(end) ? other.end : end,
  );

  @override
  bool operator ==(Object other) =>
      other is CalendarWindow && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);
}

/// The local day [at] falls on, as an all-day event's date: midnight UTC of
/// that day.
DateTime calendarDate(DateTime at) {
  final local = at.toLocal();
  return DateTime.utc(local.year, local.month, local.day);
}

/// A `YYYY-MM-DD` date as an all-day event holds it, or null.
DateTime? calendarDay(Object? text) {
  if (text is! String) return null;
  final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(text);
  if (match == null) return null;
  return DateTime.utc(
    int.parse(match[1]!),
    int.parse(match[2]!),
    int.parse(match[3]!),
  );
}

final RegExp _url = RegExp(r'''https://[^\s<>"')\]]+''', caseSensitive: false);

/// The first Meet, Teams or Zoom link in [texts], in order: the places an
/// invitation puts a link when the calendar has no field for one.
Uri? videoLinkIn(Iterable<String?> texts) {
  for (final text in texts) {
    if (text == null || text.isEmpty) continue;
    for (final match in _url.allMatches(text)) {
      final link = isVideoLink(match.group(0)!);
      if (link != null) return link;
    }
  }
  return null;
}

/// [text] as a link, when it joins a Meet, Teams or Zoom call.
Uri? isVideoLink(String text) {
  final uri = Uri.tryParse(text.trim().replaceFirst(RegExp(r'[.,;]+$'), ''));
  if (uri == null || uri.scheme != 'https') return null;
  final host = uri.host.toLowerCase();
  final path = uri.path;
  final meet = host == 'meet.google.com' && path.length > 1;
  final teams =
      (host == 'teams.microsoft.com' || host == 'teams.live.com') &&
      (path.startsWith('/l/meetup-join') || path.startsWith('/meet'));
  final zoom =
      (host == 'zoom.us' || host.endsWith('.zoom.us')) &&
      RegExp(r'^/(j|my|w|s)/').hasMatch(path);
  return meet || teams || zoom ? uri : null;
}

/// [text] as a colour, from the `#RRGGBB` the providers write.
Color? hexColor(Object? text) {
  if (text is! String) return null;
  final hex = text.startsWith('#') ? text.substring(1) : text;
  if (hex.length != 6) return null;
  final value = int.tryParse(hex, radix: 16);
  return value == null ? null : Color(0xFF000000 | value);
}
