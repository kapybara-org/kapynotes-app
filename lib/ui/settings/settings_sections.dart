import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import '../../core/theme.dart';

/// Settings' sections, in the order the sidebar lists them.
enum SettingsSection {
  general,
  appearance,
  notes,
  calendars,
  phoneShortcuts,
  voice,
  meetings,
  kapyAi,
  connectedApps,
  shortcuts,
  privacy,
  account,
  sharing,
  linkDevice,
  about,
}

extension SettingsSectionCopy on SettingsSection {
  String get label => switch (this) {
    SettingsSection.general => 'General',
    SettingsSection.appearance => 'Appearance',
    SettingsSection.notes => 'Notes',
    SettingsSection.calendars => 'Calendars',
    SettingsSection.phoneShortcuts => 'Shortcuts',
    SettingsSection.voice => 'Voice notes',
    SettingsSection.meetings => 'Meetings',
    SettingsSection.kapyAi => 'Kapy AI',
    SettingsSection.connectedApps => 'Connected apps',
    SettingsSection.shortcuts => 'Shortcuts',
    SettingsSection.privacy => 'Privacy & data',
    SettingsSection.account => 'Account & sync',
    SettingsSection.sharing => 'Sharing',
    SettingsSection.linkDevice => 'Link a device',
    SettingsSection.about => 'About',
  };

  /// The words search also knows a section by: its old names among them.
  List<String> get keywords => switch (this) {
    SettingsSection.general => const ['window', 'startup', 'running'],
    SettingsSection.appearance => const ['theme', 'look', 'dark mode'],
    SettingsSection.notes => const [
      'typing',
      'paper',
      'font',
      'tags',
      'how was your day',
      'notification',
    ],
    SettingsSection.calendars => const [
      'meetings',
      'events',
      'Google Calendar',
      'Outlook',
      'Apple Calendar',
    ],
    SettingsSection.phoneShortcuts => const [
      'back tap',
      'action button',
      'siri',
      'tiles',
      'widget',
      'call kapy',
    ],
    SettingsSection.voice => const ['voice & ai', 'recording', 'transcription'],
    SettingsSection.meetings => const [
      'calls',
      'record a call',
      'zoom',
      'teams',
    ],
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
    SettingsSection.linkDevice => const [
      'new phone',
      'new computer',
      'sign in',
      'scan',
      'code',
    ],
    SettingsSection.about => const ['about & updates', 'version', 'update'],
  };

  /// Whether this device lists the section at all, before a build decides
  /// calendars, the account, and the rest. Only the two Shortcuts pages
  /// differ by device.
  bool get listedHere => switch (this) {
    SettingsSection.shortcuts => AppPlatform.isDesktop,
    SettingsSection.phoneShortcuts => AppPlatform.isMobile,
    _ => true,
  };

  /// What is behind the label, for search and under each section on an
  /// Android phone's list.
  String get summary => switch (this) {
    SettingsSection.general =>
      AppPlatform.isMobile
          ? 'Opening, numbers, time zone'
          : 'Startup, window, opening, numbers',
    SettingsSection.appearance => 'Light or dark, theme, size',
    SettingsSection.notes => 'Each day, paper, font, typing, tags',
    SettingsSection.calendars => 'Your calendars, and what they show',
    SettingsSection.phoneShortcuts => 'Call Kapy and a new note, one tap away',
    SettingsSection.voice => 'Recording, speech to text, translation',
    SettingsSection.meetings => 'Recording calls and what happens after',
    SettingsSection.kapyAi =>
      AppPlatform.isMobile
          ? 'Answers, memory, your own key'
          : 'Answers, memory, the apps you use',
    SettingsSection.connectedApps => 'Apps that can use your notes',
    SettingsSection.shortcuts => 'Every key, and changing them',
    SettingsSection.privacy => 'Permissions, Hidden Notes, backup',
    SettingsSection.account => 'Plan, sync, devices, security',
    SettingsSection.sharing => 'The people you share notes with',
    SettingsSection.linkDevice => 'Sign in on a new phone or computer',
    SettingsSection.about => 'Version and updates',
  };

