import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/permissions.dart';
import '../import/apple_channel.dart';
import 'calendar_model.dart';

/// The Mac's own calendars: iCloud, the Google and Exchange accounts added
/// in System Settings, and those on this Mac alone.
abstract class AppleCalendar {
  /// Where calendar access stands, without asking.
  Future<PermissionState> status();

  /// Asks macOS for access the first time; answers where it then stands.
  Future<PermissionState> request();

  Future<List<CalendarInfo>> calendars();

  Future<List<CalendarEvent>> events(
    Iterable<String> calendarIds,
    CalendarWindow window,
  );

  /// Calls [onChange] whenever something changes in Calendar, until
  /// [unwatch].
  Future<void> watch(VoidCallback onChange);
  Future<void> unwatch();
}

/// [AppleCalendar] over the `kapynotes/calendar` channel
/// (macos/Runner/AppleCalendar.swift).
class AppleCalendarChannel implements AppleCalendar {
  AppleCalendarChannel([this._channel = const MethodChannel(channelName)]);

  static const channelName = 'kapynotes/calendar';

  final MethodChannel _channel;
  VoidCallback? _onChange;

  static final Map<Object?, PermissionState> _states = {
    for (final state in PermissionState.values) state.name: state,
  };

  Future<PermissionState> _state(String method) async {
    try {
      return _states[await _channel.invokeMethod<String>(method)] ??
          PermissionState.notAsked;
    } on PlatformException catch (error) {
      debugPrint('KapyNotes: calendar access unreadable: ${error.code}');
    } on MissingPluginException {
      // A build without the channel: nothing to ask.
    }
    return PermissionState.restricted;
  }

  @override
  Future<PermissionState> status() => _state('status');

  @override
  Future<PermissionState> request() => _state('request');

  @override
  Future<List<CalendarInfo>> calendars() async => [
    for (final item in appleMaps(await _call('calendars')))
      ?appleCalendarInfo(item),
  ];

  @override
  Future<List<CalendarEvent>> events(
    Iterable<String> calendarIds,
    CalendarWindow window,
  ) async {
    final ids = calendarIds.toList();
    if (ids.isEmpty) return const [];
    return [
      for (final item in appleMaps(
        await _call('events', {
          'calendars': ids,
          'start': window.start.toIso8601String(),
          'end': window.end.toIso8601String(),
        }),
      ))
        ?appleEvent(item),
    ];
  }

  Future<Object?> _call(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<Object?>(method, arguments);
    } on PlatformException catch (error) {
      debugPrint('KapyNotes: Calendar read failed: ${error.code}');
    } on MissingPluginException {
      // As above.
    }
    return null;
  }

  @override
  Future<void> watch(VoidCallback onChange) async {
    _onChange = onChange;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') _onChange?.call();
    });
    await _call('watch');
  }

  @override
  Future<void> unwatch() async {
    _onChange = null;
    _channel.setMethodCallHandler(null);
    await _call('unwatch');
  }
}

/// One of the channel's calendars.
CalendarInfo? appleCalendarInfo(Map<String, Object?> json) {
  final id = appleText(json['id']);
  if (id == null) return null;
  return CalendarInfo(
    kind: CalendarKind.apple,
    accountId: appleAccountId,
    id: id,
    name: appleText(json['name']) ?? 'Calendar',
    color: hexColor(json['color']),
    group: appleText(json['group']),
  );
}

/// One of the channel's events. An all-day event also comes with the dates
/// Calendar gives it, `startDay` and the exclusive `endDay`, which are what
/// it keeps.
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
    accountId: appleAccountId,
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
  );
}
