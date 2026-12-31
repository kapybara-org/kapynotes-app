import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/permissions.dart';
import '../core/platform.dart';
import '../import/apple_channel.dart';
import 'android_calendar.dart';
import 'apple_calendar.dart';
import 'calendar_model.dart';
import 'calendar_writer.dart';

/// The calendars this device already has: on a Mac or an iPhone, Apple
/// Calendar with iCloud and the accounts added in Settings; on Android, the
/// phone's calendars with its Google accounts. Read only.
abstract class DeviceCalendar {
  /// Which calendars these are, for their keys and their name.
  CalendarKind get kind;

  /// Where calendar access stands, without asking.
  Future<PermissionState> status();

  /// Asks the system for access the first time; answers where it then
  /// stands.
  Future<PermissionState> request();

  /// Where access to change events stands, without asking. Apple's full
  /// access already changes them; Android asks for it apart.
  Future<PermissionState> writeStatus();

  /// Asks the system to let the app change events; answers where it then
  /// stands.
  Future<PermissionState> requestWrite();

  Future<List<CalendarInfo>> calendars();

  Future<List<CalendarEvent>> events(
    Iterable<String> calendarIds,
    CalendarWindow window,
  );

  /// Calls [onChange] whenever something changes in the calendars, until
  /// [unwatch].
  Future<void> watch(VoidCallback onChange);
  Future<void> unwatch();

  /// This device's, or null where there is none to read: Windows and Linux.
  static DeviceCalendar? forThisDevice() {
    if (AppPlatform.isMacOS || AppPlatform.isIOS) return AppleCalendarChannel();
    if (AppPlatform.isAndroid) return AndroidCalendarChannel();
    return null;
  }
}

/// A [DeviceCalendar] over the `kapynotes/calendar` channel, which the Mac,
/// the iPhone and Android each answer: macos/Runner/AppleCalendar.swift,
/// ios/Runner/AppleCalendar.swift and PhoneCalendar.kt. Each side shapes its
/// calendars and events its own way, so [calendarFrom] and [eventFrom] read
/// them.
abstract class DeviceCalendarChannel implements DeviceCalendar {
  DeviceCalendarChannel([this._channel = const MethodChannel(channelName)]);

  static const channelName = 'kapynotes/calendar';

  final MethodChannel _channel;
  VoidCallback? _onChange;

  CalendarInfo? calendarFrom(Map<String, Object?> json);
  CalendarEvent? eventFrom(Map<String, Object?> json);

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
  Future<PermissionState> writeStatus() => status();

  @override
  Future<PermissionState> requestWrite() => request();

  /// [method]'s answer, as access stands: for a side that asks for changing
  /// events apart.
  @protected
  Future<PermissionState> stateOf(String method) => _state(method);

  @override
  Future<List<CalendarInfo>> calendars() async => [
    for (final item in appleMaps(await _call('calendars'))) ?calendarFrom(item),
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
          'startMillis': window.start.millisecondsSinceEpoch,
          'endMillis': window.end.millisecondsSinceEpoch,
        }),
      ))
        ?eventFrom(item),
    ];
  }

  Future<Object?> _call(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<Object?>(method, arguments);
    } on PlatformException catch (error) {
      debugPrint('KapyNotes: calendar read failed: ${error.code}');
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

/// Changes and deletes events in this device's own calendars, through
/// [DeviceCalendarChannel]'s channel: `change` and `delete`, each with the
/// event as it was read, `{calendar, id, occurrenceId, occurrenceMillis,
/// atMillis, version, span}`, and for `change` what it becomes, `{title,
/// location, allDay, startMillis, endMillis, startDay, endDay, shiftMillis,
/// lengthMillis}`, all-day dates as `YYYY-MM-DD` with the end exclusive.
/// The native side reads the event again and writes only when its digest is
/// still the version read, and answers `{outcome, version, event}`, the
/// event as the readers shape it. The calendar's own account tells guests;
/// the app can't choose.
class DeviceCalendarWriter implements CalendarWriter {
  DeviceCalendarWriter(this._calendar);

  final DeviceCalendarChannel _calendar;

  @override
  CalendarGuestNotice get guestNotice => CalendarGuestNotice.byCalendar;

  @override
  Future<CalendarWriteResult> change(
    CalendarEvent event,
    CalendarChange to, {
    CalendarSpan span = CalendarSpan.one,
    bool tellGuests = true,
  }) async {
    if (calendarRefusal(event, span, to) case final refusal?) return refusal;
    return _call('change', {
      ..._target(event, span),
      'title': to.title,
      'location': to.location,
      'allDay': to.allDay,
      'startMillis': to.start.millisecondsSinceEpoch,
      'endMillis': to.end.millisecondsSinceEpoch,
      'startDay': to.allDay ? calendarDayText(to.start) : null,
      'endDay': to.allDay ? calendarDayText(to.end) : null,
      'shiftMillis': seriesShift(event, to).inMilliseconds,
      'lengthMillis': to.end.difference(to.start).inMilliseconds,
    });
  }

  @override
  Future<CalendarWriteResult> delete(
    CalendarEvent event, {
    CalendarSpan span = CalendarSpan.one,
    bool tellGuests = true,
  }) async {
    if (calendarRefusal(event, span) case final refusal?) return refusal;
    return _call('delete', _target(event, span));
  }

  Map<String, Object?> _target(CalendarEvent event, CalendarSpan span) => {
    'calendar': event.calendarId,
    'id': event.eventId,
    'occurrenceId': event.occurrenceId,
    'occurrenceMillis': event.occurrence?.millisecondsSinceEpoch,
    'atMillis': event.start.millisecondsSinceEpoch,
    'version': event.version,
    'span': spanOf(event, span).name,
  };

  Future<CalendarWriteResult> _call(
    String method,
    Map<String, Object?> arguments,
  ) async {
    final Map<Object?, Object?>? answer;
    try {
      answer = await _calendar._channel.invokeMapMethod<Object?, Object?>(
        method,
        arguments,
      );
    } on PlatformException catch (error) {
      debugPrint('KapyNotes: calendar write failed: ${error.code}');
      return CalendarWriteResult.refused;
    } on MissingPluginException {
      return CalendarWriteResult.refused;
    }
    final outcome = CalendarWriteOutcome.values.asNameMap()[answer?['outcome']];
    if (outcome == null) return CalendarWriteResult.refused;
    final event = answer?['event'];
    return CalendarWriteResult(
      outcome,
      version: appleText(answer?['version']),
      event: event is Map ? _calendar.eventFrom(appleMap(event)) : null,
    );
  }
}
