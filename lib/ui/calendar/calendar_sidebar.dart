import 'package:material_ui/material_ui.dart';

import '../../calendar/calendar_agenda.dart';
import '../../calendar/calendar_region.dart';
import '../../calendar/calendar_source.dart';
import '../../core/theme.dart';
import '../notes_list.dart' show NoteListRowFace, NotesGroupHeading;
import 'calendar_memory.dart';
import 'calendar_page.dart';
import 'calendar_parts.dart';

/// The Calendar page's sidebar (V05 to V07): a small month, Connect a
/// calendar under it while none is connected, and To plan, the open tasks
/// with no time from other days, which hides when there's nothing to plan.
/// Which calendars show is chosen in Settings, Calendars.
class CalendarSidebar extends StatelessWidget {
  const CalendarSidebar({
    super.key,
    required this.memory,
    required this.source,
    required this.agenda,
    required this.actions,
    required this.now,
    required this.windowBar,
  });

  final CalendarMemory memory;
  final CalendarSource? source;
  final CalendarAgenda agenda;
  final CalendarActions actions;
  final DateTime Function() now;

  /// The list's bar: the page's name, and the way to hide the sidebar.
  final Widget windowBar;

  @override
  Widget build(BuildContext context) {
    final source = this.source;
    final today = dateOf(now());
    final toPlan = agenda.toPlan(today);
    return SafeArea(
      right: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          windowBar,
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _SmallMonth(memory: memory, today: today),
                  if (source == null)
                    _Connect(onConnect: actions.connect)
                  else
                    ListenableBuilder(
                      listenable: source,
                      builder: (context, _) => calendarConnected(source)
                          ? const SizedBox.shrink()
                          : _Connect(onConnect: actions.connect),
                    ),
                  if (toPlan.isNotEmpty)
                    DragTarget<CalendarDrag>(
                      key: const ValueKey('calendar-to-plan'),
                      onWillAcceptWithDetails: (details) =>
                          details.data is TaskDrag && actions.taskOnDay != null,
                      onAcceptWithDetails: (details) => switch (details.data) {
                        TaskDrag(:final task) => actions.taskOnDay?.call(
                          context,
                          task,
                          null,
                        ),
                        _ => null,
                      },
                      builder: (context, candidates, _) => DecoratedBox(
                        decoration: BoxDecoration(
                          color: candidates.isEmpty
                              ? null
                              : context.palette.hover.withAlpha(0x80),
                          borderRadius: BorderRadius.circular(AppRadii.control),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _heading('To plan', detail: '${toPlan.length}'),
                            for (final task in toPlan)
                              _PlanRow(
                                task: task,
                                actions: actions,
                                memory: memory,
                                today: today,
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A heading over a part of the sidebar, 16 under what is over it: a
/// [section]'s at medium, and an account's over its calendars a step quieter.
Widget _heading(
  String label, {
  String? detail,
  double above = 16,
  bool section = true,
}) => Padding(
  padding: EdgeInsets.only(top: above, bottom: AppSpace.s4),
  child: NotesGroupHeading(label: label, detail: detail, section: section),
);

/// One line of the sidebar on the notes list's row metrics, its [mark] in
/// the mark's slot, as a calendar or a day to plan.
class _Line extends StatelessWidget {
  const _Line({required this.mark, required this.label, this.trailing});

  final Widget mark;
  final String label;

  /// What ends the line, such as a To plan row's Today under the pointer.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      constraints: BoxConstraints(
        minHeight: MediaQuery.textScalerOf(
          context,
        ).scale(NoteListRowFace.rowHeight),
      ),
      padding: EdgeInsets.symmetric(horizontal: NoteListRowFace.padding),
      child: Row(
        spacing: NoteListRowFace.gap,
        children: [
          SizedBox.square(
            dimension: NoteListRowFace.markSlot,
            child: OverflowBox(
              maxWidth: double.infinity,
              maxHeight: double.infinity,
              child: mark,
            ),
          ),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: NoteListRowFace.nameStyle(palette.textPrimary),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// A task to plan: a click opens it in the pane, tinted orange while it's
/// open there; under the pointer it offers Today in one click; its menu
/// opens on a right-click or a long press; it drags onto a day or an hour.
class _PlanRow extends StatefulWidget {
  const _PlanRow({
    required this.task,
    required this.actions,
    required this.memory,
    required this.today,
  });

  final AgendaTask task;
  final CalendarActions actions;
  final CalendarMemory memory;
  final DateTime today;

  @override
  State<_PlanRow> createState() => _PlanRowState();
}

class _PlanRowState extends State<_PlanRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final memory = widget.memory;
    return ListenableBuilder(
      listenable: memory,
      builder: (context, _) =>
          _row(context, memory.pagePick == TaskPick(task.id)),
    );
  }

  Widget _row(BuildContext context, bool selected) {
    final task = widget.task;
    final actions = widget.actions;
    final memory = widget.memory;
    final palette = context.palette;
    void open() => memory.pickOnPage(TaskPick(task.id));
    final onDay = actions.taskOnDay;
    final row = CalendarTap(
      key: ValueKey('calendar-plan-${task.id}'),
      label: task.words,
      radius: AppRadii.control,
      hoverColor: palette.desk.hover,
      onTap: open,
      onMenu: switch (actions.taskMenu) {
        final menu? => (at) => menu(context, task, at, open: open),
        null => null,
      },
      child: _Line(
        mark: CalendarTick(task: task, onChanged: actions.setDone),
        label: task.words,
        trailing: _hovered && onDay != null
            ? CalendarTap(
                key: ValueKey('calendar-plan-today-${task.id}'),
                label: 'Today',
                radius: AppRadii.small,
                onTap: () => onDay(context, task, widget.today),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  child: Text(
                    'Today',
                    style: chromeStyle(
                      size: AppTypeScale.caption,
                      line: AppTypeScale.caption + 4,
                      weight: AppWeight.medium,
                      color: palette.accentText,
                    ),
                  ),
                ),
              )
            : null,
      ),
    );
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: CalendarDraggable(
        drag: TaskDrag(task),
        label: task.words,
        child: selected
            ? DecoratedBox(
                key: const ValueKey('calendar-task-selected'),
                position: DecorationPosition.foreground,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadii.control),
                  border: Border.all(color: palette.accentFill, width: 1.5),
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: palette.accentFill.withAlpha(0x2E),
                    borderRadius: BorderRadius.circular(AppRadii.control),
                  ),
                  child: row,
                ),
              )
            : row,
      ),
    );
  }
}

/// Whether any calendar is connected: an account with calendars, or the
/// device's own, switched on and with some.
bool calendarConnected(CalendarSource source) =>
    source.accounts.any((account) => source.calendarsOf(account).isNotEmpty) ||
    (source.prefs.deviceCalendarsOn && source.deviceCalendars.isNotEmpty);

/// The way to connect a calendar, under the small month while none is.
class _Connect extends StatelessWidget {
  const _Connect({required this.onConnect});

  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.s8),
      child: CalendarTap(
        key: const ValueKey('calendar-connect'),
        onTap: onConnect,
        label: 'Connect a calendar',
        radius: AppRadii.control,
        hoverColor: palette.desk.hover,
        child: _Line(
          mark: KapyIcon(
            KapyIcons.addRounded,
            size: NoteListRowFace.markSlot,
            color: palette.textSecondary,
          ),
          label: 'Connect a calendar',
        ),
      ),
    );
  }
}

