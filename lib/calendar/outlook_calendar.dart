import 'dart:ui' show Color;

import 'package:http/http.dart' as http;

import 'calendar_http.dart';
import 'calendar_model.dart';
import 'calendar_writer.dart';

/// Outlook and Microsoft 365, read through Microsoft Graph with
/// `Calendars.Read`.
///
/// Each calendar is read as a calendar view delta
/// (`/me/calendars/{id}/calendarView/delta`), which is bounded by the window
/// and expands repeating events into their occurrences. The first round
/// follows `@odata.nextLink` to an `@odata.deltaLink`; later reads start from
/// that link and get only what changed, with `@removed` for what went. The
/// delta takes no `$select`, so the whole event comes back, with its body as
/// plain text to find a meeting link in. Times come in UTC through
/// `Prefer: outlook.timezone`. A new window, or a 410 for a link Graph has
/// let go, starts again with a full round.
class OutlookCalendarReader implements RemoteCalendarReader {
  OutlookCalendarReader(this._http, {required this.accountId});

  final CalendarHttp _http;
  final String accountId;
  final Map<String, CalendarSyncState> _state = {};

  static const String host = 'graph.microsoft.com';
  static const String _base = 'https://$host/v1.0';

  static const Map<String, String> _prefer = {
    'Prefer':
        'odata.maxpagesize=100, outlook.timezone="UTC", '
        'outlook.body-content-type="text"',
  };

  @override
  Future<List<CalendarInfo>> calendars() async {
    final calendars = <CalendarInfo>[];
    Uri? next = Uri.parse('$_base/me/calendars').replace(
      queryParameters: {
        r'$select': 'id,name,hexColor,color,isDefaultCalendar,canEdit',
        r'$top': '100',
      },
    );
    while (next != null) {
      final body = await _http.getJson(next);
      for (final item in _values(body)) {
        final calendar = outlookCalendar(item, accountId: accountId);
        if (calendar != null) calendars.add(calendar);
      }
      next = graphLink(body['@odata.nextLink']);
    }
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
    final delta = graphLink(held?.token);
    if (held != null && held.window == window && delta != null) {
      try {
        await _read(calendar, held, delta);
        return held.events.values.toList();
      } on CalendarSyncReset {
        _state.remove(calendar.id);
      }
    }
    final state = CalendarSyncState(window);
    await _read(
      calendar,
      state,
      Uri.parse(_base).replace(
        pathSegments: [
          ...Uri.parse(_base).pathSegments,
          'me',
          'calendars',
          calendar.id,
          'calendarView',
          'delta',
        ],
        queryParameters: {
          'startDateTime': window.start.toIso8601String(),
          'endDateTime': window.end.toIso8601String(),
        },
      ),
    );
    _state[calendar.id] = state;
    return state.events.values.toList();
  }

  Future<void> _read(
    CalendarInfo calendar,
    CalendarSyncState state,
    Uri first,
  ) async {
    final changes = <String, CalendarEvent?>{};
    Uri? next = first;
    String? deltaLink;
    while (next != null) {
      final body = await _http.getJson(next, headers: _prefer);
      for (final item in _values(body)) {
        final id = item['id'];
        if (id is! String || id.isEmpty) continue;
        if (item.containsKey('@removed')) {
          changes[id] = null;
          continue;
        }
        final event = outlookEvent(item, calendar);
        changes[id] =
            event == null ||
                event.cancelled ||
                !event.overlaps(state.window.start, state.window.end)
            ? null
            : event;
      }
      next = graphLink(body['@odata.nextLink']);
      deltaLink = body['@odata.deltaLink'] as String? ?? deltaLink;
    }
    for (final MapEntry(:key, :value) in changes.entries) {
      if (value == null) {
        state.events.remove(key);
      } else {
        state.events[key] = value;
      }
    }
    state.token = deltaLink;
  }
}

/// A paging or delta link Graph gave back, only when it points at Graph
/// itself over https: the account's token goes wherever it points.
Uri? graphLink(Object? link) {
  if (link is! String) return null;
  final uri = Uri.tryParse(link);
  if (uri == null || uri.scheme != 'https') return null;
  if (uri.host != OutlookCalendarReader.host) return null;
  return uri;
}

Iterable<Map<String, Object?>> _values(Map<String, Object?> body) sync* {
  final values = body['value'];
  if (values is! List) return;
  for (final item in values) {
    if (item is Map<String, Object?>) yield item;
  }
}

