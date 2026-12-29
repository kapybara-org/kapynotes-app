import 'calendar_http.dart';
import 'calendar_model.dart';

/// Google Calendar, read with the calendar-list and events read-only scopes.
///
/// Events are read with `singleEvents=true`, so a repeating event comes as
/// its occurrences. The first read of a calendar is bounded by the window
/// (`timeMin`/`timeMax`) and ends with a `nextSyncToken`; later reads send
/// only that token, since Google refuses it alongside `timeMin`/`timeMax`,
/// and get every change since, wherever it falls. Changes outside the window
/// are dropped here. A new window, or a 410 for a token Google has let go,
/// starts again with a bounded read.
class GoogleCalendarReader implements RemoteCalendarReader {
  GoogleCalendarReader(this._http, {required this.accountId});

  final CalendarHttp _http;
  final String accountId;
  final Map<String, CalendarSyncState> _state = {};

  static const String _base = 'https://www.googleapis.com/calendar/v3';

  static const String _eventFields =
      'nextPageToken,nextSyncToken,items(id,status,summary,start,end,'
      'location,description,hangoutLink,conferenceData(entryPoints('
      'entryPointType,uri)),organizer(email,displayName,self),attendees('
      'email,displayName,responseStatus,self,resource),recurringEventId,'
      'originalStartTime,eventType,iCalUID)';

  @override
  Future<List<CalendarInfo>> calendars() async {
    final calendars = <CalendarInfo>[];
    String? page;
    do {
      final body = await _http.getJson(
        Uri.parse('$_base/users/me/calendarList').replace(
          queryParameters: {
            'maxResults': '250',
            'fields':
                'nextPageToken,items(id,summary,summaryOverride,'
                'backgroundColor,primary,selected,deleted)',
            'pageToken': ?page,
          },
        ),
      );
      for (final item in _items(body)) {
        final calendar = googleCalendar(item, accountId: accountId);
        if (calendar != null) calendars.add(calendar);
      }
      page = _text(body['nextPageToken']);
    } while (page != null);
    final ids = {for (final calendar in calendars) calendar.id};
    _state.removeWhere((id, _) => !ids.contains(id));
    return calendars;
  }

  @override
  Future<List<CalendarEvent>> events(
    CalendarInfo calendar,
    CalendarWindow window,
  ) async {
    final held = _state[calendar.id];
    if (held != null && held.window == window && held.token != null) {
      try {
        await _read(calendar, held, incremental: true);
        return held.events.values.toList();
      } on CalendarSyncReset {
        _state.remove(calendar.id);
      }
    }
    final state = CalendarSyncState(window);
    await _read(calendar, state, incremental: false);
    _state[calendar.id] = state;
    return state.events.values.toList();
  }

  Future<void> _read(
    CalendarInfo calendar,
    CalendarSyncState state, {
    required bool incremental,
  }) async {
    final changes = <String, CalendarEvent?>{};
    String? page;
    String? syncToken;
    do {
      final body = await _http.getJson(
        Uri.parse(_base).replace(
          pathSegments: [
            ...Uri.parse(_base).pathSegments,
            'calendars',
            calendar.id,
            'events',
          ],
          queryParameters: {
            'singleEvents': 'true',
            'maxResults': '250',
            'fields': _eventFields,
            if (incremental)
              'syncToken': state.token!
            else ...{
              'timeMin': state.window.start.toIso8601String(),
              'timeMax': state.window.end.toIso8601String(),
            },
            'pageToken': ?page,
          },
        ),
      );
      for (final item in _items(body)) {
        final id = _text(item['id']);
        if (id == null) continue;
        final event = googleEvent(item, calendar);
        changes[id] =
            event == null ||
                event.cancelled ||
                !event.overlaps(state.window.start, state.window.end)
            ? null
            : event;
      }
      page = _text(body['nextPageToken']);
      syncToken = _text(body['nextSyncToken']) ?? syncToken;
    } while (page != null);
    for (final MapEntry(:key, :value) in changes.entries) {
      if (value == null) {
        state.events.remove(key);
      } else {
        state.events[key] = value;
      }
    }
    state.token = syncToken;
  }
}