/// The small month: its days, the page's week lit, today in the accent, and
/// a click on a day showing it.
class _SmallMonth extends StatefulWidget {
  const _SmallMonth({required this.memory, required this.today});

  final CalendarMemory memory;
  final DateTime today;

  @override
  State<_SmallMonth> createState() => _SmallMonthState();
}

class _SmallMonthState extends State<_SmallMonth> {
  DateTime? _month;
  DateTime? _followed;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.memory,
    builder: (context, _) {
      final palette = context.palette;
      final region = CalendarRegion.of(context);
      final day = widget.memory.day;
      if (_followed == null || !sameDay(_followed!, day)) {
        _followed = day;
        _month = DateTime(day.year, day.month);
      }
      final month = _month!;
      final (first, end) = calendarRange(CalendarView.month, month, region);
      final weeks = end.difference(first).inHours ~/ 24 ~/ 7;
      // Week lights its row; three days light only themselves.
      final threeDays =
          widget.memory.view == CalendarView.week && widget.memory.threeDays;
      final lit = switch (widget.memory.view) {
        CalendarView.month => null,
        _ when threeDays => null,
        _ => region.weekOf(day),
      };
      final (shownFrom, shownTo) = threeDays
          ? calendarRange(CalendarView.week, day, region, threeDays: true)
          : (null, null);
      bool shown(DateTime date) =>
          shownFrom != null &&
          !date.isBefore(shownFrom) &&
          date.isBefore(shownTo!);
      Widget arrow(KapyIconData icon, String tooltip, int by) => CalendarTap(
        key: ValueKey('calendar-small-month-$by'),
        onTap: () =>
            setState(() => _month = DateTime(month.year, month.month + by)),
        label: tooltip,
        radius: AppRadii.control,
        hoverColor: palette.desk.hover,
        child: SizedBox.square(
          dimension: 28,
          child: Center(
            child: KapyIcon(icon, size: 16, color: palette.textSecondary),
          ),
        ),
      );
      TextStyle small(Color color, {double weight = AppWeight.regular}) =>
          chromeStyle(
            size: 12,
            line: 16,
            weight: weight,
            color: color,
            tabular: true,
          );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '${monthName(month)} ${month.year}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: NoteListRowFace.nameStyle(
                      palette.textPrimary,
                      open: true,
                    ),
                  ),
                ),
                arrow(KapyIcons.chevronLeftRounded, 'Previous month', -1),
                arrow(KapyIcons.chevronRightRounded, 'Next month', 1),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.s4),
            // At the largest text the days stay whole and apart: no larger
            // than seven of the widest number fit side by side, 8 apart.
            child: LayoutBuilder(
              builder: (context, box) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: calendarFitted(context, box.maxWidth / 7 - 8, [
                    ('00', small(const Color(0xFF000000))),
                  ]),
                ),
                child: Builder(
                  builder: (context) {
                    final cell = 24 * calendarGrowth(context, 12);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: AppSpace.s2,
                      children: [
                        Row(
                          children: [
                            for (final weekday in region.weekdays)
                              Expanded(
                                child: Center(
                                  child: Text(
                                    'MTWTFSS'[weekday - 1],
                                    style: TextRole.label.inColor(
                                      palette.textTertiary,
                                      touch: false,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        for (var week = 0; week < weeks; week++)
                          Builder(
                            builder: (context) {
                              final start = DateTime(
                                first.year,
                                first.month,
                                first.day + 7 * week,
                              );
                              return Container(
                                decoration: BoxDecoration(
                                  color: lit != null && sameDay(lit, start)
                                      ? palette.desk.selected
                                      : null,
                                  borderRadius: BorderRadius.circular(
                                    AppRadii.control,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    for (var i = 0; i < 7; i++)
                                      Expanded(
                                        child: Builder(
                                          builder: (context) {
                                            final date = DateTime(
                                              start.year,
                                              start.month,
                                              start.day + i,
                                            );
                                            final isToday = sameDay(
                                              date,
                                              widget.today,
                                            );
                                            final inMonth =
                                                date.month == month.month;
                                            final run = shown(date);
                                            final before = shown(
                                              DateTime(
                                                date.year,
                                                date.month,
                                                date.day - 1,
                                              ),
                                            );
                                            final after = shown(
                                              DateTime(
                                                date.year,
                                                date.month,
                                                date.day + 1,
                                              ),
                                            );
                                            final round = Radius.circular(
                                              AppRadii.control,
                                            );
                                            final dayTap = CalendarTap(
                                              key: ValueKey(
                                                'calendar-small-'
                                                '${date.month}-${date.day}',
                                              ),
                                              onTap: () =>
                                                  widget.memory.showDay(date),
                                              label: longDate(date),
                                              radius: AppRadii.pill,
                                              hoverColor: palette.desk.hover,
                                              child: SizedBox(
                                                height: cell,
                                                child: Center(
                                                  child: isToday
                                                      ? Container(
                                                          width: cell,
                                                          height: cell,
                                                          alignment:
                                                              Alignment.center,
                                                          decoration:
                                                              BoxDecoration(
                                                                color: palette
                                                                    .accentFill,
                                                                shape: BoxShape
                                                                    .circle,
                                                              ),
                                                          child: Text(
                                                            '${date.day}',
                                                            style: small(
                                                              palette.onAccent,
                                                              weight: AppWeight
                                                                  .medium,
                                                            ),
                                                          ),
                                                        )
                                                      : Opacity(
                                                          opacity: inMonth
                                                              ? 1
                                                              : 0.6,
                                                          child: Text(
                                                            '${date.day}',
                                                            style: small(
                                                              inMonth
                                                                  ? palette
                                                                        .textPrimary
                                                                  : palette
                                                                        .textTertiary,
                                                            ),
                                                          ),
                                                        ),
                                                ),
                                              ),
                                            );
                                            if (!run) return dayTap;
                                            return DecoratedBox(
                                              key: ValueKey(
                                                'calendar-small-shown-'
                                                '${date.month}-${date.day}',
                                              ),
                                              decoration: BoxDecoration(
                                                color: palette.desk.selected,
                                                borderRadius:
                                                    BorderRadius.horizontal(
                                                      left: before && i > 0
                                                          ? Radius.zero
                                                          : round,
                                                      right: after && i < 6
                                                          ? Radius.zero
                                                          : round,
                                                    ),
                                              ),
                                              child: dayTap,
                                            );
                                          },
                                        ),
                                      ),
                                  ],
                                ),
                              );
                            },
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}