String? _text(Object? value) =>
    value is String && value.trim().isNotEmpty ? value : null;

/// Outlook's named calendar colours, for a calendar with no hex colour.
const Map<String, int> _namedColors = {
  'lightBlue': 0xFF6D88BE,
  'lightGreen': 0xFF5FA071,
  'lightOrange': 0xFFC4734F,
  'lightGray': 0xFF8F8F8F,
  'lightYellow': 0xFFC9A447,
  'lightTeal': 0xFF4F9A9B,
  'lightPink': 0xFFC46F84,
  'lightBrown': 0xFF9B7B5B,
  'lightRed': 0xFFC45A5A,
};

CalendarInfo? outlookCalendar(
  Map<String, Object?> json, {
  required String accountId,
}) {
  final id = _text(json['id']);
  if (id == null) return null;
  final named = _namedColors[json['color']];
  return CalendarInfo(
    kind: CalendarKind.outlook,
    accountId: accountId,
    id: id,
    name: _text(json['name']) ?? 'Calendar',
    color: hexColor(json['hexColor']) ?? (named == null ? null : Color(named)),
    lock: json['canEdit'] == false ? CalendarLock.readOnly : null,
  );
}

/// One Graph event, or null when it has no time to put it at.
CalendarEvent? outlookEvent(Map<String, Object?> json, CalendarInfo calendar) {
  final id = _text(json['id']);
  if (id == null) return null;
  final allDay = json['isAllDay'] == true;
  final start = _when(json['start'], allDay: allDay);
  final end = _when(json['end'], allDay: allDay);
  if (start == null) return null;
  final type = json['type'];
  final series = type == 'occurrence' || type == 'exception'
      ? _text(json['seriesMasterId'])
      : null;
  DateTime? occurrence;
  if (series != null) {
    occurrence =
        DateTime.tryParse(_text(json['originalStart']) ?? '')?.toUtc() ?? start;
  }
  final attendees = <CalendarPerson>[
    if (json['attendees'] case final List people)
      for (final person in people.whereType<Map<String, Object?>>())
        CalendarPerson(
          name: _text(_email(person)?['name']),
          email: _text(_email(person)?['address']),
          response: _graphResponse(
            (person['status'] as Map<String, Object?>?)?['response'],
          ),
          room: person['type'] == 'resource',
        ),
  ];
  final organizerEmail = _email(json['organizer']);
  final isOrganizer = json['isOrganizer'] == true;
  final organizer = organizerEmail == null
      ? null
      : CalendarPerson(
          name: _text(organizerEmail['name']),
          email: _text(organizerEmail['address']),
          response: CalendarResponse.organizer,
          self: isOrganizer,
        );
  var response = _graphResponse(
    (json['responseStatus'] as Map<String, Object?>?)?['response'],
  );
  if (isOrganizer) response = CalendarResponse.organizer;
  final location = _text(
    (json['location'] as Map<String, Object?>?)?['displayName'],
  );
  final video =
      isVideoLink(
        _text((json['onlineMeeting'] as Map<String, Object?>?)?['joinUrl']) ??
            '',
      ) ??
      isVideoLink(_text(json['onlineMeetingUrl']) ?? '') ??
      videoLinkIn([
        location,
        _text((json['body'] as Map<String, Object?>?)?['content']),
      ]);
  return CalendarEvent(
    kind: CalendarKind.outlook,
    accountId: calendar.accountId,
    calendarId: calendar.id,
    eventId: series ?? id,
    occurrence: occurrence,
    title: _text(json['subject']) ?? '',
    start: start,
    end: end ?? start,
    allDay: allDay,
    location: location,
    videoLink: video,
    organizer: organizer,
    attendees: attendees,
    response: response,
    cancelled: json['isCancelled'] == true,
    sharedId: _text(json['iCalUId']),
    lock:
        calendar.lock ??
        (organizer != null && !isOrganizer ? CalendarLock.organizer : null),
    version: _text(json['changeKey']),
    occurrenceId: series == null ? null : id,
  );
}

Map<String, Object?>? _email(Object? person) =>
    person is Map<String, Object?> &&
        person['emailAddress'] is Map<String, Object?>
    ? person['emailAddress'] as Map<String, Object?>
    : null;

CalendarResponse _graphResponse(Object? response) => switch (response) {
  'accepted' => CalendarResponse.accepted,
  'tentativelyAccepted' => CalendarResponse.tentative,
  'declined' => CalendarResponse.declined,
  'organizer' => CalendarResponse.organizer,
  _ => CalendarResponse.none,
};