  /// The line icon the ⌘K menu shows beside a setting it found.
  KapyIconData get icon => switch (this) {
    SettingsSection.general => KapyIcons.settingsOutlined,
    SettingsSection.appearance => KapyIcons.paintBoardOutlined,
    SettingsSection.notes => KapyIcons.noteOutlined,
    SettingsSection.calendars => KapyIcons.calendarDateOutlined,
    SettingsSection.phoneShortcuts => KapyIcons.smartPhoneOutlined,
    SettingsSection.voice => KapyIcons.micRounded,
    SettingsSection.meetings => KapyIcons.videoOutlined,
    SettingsSection.kapyAi => KapyIcons.sparklesOutlined,
    SettingsSection.connectedApps => KapyIcons.computerOutlined,
    SettingsSection.shortcuts => KapyIcons.commandOutlined,
    SettingsSection.privacy => KapyIcons.lockRounded,
    SettingsSection.account => KapyIcons.accountCircleOutlined,
    SettingsSection.sharing => KapyIcons.groupOutlined,
    SettingsSection.linkDevice => KapyIcons.linkDeviceOutlined,
    SettingsSection.about => KapyIcons.infoOutlined,
  };

  /// The line icon Settings draws beside the section's name.
  KapyIconData get settingsIcon => switch (this) {
    SettingsSection.general => KapyIcons.settingsGearOutlined,
    SettingsSection.appearance => KapyIcons.sunOutlined,
    SettingsSection.notes => KapyIcons.noteOutlined,
    SettingsSection.calendars => KapyIcons.calendarDateOutlined,
    SettingsSection.phoneShortcuts => KapyIcons.smartPhoneOutlined,
    SettingsSection.voice => KapyIcons.micRounded,
    SettingsSection.meetings => KapyIcons.videoOutlined,
    SettingsSection.kapyAi => KapyIcons.aiMagicOutlined,
    SettingsSection.connectedApps => KapyIcons.plugOutlined,
    SettingsSection.shortcuts => KapyIcons.commandOutlined,
    SettingsSection.privacy => KapyIcons.shieldOutlined,
    SettingsSection.account => KapyIcons.cloudRounded,
    SettingsSection.sharing => KapyIcons.groupOutlined,
    SettingsSection.linkDevice => KapyIcons.linkDeviceOutlined,
    SettingsSection.about => KapyIcons.infoOutlined,
  };
}

/// The sections under their group names, in the order Settings lists them.
/// The account is not among them: it heads the list on its own.
const settingsGroups = <({String label, List<SettingsSection> sections})>[
  (
    label: 'Everyday',
    sections: [
      SettingsSection.general,
      SettingsSection.appearance,
      SettingsSection.notes,
      SettingsSection.calendars,
      SettingsSection.phoneShortcuts,
    ],
  ),
  (
    label: 'Voice and Kapy AI',
    sections: [
      SettingsSection.voice,
      SettingsSection.meetings,
      SettingsSection.kapyAi,
      SettingsSection.connectedApps,
    ],
  ),
  (
    label: 'Keyboard and privacy',
    sections: [SettingsSection.shortcuts, SettingsSection.privacy],
  ),
  (
    label: 'People and updates',
    sections: [
      SettingsSection.sharing,
      SettingsSection.linkDevice,
      SettingsSection.about,
    ],
  ),
];

/// The section a request to open [label] means on this device.
///
/// Two sections share the name Shortcuts: the keyboard page on a computer,
/// and the phone page. The phone one comes first in the list, so a plain
/// name match would send a desktop request to a section the computer does
/// not list, and the person would stay on General.
SettingsSection? settingsSectionNamed(String label) {
  final named = [
    for (final section in SettingsSection.values)
      if (section.label == label) section,
  ];
  if (named.isEmpty) return null;
  return named.where((section) => section.listedHere).firstOrNull ??
      named.first;
}

/// The name over a group when only [shown] of its sections are listed, or
/// null when one is left: a name would only repeat its row, so the gap alone
/// sets it apart. A phone lists no keyboard Shortcuts, so Privacy & data
/// stands alone.
String? settingsGroupLabel(
  ({String label, List<SettingsSection> sections}) group,
  List<SettingsSection> shown,
) => shown.length > 1 ? group.label : null;

/// A section's line icon in grey, with nothing behind it: 16 in the sidebar,
/// 18 or 20 beside a suggestion or a search result, 20 on a phone's list.
/// [extent] is the square it is centred in, so names beside it line up.
class SettingsIcon extends StatelessWidget {
  const SettingsIcon(
    this.section, {
    super.key,
    this.size = 16,
    double? extent,
    this.selected = false,
    this.dimmed = false,
  }) : extent = extent ?? size;

  final SettingsSection section;
  final double size;
  final double extent;

  /// The page on show: the icon takes the words' colour.
  final bool selected;

  /// Quieted, for a section a search found nothing in.
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return SizedBox.square(
      dimension: extent,
      child: Center(
        child: KapyIcon(
          section.settingsIcon,
          size: size,
          color: dimmed
              ? palette.textTertiary
              : selected
              ? palette.textPrimary
              : palette.textSecondary,
        ),
      ),
    );
  }
}
