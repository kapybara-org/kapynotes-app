import 'package:http/http.dart' as http;

import 'calendar_http.dart';
import 'calendar_model.dart';
import 'calendar_writer.dart';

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

  static const String _itemFields =
      'id,etag,status,summary,start,end,location,description,hangoutLink,'
      'conferenceData(entryPoints(entryPointType,uri)),organizer(email,'
      'displayName,self),attendees(email,displayName,responseStatus,self,'
      'resource),recurringEventId,originalStartTime,eventType,iCalUID,'
      'guestsCanModify';

  static const String _eventFields =
      'nextPageToken,nextSyncToken,items($_itemFields)';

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
                'backgroundColor,primary,selected,deleted,accessRole)',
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
    lock: _googleLock(id, json['accessRole']),
  );
}

/// Why a calendar's events can't be changed: holidays and birthdays Google
/// fills in, calendars subscribed to by address or from Google's own, and
/// those shared to read only. An unknown role changes nothing.
CalendarLock? _googleLock(String id, Object? role) {
  if (role != 'reader' && role != 'freeBusyReader') return null;
  if (id.endsWith('@group.v.calendar.google.com')) {
    return id.contains('#holiday') || id.contains('#contacts')
        ? CalendarLock.holidays
        : CalendarLock.subscribed;
  }
  if (id.endsWith('@import.calendar.google.com')) {
    return CalendarLock.subscribed;
  }
  return CalendarLock.readOnly;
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
  final lock =
      calendar.lock ??
      (json['eventType'] == 'birthday' ? CalendarLock.holidays : null) ??
      (organizer != null && !organizer.self && json['guestsCanModify'] != true
          ? CalendarLock.organizer
          : null);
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
    lock: lock,
    version: _text(json['etag']),
    occurrenceId: series == null ? null : id,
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

/// Changes and deletes events in one Google account, each only over the etag
/// it was read at: Google answers 412 to an `If-Match` that no longer holds,
/// and nothing is written. All of a series is written to the series itself,
/// after the occurrence the person has open is checked, since the series'
/// etag is not one that was read, and never moved to another day in the
/// series' own zone, where its rule names its days. Guests are told as the
/// person says, through `sendUpdates`.
class GoogleCalendarWriter implements CalendarWriter {
  GoogleCalendarWriter(this._http);

  final CalendarHttp _http;

  @override
  CalendarGuestNotice get guestNotice => CalendarGuestNotice.asked;

  @override
  Future<CalendarWriteResult> change(
    CalendarEvent event,
    CalendarChange to, {
    CalendarSpan span = CalendarSpan.one,
    bool tellGuests = true,
  }) => calendarWriting(() async {
    if (calendarRefusal(event, span, to) case final refusal?) return refusal;
    if (spanOf(event, span) == CalendarSpan.one) {
      final body = {
        if (to.title != event.title) 'summary': to.title,
        if (to.location != event.location) 'location': to.location,
        if (to.allDay != event.allDay || to.start != event.start)
          'start': _time(to.start, to.allDay),
        if (to.allDay != event.allDay || to.end != event.end)
          'end': _time(to.end, to.allDay),
      };
      if (body.isEmpty) {
        return CalendarWriteResult(
          CalendarWriteOutcome.done,
          version: event.version,
        );
      }
      return _write(
        event,
        'PATCH',
        event.occurrenceId ?? event.eventId,
        event.version!,
        tellGuests,
        body,
      );
    }
    final series = await _series(event);
    if (series.result case final result?) return result;
    final json = series.json!;
    final body = <String, Object?>{
      if (to.title != event.title) 'summary': to.title,
      if (to.location != event.location) 'location': to.location,
    };
    final start = json['start'];
    final shift = seriesShift(event, to);
    final length = to.end.difference(to.start);
    if (start is Map &&
        (shift != Duration.zero ||
            length != event.end.difference(event.start))) {
      final zone = _text(start['timeZone']);
      final from = _when(start);
      final begins = from?.at.add(shift);
      if (from == null || begins == null) return CalendarWriteResult.refused;
      if (!from.allDay && !sameDayIn(zone, from.at, begins)) {
        return CalendarWriteResult(
          CalendarWriteOutcome.refused,
          otherDay: true,
          zone: zone,
        );
      }
      body['start'] = {..._time(begins, from.allDay), 'timeZone': ?zone};
      body['end'] = {
        ..._time(begins.add(length), from.allDay),
        'timeZone': ?(_text((json['end'] as Map?)?['timeZone']) ?? zone),
      };
    }
    if (body.isEmpty) {
      return CalendarWriteResult(
        CalendarWriteOutcome.done,
        version: _text(json['etag']),
      );
    }
    return _write(
      event,
      'PATCH',
      event.eventId,
      _text(json['etag']) ?? '',
      tellGuests,
      body,
    );
  });

  @override
  Future<CalendarWriteResult> delete(
    CalendarEvent event, {
    CalendarSpan span = CalendarSpan.one,
    bool tellGuests = true,
  }) => calendarWriting(() async {
    if (calendarRefusal(event, span) case final refusal?) return refusal;
    if (spanOf(event, span) == CalendarSpan.one) {
      return _write(
        event,
        'DELETE',
        event.occurrenceId ?? event.eventId,
        event.version!,
        tellGuests,
      );
    }
    final series = await _series(event);
    if (series.result case final result?) return result;
    return _write(
      event,
      'DELETE',
      event.eventId,
      _text(series.json!['etag']) ?? '',
      tellGuests,
    );
  });

  Uri _uri(CalendarEvent event, String id, {bool? tellGuests}) =>
      Uri.parse(GoogleCalendarReader._base).replace(
        pathSegments: [
          ...Uri.parse(GoogleCalendarReader._base).pathSegments,
          'calendars',
          event.calendarId,
          'events',
          id,
        ],
        queryParameters: {
          'fields': GoogleCalendarReader._itemFields,
          if (tellGuests != null) 'sendUpdates': tellGuests ? 'all' : 'none',
        },
      );

  /// The occurrence [event] is, checked against the etag it was read at,
  /// then its series: the series' JSON, or why it can't be written.
  Future<({CalendarWriteResult? result, Map<String, Object?>? json})> _series(
    CalendarEvent event,
  ) async {
    if (await _changed(event) case final result?) {
      return (result: result, json: null);
    }
    final response = await _http.send('GET', _uri(event, event.eventId));
    if (response.statusCode != 200) {
      return (result: _failure(response), json: null);
    }
    return (result: null, json: writeAnswer(response));
  }

  /// How [event] is now when it's no longer the version it was read at, or
  /// gone; null when it still is.
  Future<CalendarWriteResult?> _changed(CalendarEvent event) async {
    final response = await _http.send(
      'GET',
      _uri(event, event.occurrenceId ?? event.eventId),
    );
    if (response.statusCode != 200) return _failure(response);
    final json = writeAnswer(response);
    if (_text(json['etag']) == event.version) return null;
    final now = googleEvent(json, calendarOf(event));
    if (now == null || now.cancelled) return CalendarWriteResult.gone;
    return CalendarWriteResult(
      CalendarWriteOutcome.changedElsewhere,
      event: now,
    );
  }

  Future<CalendarWriteResult> _write(
    CalendarEvent event,
    String method,
    String id,
    String version,
    bool tellGuests, [
    Map<String, Object?>? body,
  ]) async {
    final response = await _http.send(
      method,
      _uri(event, id, tellGuests: tellGuests),
      body: body,
      headers: {'If-Match': version},
    );
    return switch (response.statusCode) {
      200 => CalendarWriteResult(
        CalendarWriteOutcome.done,
        version: _text(writeAnswer(response)['etag']),
      ),
      204 => const CalendarWriteResult(CalendarWriteOutcome.done),
      412 =>
        await _changed(event) ??
            // Changed and changed back since; nothing was written.
            CalendarWriteResult(
              CalendarWriteOutcome.changedElsewhere,
              event: event,
            ),
      _ => _failure(response),
    };
  }

  static CalendarWriteResult _failure(http.Response response) {
    final status = response.statusCode;
    if (status == 404 || status == 410) return CalendarWriteResult.gone;
    if (status == 429 || status >= 500) return CalendarWriteResult.noConnection;
    if (status == 403) {
      final body = response.body;
      if (body.contains('insufficientPermissions') ||
          body.contains('ACCESS_TOKEN_SCOPE_INSUFFICIENT')) {
        return CalendarWriteResult.needsPermission;
      }
      if (CalendarHttp.rateLimited(body)) {
        return CalendarWriteResult.noConnection;
      }
      return CalendarWriteResult.notAllowed;
    }
    return CalendarWriteResult.refused;
  }
}

/// A time as Google's `start` or `end` takes it: the date for all day, with
/// `dateTime` cleared, since a patch merges into what's there.
Map<String, Object?> _time(DateTime at, bool allDay) => allDay
    ? {'date': calendarDayText(at), 'dateTime': null}
    : {'dateTime': at.toUtc().toIso8601String(), 'date': null};
