import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import '../../core/region_time.dart';
import '../../core/theme.dart';
import '../../data/task_index.dart';
import 'reminder_notices.dart';
import 'reminder_time.dart';

/// A task's When row in its sheet or panel: "When", then "Today at 15:00"
/// with a ✕ that takes the time away and keeps the day (Remove time); a
/// task on a day without an hour reads its day and "Add a time", its ✕
/// taking the day too (Remove from calendar), the day kept whole: beside
/// When where the day and the chip fit, else on their own line under it,
/// and the chip below the day only where even that line is too narrow.
/// One with no day offers Today, Tomorrow and Pick a day… where [onPlan]
/// is given, else "Add a time": in one row beside When where the three
/// fit there, else in one row of their own under it (KAP-1051). A bell
/// leads a time that reminds,
/// crossed out while this device can't ([off]). Tapping the row opens
/// When. Without [onTap] the row only
/// reads, as in a note shared to view only. Under a time, Show in Calendar
/// may follow.
class TaskTimeRow extends StatelessWidget {
  const TaskTimeRow({
    super.key,
    required this.time,
    required this.today,
    this.day,
    this.onTap,
    this.onClear,
    this.onPlan,
    this.off = false,
    this.phone,
    this.onShowInCalendar,
  });

  final TaskTime? time;

  /// The day a task without an hour sits on.
  final DateTime? day;

  /// The day it is, for "Today" and "Tomorrow".
  final DateTime today;
  final VoidCallback? onTap;

  /// The ✕: Remove time for a time, Remove from calendar for a day.
  final VoidCallback? onClear;

  /// Puts a task with no day on one: today, tomorrow, or null to pick one.
  final ValueChanged<DateTime?>? onPlan;

  /// Whether this device can't show reminders now.
  final bool off;

  /// Lays out for a finger rather than a pointer. Defaults to the platform.
  final bool? phone;

  /// Opens the time's day in Calendar from "Show in Calendar ›" (V08): at
  /// the row's end when the whole time still fits beside it, else under it.
  final VoidCallback? onShowInCalendar;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<RegionTime>(
    valueListenable: RegionTime.current,
    builder: (context, _, _) => _row(context),
  );