/// Graph's `{dateTime, timeZone}`, asked for in UTC.
///
/// An all-day event is dates, kept as the calendar wrote them. Graph writes
/// its days as midnights; should one come back moved off midnight by the
/// `outlook.timezone` asked for, it's taken back to the nearest midnight, the
/// day the event was made on, so the dates never depend on the zone.
DateTime? _when(Object? json, {required bool allDay}) {
  if (json is! Map) return null;
  final text = _text(json['dateTime']);
  if (text == null) return null;
  final zoned = RegExp(r'(Z|[+-]\d\d:\d\d)$').hasMatch(text);
  final at = DateTime.tryParse(zoned ? text : '${text}Z');
  if (at == null) return null;
  if (!allDay) return at.toUtc();
  final nearest = at.toUtc().add(const Duration(hours: 12));
  return DateTime.utc(nearest.year, nearest.month, nearest.day);
}

/// Changes and deletes events in one Outlook or Microsoft 365 account.
///
/// Each write reads the event again first and goes ahead only when its
/// change key is still the one it was read at, then sends that key as
/// `If-Match`, which Graph answers with 412, or 409 for a change key that
/// moved, when someone got there between the two. All of a series is written
/// to the series itself, read and written in the zone it was made in
/// (`originalStartTimeZone`, asked for through `Prefer: outlook.timezone`)
/// so its occurrences keep their time of day across a clock change, and
/// never moved to another day there, where its rule names its days. Graph
/// tells a meeting's guests itself: an organizer's change sends them the new
/// time, a delete cancels it.
class OutlookCalendarWriter implements CalendarWriter {
  OutlookCalendarWriter(this._http);

  final CalendarHttp _http;

  static const String _fields =
      'id,changeKey,subject,start,end,isAllDay,type,seriesMasterId,'
      'originalStart,attendees,organizer,isOrganizer,responseStatus,'
      'location,onlineMeeting,onlineMeetingUrl,body,isCancelled,iCalUId';

  @override
  CalendarGuestNotice get guestNotice => CalendarGuestNotice.byCalendar;

  @override
  Future<CalendarWriteResult> change(
    CalendarEvent event,
    CalendarChange to, {
    CalendarSpan span = CalendarSpan.one,
    bool tellGuests = true,
  }) => calendarWriting(() async {
    if (calendarRefusal(event, span, to) case final refusal?) return refusal;
    if (await _changed(event) case final result?) return result;
    if (spanOf(event, span) == CalendarSpan.one) {
      final timed =
          to.allDay != event.allDay ||
          to.start != event.start ||
          to.end != event.end;
      final body = {
        if (to.title != event.title) 'subject': to.title,
        if (to.location != event.location)
          'location': {'displayName': to.location ?? ''},
        if (timed) ...{
          'isAllDay': to.allDay,
          'start': _utc(to.start, to.allDay),
          'end': _utc(to.end, to.allDay),
        },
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
        body,
      );
    }
    final shift = seriesShift(event, to);
    final length = to.end.difference(to.start);
    final timed =
        shift != Duration.zero || length != event.end.difference(event.start);
    String? zone;
    if (timed) {
      final zones = await _http.send(
        'GET',
        _uri(event.eventId, select: 'originalStartTimeZone'),
      );
      if (zones.statusCode != 200) return _failure(zones);
      zone = _text(writeAnswer(zones)['originalStartTimeZone']);
      if (zone == null) return CalendarWriteResult.refused;
    }
    final master = await _http.send(
      'GET',
      _uri(event.eventId),
      headers: {if (zone != null) 'Prefer': 'outlook.timezone="$zone"'},
    );
    if (master.statusCode != 200) return _failure(master);
    final json = writeAnswer(master);
    final body = <String, Object?>{
      if (to.title != event.title) 'subject': to.title,
      if (to.location != event.location)
        'location': {'displayName': to.location ?? ''},
    };
    if (zone != null) {
      final start = json['start'];
      final from = start is Map ? _wallClock(start['dateTime']) : null;
      final answered = start is Map ? _text(start['timeZone']) : null;
      if (from == null || answered?.toLowerCase() != zone.toLowerCase()) {
        return CalendarWriteResult.refused;
      }
      final begins = from.add(shift);
      if (calendarDayText(begins) != calendarDayText(from)) {
        return CalendarWriteResult(
          CalendarWriteOutcome.refused,
          otherDay: true,
          zone: zone,
        );
      }
      body['start'] = {'dateTime': _wallText(begins), 'timeZone': zone};
      body['end'] = {
        'dateTime': _wallText(begins.add(length)),
        'timeZone': zone,
      };
    }
    final version = _text(json['changeKey']) ?? '';
    if (body.isEmpty) {
      return CalendarWriteResult(CalendarWriteOutcome.done, version: version);
    }
    return _write(event, 'PATCH', event.eventId, version, body);
  });

