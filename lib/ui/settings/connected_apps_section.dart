part of '../settings_dialog.dart';

extension _ConnectedAppsSection on _SettingsDialogState {
  /// The apps on this computer that can use your notes.
  List<Widget> _connectedAppsPane() => const [McpPane()];
}
