import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import '../../core/region_time.dart';
import '../../core/theme.dart';
import '../../data/task_index.dart';
import 'reminder_notices.dart';
import 'reminder_time.dart';

/// A task's Time row in its details (P6, D3): "Time", then the bell and
/// "Today at 15:00" with a ✕ that takes the time away, or "Add a time".
/// Tapping the row opens the picker titled "Time".
class TaskTimeRow extends StatelessWidget {
  const TaskTimeRow({
    super.key,
    required this.time,
    required this.today,
    required this.onTap,
    required this.onClear,
    this.phone,
  });

  final TaskTime? time;

  /// The day it is, for "Today" and "Tomorrow".
  final DateTime today;
  final VoidCallback onTap;
  final VoidCallback onClear;

  /// Lays out for a finger rather than a pointer. Defaults to the platform.
  final bool? phone;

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
    return Semantics(
      button: true,
      child: InkWell(
        key: const ValueKey('task-time-row'),
        onTap: onTap,
        child: Container(
          height: phone ? 48 : 40,
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: palette.pageBorder,
                width: AppHairline.of(context),
              ),
            ),
          ),
          child: Row(
            children: [
              Text('Time', style: words(palette.textSecondary)),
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
                      KapyIcon(
                        ReminderIcons.bell,
                        size: phone ? 16 : 13,
                        color: palette.accent,
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          reminderWhen(time.day, time.minute, today: today),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: words(palette.textPrimary, tabular: true),
                        ),
                      ),
                      SizedBox(width: phone ? 0 : 2),
                      Transform.translate(
                        offset: Offset(phone ? 8 : 2, 0),
                        child: clear,
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