  @override
  Future<CalendarWriteResult> delete(
    CalendarEvent event, {
    CalendarSpan span = CalendarSpan.one,
    bool tellGuests = true,
  }) => calendarWriting(() async {
    if (calendarRefusal(event, span) case final refusal?) return refusal;
    if (await _changed(event) case final result?) return result;
    if (spanOf(event, span) == CalendarSpan.one) {
      return _write(
        event,
        'DELETE',
        event.occurrenceId ?? event.eventId,
        event.version!,
      );
    }
    final master = await _http.send(
      'GET',
      _uri(event.eventId, select: 'id,changeKey'),
    );
    if (master.statusCode != 200) return _failure(master);
    return _write(
      event,
      'DELETE',
      event.eventId,
      _text(writeAnswer(master)['changeKey']) ?? '',
    );
  });

  Uri _uri(String id, {String select = _fields}) =>
      Uri.parse(OutlookCalendarReader._base).replace(
        pathSegments: [
          ...Uri.parse(OutlookCalendarReader._base).pathSegments,
          'me',
          'events',
          id,
        ],
        queryParameters: {r'$select': select},
      );

  /// How [event] is now when its change key moved since it was read, or
  /// gone; null when it's still the event that was read.
  Future<CalendarWriteResult?> _changed(CalendarEvent event) async {
    final response = await _http.send(
      'GET',
      _uri(event.occurrenceId ?? event.eventId),
      headers: OutlookCalendarReader._prefer,
    );
    if (response.statusCode != 200) return _failure(response);
    final json = writeAnswer(response);
    if (_text(json['changeKey']) == event.version) return null;
    final now = outlookEvent(json, calendarOf(event));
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
    String version, [
    Map<String, Object?>? body,
  ]) async {
    final response = await _http.send(
      method,
      _uri(id),
      body: body,
      headers: {'If-Match': 'W/"$version"'},
    );
    return switch (response.statusCode) {
      200 => CalendarWriteResult(
        CalendarWriteOutcome.done,
        version: _text(writeAnswer(response)['changeKey']),
      ),
      204 => const CalendarWriteResult(CalendarWriteOutcome.done),
      409 || 412 =>
        await _changed(event) ??
            CalendarWriteResult(
              CalendarWriteOutcome.changedElsewhere,
              event: event,
            ),
      _ => _failure(response),
    };
  }

  /// Graph's answer as a result. Its 403 is the same whether the app's
  /// access only reads or the calendar refuses, and a calendar that refuses
  /// is already locked when read, so a 403 here asks for permission.
  static CalendarWriteResult _failure(http.Response response) {
    final status = response.statusCode;
    if (status == 404 || status == 410) return CalendarWriteResult.gone;
    if (status == 429 || status >= 500) return CalendarWriteResult.noConnection;
    if (status == 403) return CalendarWriteResult.needsPermission;
    return CalendarWriteResult.refused;
  }
}

/// [at] as Graph's `{dateTime, timeZone}` in UTC; for all day, the date's
/// midnight.
Map<String, Object?> _utc(DateTime at, bool allDay) => {
  'dateTime': allDay
      ? '${calendarDayText(at)}T00:00:00'
      : _wallText(at.toUtc()),
  'timeZone': 'UTC',
};

/// Graph's zone-less `dateTime`, as the wall clock it says, held in UTC
/// fields.
DateTime? _wallClock(Object? text) {
  if (text is! String) return null;
  final match = RegExp(
    r'^(\d{4})-(\d\d)-(\d\d)T(\d\d):(\d\d):(\d\d)',
  ).firstMatch(text);
  if (match == null) return null;
  final [year, month, day, hour, minute, second] = [
    for (var i = 1; i <= 6; i++) int.parse(match[i]!),
  ];
  return DateTime.utc(year, month, day, hour, minute, second);
}

String _wallText(DateTime at) =>
    '${calendarDayText(at)}T'
    '${at.hour.toString().padLeft(2, '0')}:'
    '${at.minute.toString().padLeft(2, '0')}:'
    '${at.second.toString().padLeft(2, '0')}';
