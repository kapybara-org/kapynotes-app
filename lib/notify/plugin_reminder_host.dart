import 'dart:async';
import 'dart:convert';
import 'dart:io' show File, Platform;

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../core/platform.dart';
import 'reminder.dart';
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

  /// The day's question's own channel, so it can be silenced apart from
  /// reminders in Android's settings.
  static const AndroidNotificationChannel _checkInChannel =
      AndroidNotificationChannel(
        'check-in',
        'How was your day?',
        description: 'The question Kapy Notes asks once a day.',
        importance: Importance.high,
      );

  /// The day's question's buttons on iOS and macOS, opening the app: Write,
  /// and with a call offered, Call Kapy too.
  static const String _checkInCategory = 'check-in';
  static const String _checkInCallCategory = 'check-in-call';

  static DarwinNotificationAction _darwinAction(ReminderAction action) =>
      DarwinNotificationAction.plain(
        action.name,
        action.label,
        options: const {DarwinNotificationActionOption.foreground},
      );

  static final DarwinInitializationSettings _darwin =
      DarwinInitializationSettings(
        // Asked when the first reminder is set, never at launch.
        requestAlertPermission: false,
        requestSoundPermission: false,
        requestBadgePermission: false,
        notificationCategories: [
          DarwinNotificationCategory(
            _checkInCategory,
            actions: [_darwinAction(ReminderAction.write)],
          ),
          DarwinNotificationCategory(
            _checkInCallCategory,
            actions: [
              _darwinAction(ReminderAction.write),
              _darwinAction(ReminderAction.call),
            ],
          ),
        ],
      );

  /// What a notification of [kind] looks like, with [actions] for buttons
  /// and, on Android, gone by itself at [expires]. On Windows a button's
  /// arguments are what its press hands back as the payload, so each
  /// carries [payload] with the button's id in it.
  static NotificationDetails _detailsFor({
    required ReminderKind kind,
    required List<ReminderAction> actions,
    required String payload,
    DateTime? expires,
    DateTime? from,
  }) {
    if (kind != ReminderKind.checkIn) return _details;
    final timeout = expires?.difference(from ?? DateTime.now()).inMilliseconds;
    final darwin = DarwinNotificationDetails(
      categoryIdentifier: actions.contains(ReminderAction.call)
          ? _checkInCallCategory
          : _checkInCategory,
    );
    return NotificationDetails(
      android: AndroidNotificationDetails(
        _checkInChannel.id,
        _checkInChannel.name,
        channelDescription: _checkInChannel.description,
        importance: Importance.high,
        priority: Priority.high,
        category: AndroidNotificationCategory.reminder,
        timeoutAfter: timeout != null && timeout > 0 ? timeout : null,
        actions: [
          for (final action in actions)
            AndroidNotificationAction(
              action.name,
              action.label,
              showsUserInterface: true,
            ),
        ],
      ),
      iOS: darwin,
      macOS: darwin,
      linux: LinuxNotificationDetails(
        actions: [
          for (final action in actions)
            LinuxNotificationAction(key: action.name, label: action.label),
        ],
      ),
      windows: WindowsNotificationDetails(
        actions: [
          for (final action in actions)
            WindowsAction(
              content: action.label,
              arguments: pressedPayload(payload, action),
            ),
        ],
      ),
    );
  }

  /// [payload] with [action] written into it, for a Windows button.
  static String pressedPayload(String payload, ReminderAction action) {
    final raw = jsonDecode(payload);
    return raw is Map ? jsonEncode({...raw, 'pressed': action.name}) : payload;
  }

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

  /// Done once [initialize] has run, well or not: Windows says what started
  /// the app only after.
  final Completer<void> _initialized = Completer();

  @override
  Future<void> initialize({
    required ReminderResponse onTap,
    required VoidCallback onClockChanged,
  }) async {
    try {
      await _initialize(onTap: onTap, onClockChanged: onClockChanged);
    } finally {
      if (!_initialized.isCompleted) _initialized.complete();
    }
  }

  Future<void> _initialize({
    required ReminderResponse onTap,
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
                    r'\data\flutter_assets\assets\branding\kapynotes_notification.png',
              )
            : null,
      ),
      onDidReceiveNotificationResponse: (response) =>
          onTap(response.payload, _actionOf(response)),
    );
    await _android?.createNotificationChannel(_channel);
    await _android?.createNotificationChannel(_checkInChannel);
  }

  /// The button pressed, or null for a plain tap. Windows hands back a
  /// button's arguments as both, so its button is read from the payload.
  static String? _actionOf(NotificationResponse? response) {
    final action = response?.actionId;
    return action == null || action == response?.payload ? null : action;
  }

  /// What started the app, asked of the system once it is ready: an answer
  /// from before [initialize] is done can still change, and is asked again.
  Future<NotificationResponse?> _launchResponse() {
    if (_launch case final known?) return known;
    final asked = _readLaunchResponse();
    if (_initialized.isCompleted) _launch = asked;
    return asked;
  }

  Future<NotificationResponse?>? _launch;

  Future<NotificationResponse?> _readLaunchResponse() async {
    // Linux cannot start an app from a notification, and the plugin says so
    // by throwing.
    if (AppPlatform.isLinux) return null;
    if (AppPlatform.isWindows) await _initialized.future;
    final launch = await _plugin.getNotificationAppLaunchDetails();
    if (launch == null || !launch.didNotificationLaunchApp) return null;
    return launch.notificationResponse;
  }

  @override
  Future<String?> launchPayload() async => (await _launchResponse())?.payload;

  @override
  Future<String?> launchAction() async => _actionOf(await _launchResponse());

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
    ReminderKind kind = ReminderKind.note,
    List<ReminderAction> actions = const [],
    DateTime? expires,
  }) => _plugin.zonedSchedule(
    id: id,
    scheduledDate: tz.TZDateTime.from(at, tz.UTC),
    notificationDetails: _detailsFor(
      kind: kind,
      actions: actions,
      payload: payload,
      expires: expires,
      from: at,
    ),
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
    ReminderKind kind = ReminderKind.note,
    List<ReminderAction> actions = const [],
    DateTime? expires,
  }) => _plugin.show(
    id: id,
    title: title,
    body: body,
    notificationDetails: _detailsFor(
      kind: kind,
      actions: actions,
      payload: payload,
      expires: expires,
    ),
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
