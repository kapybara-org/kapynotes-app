part of '../settings_dialog.dart';

extension _CalendarsSection on _SettingsDialogState {
  /// The calendars on this device, and what they show.
  List<Widget> _calendarsPane() => [
    CalendarsPane(
      keepsRunning: widget.layoutPrefs.keepRunningInBackground,
      keepRunning: () {
        _showSection(SettingsSection.general);
        WidgetsBinding.instance.addPostFrameCallback(
          (_) =>
              unawaited(_reveal(const ValueKey<String>('keep-running-toggle'))),
        );
      },
    ),
  ];
}
