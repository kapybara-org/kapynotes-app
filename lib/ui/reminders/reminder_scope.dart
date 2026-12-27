import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/platform.dart';
import '../../images/camera_capture.dart';
import '../../notify/reminder_scheduler.dart';
import 'reminder_notices.dart';

/// This device's reminders, for every control that shows or sets a time:
/// whether it can remind, the line When shows when it can't or may be late,
/// and the one way to ask for permission.
class ReminderScope extends InheritedNotifier<Listenable> {
  ReminderScope({
    super.key,
    required this.reminders,
    required this.syncOn,
    required this.keepsRunning,
    this.openKeepRunning,
    required super.child,
  }) : super(notifier: reminders.deviceState);

  final ReminderScheduler reminders;

  /// Whether another device of the account reminds too.
  final bool Function() syncOn;

  /// Whether the app stays running with its window closed, which is the only
  /// way Linux reminds.
  final bool Function() keepsRunning;

  /// Opens Settings at Keep running, for Linux's can't-remind line. Null
  /// where the app has no window to open it in.
  final VoidCallback? openKeepRunning;

  static ReminderScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ReminderScope>();

  /// The device the lines speak of.
  static ReminderDevice get device => AppPlatform.isMacOS
      ? ReminderDevice.mac
      : AppPlatform.isWindows
      ? ReminderDevice.pc
      : AppPlatform.isLinux
      ? ReminderDevice.linux
      : ReminderDevice.phone;

  /// Whether a reminder set now would not show on this device.
  bool get cantRemind => device == ReminderDevice.linux
      ? !keepsRunning()
      : !reminders.canNotify.value;

  /// Asks for permission the first time; never again after.
  void askPermission() => unawaited(reminders.askPermission());

  /// The line When shows above its button, if any: this device can't remind
  /// (P10, D5), or Android may run a reminder late (P9). A link that leads
  /// elsewhere in the app first calls [leave], which closes When. Settings,
  /// already open, passes [keepRunning] to take Linux's link to Keep running
  /// itself. With [synced] false, for what only this device reminds of, the
  /// line never says the other devices will. With [question], for the
  /// day's question, it says this device can't ask, and says nothing of a
  /// late alarm: a question a few minutes late is still asked that day.
  Widget? notice({
    required VoidCallback leave,
    VoidCallback? keepRunning,
    bool synced = true,
    bool question = false,
  }) {
    if (cantRemind) {
      return CantRemindLine(
        device: device,
        hasAsked: reminders.hasAsked,
        question: question,
        syncOn: !question && synced && syncOn(),
        onAskPermission: askPermission,
        onOpenSettings: device != ReminderDevice.linux
            ? () => unawaited(_openSettings())
            : keepRunning ??
                  switch (openKeepRunning) {
                    null => null,
                    final open => () {
                      leave();
                      open();
                    },
                  },
      );
    }
    if (reminders.mayComeLate.value && !question) {
      return MayComeLateLine(onAllow: () => unawaited(reminders.allowOnTime()));
    }
    return null;
  }

  /// The system's page for this app's notifications.
  static Future<void> _openSettings() async {
    try {
      if (AppPlatform.isMacOS) {
        await launchUrl(
          Uri.parse(
            'x-apple.systempreferences:'
            'com.apple.Notifications-Settings.extension',
          ),
        );
      } else if (AppPlatform.isWindows) {
        await launchUrl(Uri.parse('ms-settings:notifications'));
      } else if (AppPlatform.isIOS || AppPlatform.isAndroid) {
        await const CameraPhone().openSettings();
      }
    } catch (error) {
      debugPrint('KapyNotes: could not open notification settings: $error');
    }
  }
}
