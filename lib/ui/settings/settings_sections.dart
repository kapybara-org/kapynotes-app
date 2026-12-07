import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import '../../core/theme.dart';

/// Settings' sections, in the order the sidebar lists them.
enum SettingsSection {
  general,
  appearance,
  notes,
  voice,
  kapyAi,
  connectedApps,
  shortcuts,
  privacy,
  account,
  sharing,
  about,
}

extension SettingsSectionCopy on SettingsSection {
  String get label => switch (this) {
    SettingsSection.general => 'General',
    SettingsSection.appearance => 'Appearance',
    SettingsSection.notes => 'Notes',
    SettingsSection.voice => 'Voice notes',
    SettingsSection.kapyAi => 'Kapy AI',
    SettingsSection.connectedApps => 'Connected apps',
    SettingsSection.shortcuts => 'Shortcuts',
    SettingsSection.privacy => 'Privacy & data',
    SettingsSection.account => 'Account & sync',
    SettingsSection.sharing => 'Sharing',
    SettingsSection.about => 'About',
  };

  /// The words search also knows a section by: its old names among them.
  List<String> get keywords => switch (this) {
    SettingsSection.general => const ['window', 'startup', 'running'],
    SettingsSection.appearance => const ['theme', 'look', 'dark mode'],
    SettingsSection.notes => const ['typing', 'paper', 'font', 'tags'],
    SettingsSection.voice => const ['voice & ai', 'recording', 'transcription'],
    SettingsSection.kapyAi => const ['voice & ai', 'assistant', 'chat'],
    SettingsSection.connectedApps => const [
      'connect an app',
      'mcp',
      'codex',
      'claude code',
    ],
    SettingsSection.shortcuts => const ['keys', 'hotkeys', 'keyboard'],
    SettingsSection.privacy => const [
      'permissions',
      'backup',
      'hidden notes',
      'usage counts',
    ],
    SettingsSection.account => const ['profile', 'plan', 'sign in', 'devices'],
    SettingsSection.sharing => const ['people', 'invite', 'share'],
    SettingsSection.about => const ['about & updates', 'version', 'update'],
  };

  /// What is behind the label, for search and under each section on an
  /// Android phone's list.
  String get summary => switch (this) {
    SettingsSection.general =>
      AppPlatform.isMobile
          ? 'Opening, numbers, time zone'
          : 'Startup, window, opening, numbers',
    SettingsSection.appearance => 'Light or dark, theme, size',
    SettingsSection.notes => 'Paper, font, typing, tags',
    SettingsSection.voice => 'Recording, speech to text, translation',
    SettingsSection.kapyAi =>
      AppPlatform.isMobile
          ? 'Answers, memory, your own key'
          : 'Answers, memory, the apps you use',
    SettingsSection.connectedApps => 'Apps that can use your notes',
    SettingsSection.shortcuts => 'Every key, and changing them',
    SettingsSection.privacy => 'Permissions, Hidden Notes, backup',
    SettingsSection.account => 'Plan, sync, devices, security',
    SettingsSection.sharing => 'The people you share notes with',
    SettingsSection.about => 'Version and updates',
  };

  /// The line icon the ⌘K menu shows beside a setting it found.
  KapyIconData get icon => switch (this) {
    SettingsSection.general => KapyIcons.settingsOutlined,
    SettingsSection.appearance => KapyIcons.paintBoardOutlined,
    SettingsSection.notes => KapyIcons.noteOutlined,
    SettingsSection.voice => KapyIcons.micRounded,
    SettingsSection.kapyAi => KapyIcons.sparklesOutlined,
    SettingsSection.connectedApps => KapyIcons.computerOutlined,
    SettingsSection.shortcuts => KapyIcons.commandOutlined,
    SettingsSection.privacy => KapyIcons.lockRounded,
    SettingsSection.account => KapyIcons.accountCircleOutlined,
    SettingsSection.sharing => KapyIcons.groupOutlined,
    SettingsSection.about => KapyIcons.infoOutlined,
  };

  /// The tile's colours, top to bottom: one bright hue per section from the
  /// same family, the same in light and dark, as System Settings draws them.
  /// Notes stays amber, since orange is the accent.
  (Color, Color) get tileColors => switch (this) {
    SettingsSection.general ||
    SettingsSection.about => const (Color(0xFFA1A1A6), Color(0xFF7C7C82)),
    SettingsSection.appearance => const (Color(0xFF7D7AFF), Color(0xFF5856D6)),
    SettingsSection.notes => const (Color(0xFFFFC53D), Color(0xFFF0A00A)),
    SettingsSection.voice => const (Color(0xFFFF5C7A), Color(0xFFF0325A)),
    SettingsSection.kapyAi => const (Color(0xFFC17BF0), Color(0xFF9550E0)),
    SettingsSection.connectedApps => const (
      Color(0xFF4CC5DC),
      Color(0xFF1FA2BC),
    ),
    SettingsSection.shortcuts => const (Color(0xFF7C7C84), Color(0xFF56565E)),
    SettingsSection.privacy ||
    SettingsSection.account => const (Color(0xFF3D9BFF), Color(0xFF0A74F0)),
    SettingsSection.sharing => const (Color(0xFF4CD272), Color(0xFF28B04E)),
  };

  /// The mark drawn white on the tile.
  KapyIconData get tileIcon => switch (this) {
    SettingsSection.general => KapyIcons.settingsGearOutlined,
    SettingsSection.appearance => KapyIcons.sunOutlined,
    SettingsSection.notes => KapyIcons.noteOutlined,
    SettingsSection.voice => KapyIcons.micRounded,
    SettingsSection.kapyAi => KapyIcons.aiMagicOutlined,
    SettingsSection.connectedApps => KapyIcons.plugOutlined,
    SettingsSection.shortcuts => KapyIcons.commandOutlined,
    SettingsSection.privacy => KapyIcons.shieldOutlined,
    SettingsSection.account => KapyIcons.cloudRounded,
    SettingsSection.sharing => KapyIcons.groupOutlined,
    SettingsSection.about => KapyIcons.infoOutlined,
  };
}

/// A section's coloured tile with its white mark: 16 or 22 in the sidebar,
/// 30 on a phone's list, 40 on a suggestion, lit a little from the top.
/// Android draws it round.
class SettingsTile extends StatelessWidget {
  const SettingsTile(
    this.section, {
    super.key,
    this.size = 22,
    this.dimmed = false,
  });

  final SettingsSection section;
  final double size;

  /// Quieted, for a section a search found nothing in.
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final round = AppPlatform.isAndroid;
    final (top, bottom) = section.tileColors;
    final tile = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [top, bottom],
        ),
        shape: round ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: round ? null : BorderRadius.circular(size * 0.25),
      ),
      child: KapyIcon.onTile(section.tileIcon, size: size * 0.68),
    );
    if (!dimmed) return tile;
    return Opacity(
      opacity: context.palette.brightness == Brightness.dark ? 0.32 : 0.4,
      child: tile,
    );
  }
}
