import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../sync/device_name.dart' show thisPhoneWord;

/// Hugeicons' bell, plain and crossed out: a reminder, and one this device
/// can't show.
class ReminderIcons {
  const ReminderIcons._();

  static const bell = KapyIconData(
    0xE1A0,
    HugeIcons.strokeRoundedNotification01,
  );
  static const bellOff = KapyIconData(
    0xE1A1,
    HugeIcons.strokeRoundedNotificationOff01,
  );

  /// The boards' plain calendar, with no dates drawn in it.
  static const calendar = KapyIconData(
    0xE1A2,
    HugeIcons.strokeRoundedCalendar04,
  );

  /// A task that repeats: the two-arrow loop, never Not finished's single
  /// hook.
  static const repeat = KapyIconData(0xE1A3, HugeIcons.strokeRoundedRepeat);
}

/// The device a line speaks of: "this phone" (an iPhone too), "this
/// tablet", "this iPad", "this Mac", "this PC" or, on Linux, "this
/// computer".
enum ReminderDevice {
  phone,
  mac,
  pc,
  linux;

  String get words => switch (this) {
    phone => 'this $thisPhoneWord',
    mac => 'this Mac',
    pc => 'this PC',
    linux => 'this computer',
  };
}

/// The quiet box a picker holds above its button when this device can't
/// keep a reminder as asked: an icon, a sentence and, where something can
/// be done about it, one link.
class ReminderNotice extends StatelessWidget {
  const ReminderNotice({
    super.key,
    required this.icon,
    required this.text,
    this.action,
    this.onAction,
  });

