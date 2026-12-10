import 'dart:io' show File, Platform;

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../core/platform.dart';
import 'reminder_host.dart';

/// The system's notifications through flutter_local_notifications:
/// UNUserNotificationCenter on iOS and macOS, AlarmManager on Android, toasts
/// on Windows and the desktop's notification service on Linux.
class PluginReminderHost implements ReminderHost {
  PluginReminderHost({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;

  /// The native side's news: "clockChanged" from iOS and macOS when the time
  /// zone or the clock changes (and macOS wakes), and "done" to Android's
  /// time-zone receiver once a reschedule with the app closed is through.
  static const MethodChannel channel = MethodChannel('kapynotes/reminders');

  /// Who the reminders' toasts come from on Windows: an AppUserModelID the
  /// plugin registers itself, and the toast activator whose COM server
  /// packaging/windows/kapynotes.iss writes. Change them together. The
  /// shortcuts and the process keep their own ID, so taskbar pins made
  /// before reminders still group with the window.
  static const String windowsAppId = 'Kapybara.KapyNotes';
  static const String windowsActivator = 'A4642D92-2F13-480D-8B6D-A325504AF5CB';

  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'reminders',
    'Reminders',
    description: 'Reminders you set on notes and tasks.',
    importance: Importance.high,
  );

  static const DarwinInitializationSettings _darwin =
      DarwinInitializationSettings(
        // Asked when the first reminder is set, never at launch.
        requestAlertPermission: false,
        requestSoundPermission: false,
        requestBadgePermission: false,
      );

  static const NotificationDetails _details = NotificationDetails(
    android: AndroidNotificationDetails(
      'reminders',
      'Reminders',
      channelDescription: 'Reminders you set on notes and tasks.',
      importance: Importance.high,
      priority: Priority.high,
      category: AndroidNotificationCategory.reminder,
    ),
    iOS: DarwinNotificationDetails(),
    macOS: DarwinNotificationDetails(),
    linux: LinuxNotificationDetails(),
    windows: WindowsNotificationDetails(),
  );

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  @override
  bool get holdsSchedule =>
      AppPlatform.isAndroid || AppPlatform.isIOS || AppPlatform.isMacOS;

  @override
  Future<void> initialize({
    required ValueChanged<String?> onTap,
    required VoidCallback onClockChanged,
  }) async {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'clockChanged') onClockChanged();
    });
    await _plugin.initialize(
      settings: InitializationSettings(
        android: const AndroidInitializationSettings('ic_reminder'),
        iOS: _darwin,
        macOS: _darwin,
        linux: const LinuxInitializationSettings(defaultActionName: 'Open'),
        windows: AppPlatform.isWindows
            ? WindowsInitializationSettings(
                appName: 'Kapy Notes',
                appUserModelId: windowsAppId,
                guid: windowsActivator,
                iconPath:
                    '${File(Platform.resolvedExecutable).parent.path}'
                    r'\data\flutter_assets\assets\branding\kapy_notes_logo.png',
              )
            : null,
      ),
      onDidReceiveNotificationResponse: (response) => onTap(response.payload),
    );
    await _android?.createNotificationChannel(_channel);
  }

  @override
  Future<String?> launchPayload() async {
    // Linux cannot start an app from a notification, and the plugin says so
    // by throwing.
    if (AppPlatform.isLinux) return null;
    final launch = await _plugin.getNotificationAppLaunchDetails();
    if (launch == null || !launch.didNotificationLaunchApp) return null;
    return launch.notificationResponse?.payload;
  }

  @override
  Future<List<HeldReminder>> held() async => [
    for (final request in await _plugin.pendingNotificationRequests())
      HeldReminder(
        id: request.id,
        title: request.title,
        body: request.body,
        payload: request.payload,
      ),
  ];

  /// The instant itself, in UTC: Android and Apple hold it as given, so a
  /// trip changes nothing until the scheduler hands it over again in the new
  /// zone.
  @override
  Future<void> schedule({
    required int id,
    required DateTime at,
    required String title,
    required String body,
    required String payload,
    required bool exact,
  }) => _plugin.zonedSchedule(
    id: id,
    scheduledDate: tz.TZDateTime.from(at, tz.UTC),
    notificationDetails: _details,
    androidScheduleMode: exact
        ? AndroidScheduleMode.exactAllowWhileIdle
        : AndroidScheduleMode.inexactAllowWhileIdle,
    title: title,
    body: body,
    payload: payload,
  );

  @override
  Future<void> cancel(int id) => _plugin.cancel(id: id);

  @override
  Future<void> show({
    required int id,
    required String title,
    required String body,
    required String payload,
  }) => _plugin.show(
    id: id,
    title: title,
    body: body,
    notificationDetails: _details,
    payload: payload,
  );

  @override
  Future<bool> canBeOnTime() async =>
      await _android?.canScheduleExactNotifications() ?? true;

  @override
  Future<void> allowOnTime() async =>
      await _android?.requestExactAlarmsPermission();

  @override
  Future<void> askPermission() async {
    if (AppPlatform.isAndroid) {
      await _android?.requestNotificationsPermission();
    } else if (AppPlatform.isIOS) {
      await _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, sound: true);
    } else if (AppPlatform.isMacOS) {
      await _plugin
          .resolvePlatformSpecificImplementation<
            MacOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, sound: true);
    }
  }

  @override
  Future<bool> allowed() async {
    if (AppPlatform.isAndroid) {
      return await _android?.areNotificationsEnabled() ?? true;
    }
    if (AppPlatform.isIOS) {
      final options = await _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.checkPermissions();
      return options?.isEnabled ?? true;
    }
    if (AppPlatform.isMacOS) {
      final options = await _plugin
          .resolvePlatformSpecificImplementation<
            MacOSFlutterLocalNotificationsPlugin
          >()
          ?.checkPermissions();
      return options?.isEnabled ?? true;
    }
    return true;
  }
}
