part of '../settings_dialog.dart';

extension _CalendarsSection on _SettingsDialogState {
  /// The calendars on this device, and what they show.
  List<Widget> _calendarsPane() => const [CalendarsPane()];
}
