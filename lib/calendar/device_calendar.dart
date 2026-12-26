import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/permissions.dart';
import '../core/platform.dart';
import '../import/apple_channel.dart';
import 'android_calendar.dart';
import 'apple_calendar.dart';
import 'calendar_model.dart';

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
