import 'package:material_ui/material_ui.dart';

import '../../core/iconography.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import 'settings_glyphs.dart';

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

  /// The tile's colour: one hue per section, the same in light and dark.
  Color get tint => switch (this) {
    SettingsSection.general => const Color(0xFF6E6E73),
    SettingsSection.appearance => const Color(0xFF5458C8),
    SettingsSection.notes => const Color(0xFF8F6219),
    SettingsSection.voice => const Color(0xFFA3428A),
    SettingsSection.kapyAi => const Color(0xFF7A4FC6),
    SettingsSection.connectedApps => const Color(0xFF23807F),
    SettingsSection.shortcuts => const Color(0xFF5F6B78),
    SettingsSection.privacy => const Color(0xFF2D6CB8),
    SettingsSection.account => const Color(0xFF2D6CB8),
    SettingsSection.sharing => const Color(0xFF37804C),
    SettingsSection.about => const Color(0xFF5E7387),
  };

  SettingsGlyph get glyph => switch (this) {
    SettingsSection.general => SettingsTileGlyphs.general,
    SettingsSection.appearance => SettingsTileGlyphs.appearance,
    SettingsSection.notes => SettingsTileGlyphs.notes,
    SettingsSection.voice => SettingsTileGlyphs.microphone,
    SettingsSection.kapyAi => SettingsTileGlyphs.sparkles,
    SettingsSection.connectedApps => SettingsTileGlyphs.plug,
    SettingsSection.shortcuts => SettingsTileGlyphs.command,
    SettingsSection.privacy => SettingsTileGlyphs.shield,
    SettingsSection.account => SettingsTileGlyphs.sync,
    SettingsSection.sharing => SettingsTileGlyphs.people,
    SettingsSection.about => SettingsTileGlyphs.info,
  };
}

/// The marks drawn white on the coloured tiles, from the design's paths.
abstract final class SettingsTileGlyphs {
  static final general = SettingsGlyph([
    SettingsGlyph.circle(12, 12, 3),
    'M12 2.8v2.4M12 18.8v2.4M21.2 12h-2.4M5.2 12H2.8M18.5 5.5l-1.7 1.7M7.2 '
        '16.8l-1.7 1.7M18.5 18.5l-1.7-1.7M7.2 7.2 5.5 5.5',
  ], weight: 1.9);
  static final appearance = SettingsGlyph(
    [SettingsGlyph.circle(12, 12, 8)],
    fills: const ['M12 4a8 8 0 0 1 0 16z'],
    weight: 1.9,
  );
  static const notes = SettingsGlyph([
    'M14 3.5H7.5a2 2 0 0 0-2 2v13a2 2 0 0 0 2 2h9a2 2 0 0 0 2-2V8z',
    'M14 3.5V8h4.5',
    'M9 13h6M9 16.5h4',
  ], weight: 1.9);
  static const microphone = SettingsGlyph([
    'M12 3.5a3 3 0 0 1 3 3V11a3 3 0 0 1-6 0V6.5a3 3 0 0 1 3-3z',
    'M5.5 11a6.5 6.5 0 0 0 13 0M12 17.5V20.5',
  ], weight: 1.9);
  static const sparkles = SettingsGlyph([
    'M11 4l1.7 4.8L17.5 10.5l-4.8 1.7L11 17l-1.7-4.8L4.5 10.5l4.8-1.7z',
    'M18 15.5l.7 1.8 1.8.7-1.8.7-.7 1.8-.7-1.8-1.8-.7 1.8-.7z',
  ], weight: 1.9);
  static const plug = SettingsGlyph([
    'M9 3.5v4M15 3.5v4',
    'M6.5 7.5h11v3.5a5.5 5.5 0 0 1-11 0z',
    'M12 16.5v4',
  ], weight: 1.9);
  static const command = SettingsGlyph([
    'M15 6.5v11a2.5 2.5 0 1 0 2.5-2.5h-11A2.5 2.5 0 1 0 9 17.5v-11A2.5 2.5 0 '
        '1 0 6.5 9h11A2.5 2.5 0 1 0 15 6.5',
  ], weight: 1.9);
  static const shield = SettingsGlyph([
    'M12 3.5l6.5 2.6v5c0 4.2-2.8 7.7-6.5 9.4-3.7-1.7-6.5-5.2-6.5-9.4v-5z',
  ], weight: 1.9);
  static const sync = SettingsGlyph([
    'M19 8.5A7.5 7.5 0 0 0 5.6 7.4M5 15.5a7.5 7.5 0 0 0 13.4 1.1',
    'M19 4.5v4h-4M5 19.5v-4h4',
  ], weight: 1.9);
  static final people = SettingsGlyph([
    SettingsGlyph.circle(9, 8.5, 3.2),
    'M3.5 19.5a5.5 5.5 0 0 1 11 0',
    'M15.5 5.5a3.2 3.2 0 0 1 0 6.2M20.5 19.5a5.5 5.5 0 0 0-3.5-5.1',
  ], weight: 1.9);
  static final info = SettingsGlyph([
    SettingsGlyph.circle(12, 12, 8.5),
    'M12 11v5M12 8h.01',
  ], weight: 1.9);
}

/// A section's coloured tile with its white mark: 22 in the sidebar, 28 on a
/// suggestion and on a phone's list. Android draws it round.
class SettingsTile extends StatelessWidget {
  const SettingsTile({
    super.key,
    required this.tint,
    required this.glyph,
    this.size = 22,
    this.dimmed = false,
  });

  SettingsTile.of(
    SettingsSection section, {
    Key? key,
    double size = 22,
    bool dimmed = false,
  }) : this(
         key: key,
         tint: section.tint,
         glyph: section.glyph,
         size: size,
         dimmed: dimmed,
       );

  final Color tint;
  final SettingsGlyph glyph;
  final double size;

  /// Quieted, for a section a search found nothing in.
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final round = AppPlatform.isAndroid;
    final tile = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: tint,
        shape: round ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: round ? null : BorderRadius.circular(size * 0.27),
      ),
      child: SettingsGlyphIcon(glyph, size: size * 0.64, color: Colors.white),
    );
    if (!dimmed) return tile;
    return Opacity(
      opacity: context.palette.brightness == Brightness.dark ? 0.32 : 0.4,
      child: tile,
    );
  }
}