Iterable<Map<String, Object?>> _items(Map<String, Object?> body) sync* {
  final items = body['items'];
  if (items is! List) return;
  for (final item in items) {
    if (item is Map<String, Object?>) yield item;
  }
}

String? _text(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

/// One entry of Google's calendar list, or null for one that was deleted.
CalendarInfo? googleCalendar(
  Map<String, Object?> json, {
  required String accountId,
}) {
  final id = _text(json['id']);
  if (id == null || json['deleted'] == true) return null;
  return CalendarInfo(
    kind: CalendarKind.google,
    accountId: accountId,
    id: id,
    name: _text(json['summaryOverride']) ?? _text(json['summary']) ?? id,
    color: hexColor(json['backgroundColor']),
    shownByDefault: json['selected'] == true || json['primary'] == true,
  );
}

/// One Google event, or null when it has no time to put it at, or is a
/// working-location marker rather than something happening.
CalendarEvent? googleEvent(Map<String, Object?> json, CalendarInfo calendar) {
  final id = _text(json['id']);
  if (id == null) return null;
  if (json['eventType'] == 'workingLocation') return null;
  final cancelled = json['status'] == 'cancelled';
  final start = _when(json['start']);
  final end = _when(json['end']);
  if (start == null) {
    if (!cancelled) return null;
    return CalendarEvent(
      kind: CalendarKind.google,
      accountId: calendar.accountId,
      calendarId: calendar.id,
      eventId: id,
      title: '',
      start: DateTime.utc(0),
      end: DateTime.utc(0),
      cancelled: true,
    );
  }
  final series = _text(json['recurringEventId']);
  final attendees = <CalendarPerson>[];
  var response = CalendarResponse.none;
  final people = json['attendees'];
  if (people is List) {
    for (final person in people.whereType<Map<String, Object?>>()) {
      final answer = _googleResponse(person['responseStatus']);
      final self = person['self'] == true;
      if (self) response = answer;
      attendees.add(
        CalendarPerson(
          name: _text(person['displayName']),
          email: _text(person['email']),
          response: answer,
          self: self,
          room: person['resource'] == true,
        ),
      );
    }
  }
  CalendarPerson? organizer;
  if (json['organizer'] case final Map<String, Object?> who) {
    final self = who['self'] == true;
    if (self && response == CalendarResponse.none) {
      response = CalendarResponse.organizer;
    }
    organizer = CalendarPerson(
      name: _text(who['displayName']),
      email: _text(who['email']),
      response: CalendarResponse.organizer,
      self: self,
    );
  }
  Uri? video;
  if (json['conferenceData'] case {'entryPoints': final List points}) {
    for (final point in points.whereType<Map<String, Object?>>()) {
      if (point['entryPointType'] != 'video') continue;
      video = isVideoLink(_text(point['uri']) ?? '');
      if (video != null) break;
    }
  }
  video ??= isVideoLink(_text(json['hangoutLink']) ?? '');
  final location = _text(json['location']);
  video ??= videoLinkIn([location, _text(json['description'])]);
  return CalendarEvent(
    kind: CalendarKind.google,
    accountId: calendar.accountId,
    calendarId: calendar.id,
    eventId: series ?? id,
    occurrence: series == null ? null : _when(json['originalStartTime'])?.at,
    title: _text(json['summary']) ?? '',
    start: start.at,
    end: end?.at ?? start.at,
    allDay: start.allDay,
    location: location,
    videoLink: video,
    organizer: organizer,
    attendees: attendees,
    response: response,
    cancelled: cancelled,
    sharedId: _text(json['iCalUID']),
  );
}

CalendarResponse _googleResponse(Object? status) => switch (status) {
  'accepted' => CalendarResponse.accepted,
  'tentative' => CalendarResponse.tentative,
  'declined' => CalendarResponse.declined,
  _ => CalendarResponse.none,
};

/// Google's `{dateTime}` as an instant, or `{date}` as the date it names.
({DateTime at, bool allDay})? _when(Object? json) {
  if (json is! Map) return null;
  final dateTime = _text(json['dateTime']);
  if (dateTime != null) {
    final at = DateTime.tryParse(dateTime);
    return at == null ? null : (at: at.toUtc(), allDay: false);
  }
  final date = calendarDay(json['date']);
  return date == null ? null : (at: date, allDay: true);
}