  final KapyIconData icon;
  final String text;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    TextStyle words(Color color, double weight) =>
        chromeStyle(size: 14, line: 20, weight: weight, color: color);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: palette.controlBackground,
        borderRadius: BorderRadius.circular(AppRadii.control),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: KapyIcon(icon, size: 18, color: palette.textSecondary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  style: words(palette.textSecondary, AppWeight.regular),
                ),
                if (action case final action?) ...[
                  const SizedBox(height: 2),
                  Semantics(
                    link: true,
                    child: TextButton(
                      onPressed: onAction,
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(0, 20),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.standard,
                        alignment: Alignment.centerLeft,
                        overlayColor: Colors.transparent,
                        foregroundColor: palette.accentText,
                      ),
                      child: Text(
                        action,
                        style: words(palette.accentText, AppWeight.medium),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// P10 and D5: this device won't show the reminder, which still saves and
/// syncs. Until the app has asked ([hasAsked] false), the line asks for the
/// OK and its link shows the system's question, the only way that question
/// appears. After a no, it says notifications are off and its link opens the
/// system's settings. Linux has no question: its line says what is true
/// there, that the app has to be running, in the same words as its
/// crossed-out bell, and its link opens Settings at Keep running. Without
/// [onOpenSettings] the line has no link.
class CantRemindLine extends StatelessWidget {
  const CantRemindLine({
    super.key,
    required this.device,
    required this.hasAsked,
    required this.syncOn,
    required this.onAskPermission,
    required this.onOpenSettings,
    this.question = false,
  });

  final ReminderDevice device;
  final bool hasAsked;

  /// Whether it speaks of the day's question rather than a reminder: what
  /// this device can't do is ask.
  final bool question;

  /// Whether another device can still remind: "Your other devices still
  /// will." shows only then, its last two words held together so "will."
  /// never ends the box alone.
  final bool syncOn;
  final VoidCallback onAskPermission;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final others = syncOn ? ' Your other devices still\u00A0will.' : '';
    if (!hasAsked && device != ReminderDevice.linux) {
      return ReminderNotice(
        icon: ReminderIcons.bell,
        text: question
            ? 'Kapy Notes needs your OK to ask on ${device.words}.'
            : 'Kapy Notes needs your OK to show reminders on ${device.words}.',
        action: 'Allow notifications',
        onAction: onAskPermission,
      );
    }
    final text = switch (device) {
      ReminderDevice.phone when question =>
        'Notifications are off for Kapy Notes, so ${device.words} can’t ask.',
      ReminderDevice.linux when question =>
        'Kapy Notes needs to be running on this computer to ask.',
      _ when question =>
        'Notifications are off for Kapy Notes on ${device.words}, so it '
            'can’t ask.',
      ReminderDevice.phone =>
        'Notifications are off for Kapy Notes, so ${device.words} won’t '
            'show the reminder.$others',
      ReminderDevice.linux =>
        'Kapy Notes needs to be running on this computer to remind you.$others',
      _ =>
        'Notifications are off for Kapy Notes on ${device.words}, so it '
            'won’t show this reminder.$others',
    };
    return ReminderNotice(
      icon: ReminderIcons.bellOff,
      text: text,
      action: onOpenSettings == null
          ? null
          : switch (device) {
              ReminderDevice.phone => 'Turn on in Settings',
              ReminderDevice.mac => 'Open System Settings',
              ReminderDevice.pc => 'Open Windows Settings',
              ReminderDevice.linux => 'Keep running…',
            },
      onAction: onOpenSettings,
    );
  }
}

/// P9: Android without alarm access may run a reminder late. Its link opens
/// Android's Alarms and reminders page for the app. With [question], said of
/// the day's question.
class MayComeLateLine extends StatelessWidget {
  const MayComeLateLine({
    super.key,
    required this.onAllow,
    this.question = false,
  });

  final VoidCallback onAllow;
  final bool question;

  @override
  Widget build(BuildContext context) => ReminderNotice(
    icon: ReminderIcons.bell,
    text: question
        ? 'Kapy Notes may ask late on this $thisPhoneWord.'
        : 'Reminders may come late on this $thisPhoneWord.',
    action: question ? 'Allow asking on time' : 'Allow on-time reminders',
    onAction: onAllow,
  );
}

/// A time in a note's info line or a task's Details, which opens When. One
/// that reminds is a bell and its time: on a phone the two in the accent
/// (P2); on a desktop a tinted chip with an accent bell and the time in the
/// text's ink (D2, F07). While this device can't show reminders ([off]), the
/// bell is crossed out and grey, and hovering or a long press says why (D5).
/// A time without a reminder ([alert] false) is the time alone: plain on a
/// phone, a grey chip on a desktop.
class ReminderMark extends StatelessWidget {
  const ReminderMark({
    super.key,
    required this.time,
    required this.onTap,
    this.alert = true,
    this.off = false,
    this.device = ReminderDevice.phone,
    this.phone,
  });

  /// The time as a list shows it: "10:00", or "Fri 10:00" on another day.
  final String time;
  final VoidCallback onTap;

  /// Whether the time reminds.
  final bool alert;
  final bool off;

  /// Which device [off] speaks of.
  final ReminderDevice device;

  /// Lays out for a finger rather than a pointer. Defaults to the platform.
  final bool? phone;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = this.phone ?? !AppPlatform.hasPointer;
    final scheme = Theme.of(context).colorScheme;
    final off = alert && this.off;
    final bell = off ? palette.textTertiary : palette.accent;
    final ink = off
        ? palette.textTertiary
        : !alert
        ? (phone ? palette.textSecondary : palette.textPrimary)
        : phone
        ? palette.accentText
        : palette.textPrimary;
    final icon = off ? ReminderIcons.bellOff : ReminderIcons.bell;
    final words = Text(
      time,
      style: chromeStyle(
        size: phone ? 13 : 10.5,
        line: phone ? 16 : 12,
        weight: AppWeight.regular,
        color: ink,
        tabular: true,
      ),
    );
    final Widget mark = phone
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (alert) ...[
                KapyIcon(icon, size: 14, color: bell),
                const SizedBox(width: 5),
              ],
              words,
            ],
          )
        : Container(
            height: 17.5,
            padding: EdgeInsets.only(left: alert ? 6 : 7, right: 7),
            decoration: BoxDecoration(
              color: off || !alert
                  ? palette.controlBackground
                  : scheme.primaryContainer,
              borderRadius: BorderRadius.circular(AppRadii.pill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (alert) ...[
                  KapyIcon(icon, size: 11, color: bell),
                  const SizedBox(width: 4),
                ],
                words,
              ],
            ),
          );
    final tappable = Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: MouseRegion(cursor: SystemMouseCursors.click, child: mark),
      ),
    );
    if (!off) return tappable;
    return Tooltip(
      message: device == ReminderDevice.linux
          ? 'Kapy Notes needs to be running to remind you.'
          : 'Notifications are off on ${device.words}.',
      child: tappable,
    );
  }
}