  Widget _row(BuildContext context) {
    final palette = context.palette;
    final phone = this.phone ?? !AppPlatform.hasPointer;
    final time = this.time;
    final day = time == null ? this.day : null;
    TextStyle words(Color color, {bool tabular = false, double? weight}) =>
        TextRole.body.inColor(color, tabular: tabular, weight: weight);
    final circle = phone ? 28.0 : 20.0;
    final clearLabel = time != null ? 'Remove time' : 'Remove from calendar';
    final clear = Tooltip(
      message: clearLabel,
      child: Semantics(
        button: true,
        label: clearLabel,
        child: GestureDetector(
          key: const ValueKey('task-time-clear'),
          behavior: HitTestBehavior.opaque,
          onTap: onClear,
          child: SizedBox.square(
            dimension: phone ? 44 : 24,
            child: Center(
              child: Container(
                width: circle,
                height: circle,
                decoration: BoxDecoration(
                  color: palette.controlBackground,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: KapyIcon(
                  KapyIcons.closeRounded,
                  size: phone ? 14 : 11,
                  color: palette.textSecondary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    Widget chip(
      Key key,
      String label,
      VoidCallback onPressed, {
      KapyIconData? icon,
    }) => Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onPressed,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: phone ? 44 : 28),
          child: Center(
            widthFactor: 1,
            child: Container(
              constraints: BoxConstraints(minHeight: phone ? 32 : 24),
              padding: EdgeInsets.symmetric(horizontal: phone ? 12 : 9),
              decoration: BoxDecoration(
                color: palette.controlBackground,
                borderRadius: BorderRadius.circular(AppRadii.pill),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  if (icon != null)
                    KapyIcon(
                      icon,
                      size: phone ? 14 : 12,
                      color: palette.textSecondary,
                    ),
                  Text(
                    label,
                    style: TextRole.secondary.inColor(
                      palette.textPrimary,
                      weight: AppWeight.medium,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final plan = onPlan;
    final tomorrow = DateTime(today.year, today.month, today.day + 1);
    final List<Widget> value = switch ((time, day)) {
      (final time?, _) => [
        if (time.alert) ...[
          KapyIcon(
            off ? ReminderIcons.bellOff : ReminderIcons.bell,
            size: phone ? 16 : 13,
            color: off ? palette.textTertiary : palette.accent,
          ),
          const SizedBox(width: 6),
        ],
        Flexible(
          child: Text(
            reminderWhen(time.day, time.minute, today: today),
            textAlign: TextAlign.end,
            style: words(palette.textPrimary, tabular: true),
          ),
        ),
      ],
      (null, final day?) => [
        Text(
          reminderDay(day, today: today),
          key: const ValueKey('task-time-day'),
          maxLines: 1,
          softWrap: false,
          textAlign: TextAlign.end,
          style: words(palette.textPrimary, tabular: true),
        ),
        if (onTap case final open?) ...[
          const SizedBox(width: 8),
          chip(
            const ValueKey('task-time-add'),
            'Add a time',
            open,
            icon: CalendarRowIcons.clock,
          ),
        ],
      ],
      (null, null) when plan != null => const [],
      (null, null) => [
        Flexible(
          child: Text(
            'Add a time',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: words(palette.textTertiary),
          ),
        ),
      ],
    };
    final placed = time != null || day != null;
    final lead = phone ? 32.0 : 26.0;
    Widget bar(Widget? trailing, {Widget? below, bool keepValue = true}) {
      final minHeight = BoxConstraints(minHeight: phone ? 52 : 40);
      final row = Row(
        children: [
          KapyIcon(
            CalendarRowIcons.clock,
            size: phone ? 20 : 16,
            color: palette.textSecondary,
          ),
          SizedBox(width: phone ? 12 : 10),
          Text('When', style: words(palette.textSecondary)),
          const SizedBox(width: 12),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (keepValue) ...value,
                if (keepValue && placed && onClear != null) ...[
                  SizedBox(width: phone ? 0 : 2),
                  Transform.translate(
                    offset: Offset(phone ? 8 : 2, 0),
                    child: clear,
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            if (value.isNotEmpty) const SizedBox(width: 12),
            trailing,
          ],
          if (onTap != null && !placed && plan == null) ...[
            SizedBox(width: phone ? 6 : 4),
            KapyIcon(
              KapyIcons.chevronRightRounded,
              size: phone ? 16 : 13,
              color: palette.textTertiary,
            ),
          ],
        ],
      );

      return Semantics(
        button: onTap != null,
        child: InkWell(
          key: const ValueKey('task-time-row'),
          onTap: onTap,
          child: Container(
            constraints: minHeight,
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: palette.pageBorder,
                  width: AppHairline.of(context),
                ),
              ),
            ),
            child: below == null
                ? row
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ConstrainedBox(constraints: minHeight, child: row),
                      Padding(
                        padding: EdgeInsets.only(
                          left: lead,
                          bottom: phone ? 12 : 10,
                        ),
                        child: below,
                      ),
                    ],
                  ),
          ),
        ),
      );
    }

    final scaler = MediaQuery.textScalerOf(context);
    double width(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width.ceilToDouble();
    }

    if (time == null && day == null && plan != null) {
      final chips = [
        ('task-plan-today', 'Today', today),
        ('task-plan-tomorrow', 'Tomorrow', tomorrow),
        ('task-plan-pick', 'Pick a day…', null),
      ];
      final chipStyle = TextRole.secondary.inColor(
        palette.textPrimary,
        weight: AppWeight.medium,
      );
      final needs = chips.fold(
        6.0 * (chips.length - 1),
        (sum, each) => sum + 2 * (phone ? 12 : 9) + width(each.$2, chipStyle),
      );
      final beside =
          lead + width('When', words(palette.textSecondary)) + 12 + needs;
      Widget all({required bool wrap}) {
        final children = [
          for (final (key, label, day) in chips)
            chip(ValueKey(key), label, () => plan(day)),
        ];
        return wrap
            ? Wrap(spacing: 6, runSpacing: 6, children: children)
            : Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: children,
              );
      }

      return LayoutBuilder(
        builder: (context, box) => beside <= box.maxWidth
            ? bar(all(wrap: false))
            : bar(null, below: all(wrap: needs > box.maxWidth - lead)),
      );
    }
    if (time == null && day != null) {
      final dayLabel = reminderDay(day, today: today);
      final dayStyle = words(palette.textPrimary, tabular: true);
      final chipStyle = TextRole.secondary.inColor(
        palette.textPrimary,
        weight: AppWeight.medium,
      );
      final hasChip = onTap != null;
      final chipWidth = hasChip
          ? 2 * (phone ? 12.0 : 9.0) +
                (phone ? 14.0 : 12.0) +
                4 +
                width('Add a time', chipStyle)
          : 0.0;
      final clearWidth = onClear == null
          ? 0.0
          : (phone ? 44.0 : 24.0) + (phone ? 0.0 : 2.0);
      final dayWidth = width(dayLabel, dayStyle);
      final group = dayWidth + (hasChip ? 8 + chipWidth : 0) + clearWidth;
      final beside =
          lead + width('When', words(palette.textSecondary)) + 12 + group;
      return LayoutBuilder(
        builder: (context, box) {
          if (beside <= box.maxWidth) return bar(null);
          final under = box.maxWidth - lead;
          final wrapChip = hasChip && group > under;
          final open = onTap;
          final add = open == null
              ? null
              : chip(
                  const ValueKey('task-time-add'),
                  'Add a time',
                  open,
                  icon: CalendarRowIcons.clock,
                );
          final dayText = Text(
            dayLabel,
            key: const ValueKey('task-time-day'),
            maxLines: 1,
            softWrap: false,
            style: dayStyle,
          );
          final tail = onClear == null
              ? null
              : Padding(
                  padding: EdgeInsets.only(left: phone ? 0 : 2),
                  child: clear,
                );
          final dayLine = Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              dayText,
              if (!wrapChip && add != null) ...[const SizedBox(width: 8), add],
              ?tail,
            ],
          );
          return bar(
            null,
            keepValue: false,
            below: !wrapChip || add == null
                ? dayLine
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [dayLine, const SizedBox(height: 6), add],
                  ),
          );
        },
      );
    }
    final show = onShowInCalendar;
    if (time == null || show == null) return bar(null);
    final linkStyle = TextRole.secondary.inColor(palette.textSecondary);
    final link = TextButton(
      key: const ValueKey('task-show-in-calendar'),
      onPressed: show,
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        minimumSize: Size(0, phone ? 44 : 28),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text('Show in Calendar ›', style: linkStyle),
    );
    return LayoutBuilder(
      builder: (context, box) {
        final needs =
            (phone ? 32 : 26) +
            width('When', words(palette.textSecondary)) +
            12 +
            (time.alert ? (phone ? 16 : 13) + 6 : 0) +
            width(
              reminderWhen(time.day, time.minute, today: today),
              words(palette.textPrimary, tabular: true),
            ) +
            (onClear == null ? 0 : (phone ? 52 : 28)) +
            12 +
            width('Show in Calendar ›', linkStyle) +
            8;
        if (needs <= box.maxWidth) return bar(link);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            bar(null),
            Align(alignment: Alignment.centerRight, child: link),
          ],
        );
      },
    );
  }
}

/// The When row's clock, the one the Calendar's rows use.
class CalendarRowIcons {
  const CalendarRowIcons._();

  static const clock = KapyIcons.scheduleRounded;
}
