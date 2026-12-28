import 'package:flutter/foundation.dart';

import 'reminder.dart';

/// What a notification's tap hands back: its payload, and the id of the
/// button pressed, null for a plain tap.
typedef ReminderResponse = void Function(String? payload, String? action);

/// A notification the system holds for later, as the system tells it back.
@immutable
class HeldReminder {
  const HeldReminder({required this.id, this.title, this.body, this.payload});

  final int id;
  final String? title;
  final String? body;
  final String? payload;
}

/// The system's notifications, behind the one scheduler: the plugin in the
/// app, a fake in tests.
abstract class ReminderHost {
  /// Whether the system keeps a schedule while the app is closed: Android,
  /// iOS and macOS. Elsewhere the app keeps it, and shows each reminder
  /// itself while it runs.
  bool get holdsSchedule;

  /// Readies the system's side. [onTap] gets a tapped notification's
  /// payload and pressed button while the app runs; [onClockChanged] hears
  /// that the time zone or the clock changed, or the computer woke.
  Future<void> initialize({
    required ReminderResponse onTap,
    required VoidCallback onClockChanged,
  });

  /// The button whose press started the app, if one did. Asked with
  /// [launchPayload].
  Future<String?> launchAction();

  /// The payload of the notification whose tap started the app, if one did.
  /// Asked as soon as the app starts, alongside [initialize], and again
  /// once it is done when that said none.
  Future<String?> launchPayload();

  /// What the system holds for later.
  Future<List<HeldReminder>> held();

  /// Hands the system a reminder for [at], replacing one with the same [id].
  /// [exact] asks Android for an exact alarm; inexact may come up to an hour
  /// late. [kind] picks the channel it comes on, [actions] its buttons, and
  /// [expires] when a notification still showing goes away by itself, where
  /// the system can do that (Android).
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
  });

  /// Takes back what [id] names: one still to come, and one showing.
  Future<void> cancel(int id);

  /// Shows a reminder now.
  Future<void> show({
    required int id,
    required String title,
    required String body,
    required String payload,
    ReminderKind kind = ReminderKind.note,
    List<ReminderAction> actions = const [],
    DateTime? expires,
  });

  /// Whether reminders can arrive on time: false on Android without alarm
  /// access, true everywhere else.
  Future<bool> canBeOnTime();

  /// Opens Android's Alarms and reminders page for this app. Nothing
  /// elsewhere.
  Future<void> allowOnTime();

  /// Asks the person to allow notifications, where the system asks.
  Future<void> askPermission();

  /// Whether the system shows this app's notifications: false until it has
  /// asked on iOS and macOS, and after a no anywhere it asks.
  Future<bool> allowed();
}
