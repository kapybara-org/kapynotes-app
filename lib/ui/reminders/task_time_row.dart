import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import '../../core/region_time.dart';
import '../../core/theme.dart';
import '../../data/task_index.dart';
import 'reminder_notices.dart';
import 'reminder_time.dart';
import '../calendar/add_to_calendar.dart' show addToCalendarWords;

/// A task's When row in its sheet or panel: "When", then "Today at 15:00"
/// with a ✕ that takes the time away, or "Add a time" and a ›. A bell leads
/// a time that reminds, crossed out while this device can't ([off]).
/// Tapping the row opens When. Without [onTap] the row only reads, as in a
/// note shared to view only. Under a time, Add to calendar and Show in
/// Calendar may follow.
class TaskTimeRow extends StatelessWidget {
  const TaskTimeRow({
    super.key,
    required this.time,
    required this.today,
    this.onTap,
    this.onClear,
    this.off = false,
    this.phone,
    this.onShowInCalendar,
    this.onAddToCalendar,
    this.repeats = false,
  });

  final TaskTime? time;

  /// The day it is, for "Today" and "Tomorrow".
  final DateTime today;
  final VoidCallback? onTap;
  final VoidCallback? onClear;

  /// Whether this device can't show reminders now.
  final bool off;

  /// Lays out for a finger rather than a pointer. Defaults to the platform.
  final bool? phone;

  /// Opens the time's day in Calendar from "Show in Calendar ›" (V08): at
  /// the row's end when the whole time still fits beside it, else under it.
  final VoidCallback? onShowInCalendar;

  /// Add to calendar, before Show in Calendar on a line under the row, with
  /// the link's own context for the choice to open under.
  final ValueChanged<BuildContext>? onAddToCalendar;

  /// Whether the task repeats, so Add to calendar adds only this date.
  final bool repeats;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<RegionTime>(
    valueListenable: RegionTime.current,
    builder: (context, _, _) => _row(context),
  );

  Widget _row(BuildContext context) {
    final palette = context.palette;
    final phone = this.phone ?? !AppPlatform.hasPointer;
    final time = this.time;
    TextStyle words(Color color, {bool tabular = false}) => chromeStyle(
      size: phone ? 15 : 13,
      line: phone ? 20 : 18,
      weight: AppWeight.regular,
      color: color,
      tabular: tabular,
    );
    final circle = phone ? 28.0 : 20.0;
    final clear = Tooltip(
      message: 'Remove',
      child: Semantics(
        button: true,
        label: 'Remove',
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
    Widget bar(Widget? trailing) => Semantics(
      button: onTap != null,
      child: InkWell(
        key: const ValueKey('task-time-row'),
        onTap: onTap,
        child: Container(
          height: phone ? 52 : 40,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: palette.pageBorder,
                width: AppHairline.of(context),
              ),
            ),
          ),
          child: Row(
            children: [
              KapyIcon(
                KapyIcons.calendarOutlined,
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
                    if (time == null)
                      Flexible(
                        child: Text(
                          'Add a time',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: words(palette.textTertiary),
                        ),
                      )
                    else ...[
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
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: words(palette.textPrimary, tabular: true),
                        ),
                      ),
                      if (onClear != null) ...[
                        SizedBox(width: phone ? 0 : 2),
                        Transform.translate(
                          offset: Offset(phone ? 8 : 2, 0),
                          child: clear,
                        ),
                      ],
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 12), trailing],
              if (onTap != null && (time == null || onClear == null)) ...[
                SizedBox(width: phone ? 6 : 4),
                KapyIcon(
                  KapyIcons.chevronRightRounded,
                  size: phone ? 16 : 13,
                  color: palette.textTertiary,
                ),
              ],
            ],
          ),
        ),
      ),
    );
    final show = onShowInCalendar;
    final add = onAddToCalendar;
    if (time == null || (show == null && add == null)) return bar(null);
    final linkStyle = chromeStyle(
      size: phone ? 15 : 12,
      line: phone ? 20 : 16,
      weight: AppWeight.regular,
      color: palette.textSecondary,
    );
    Widget textLink(Key key, String words, VoidCallback onPressed) =>
        TextButton(
          key: key,
          onPressed: onPressed,
          style: TextButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            minimumSize: Size(0, phone ? 44 : 28),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: Text(words, style: linkStyle),
        );
    final adding = add == null
        ? null
        : Builder(
            builder: (link) => textLink(
              const ValueKey('task-add-to-calendar'),
              addToCalendarWords(repeats: repeats),
              () => add(link),
            ),
          );
    if (show == null || adding != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          bar(null),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: phone ? 12 : 8,
            children: [
              ?adding,
              if (show != null)
                textLink(
                  const ValueKey('task-show-in-calendar'),
                  'Show in Calendar ›',
                  show,
                ),
            ],
          ),
        ],
      );
    }
    final link = textLink(
      const ValueKey('task-show-in-calendar'),
      'Show in Calendar ›',
      show,
    );
    return LayoutBuilder(
      builder: (context, box) {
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
