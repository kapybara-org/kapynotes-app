import 'package:material_ui/material_ui.dart';

import '../../calendar/calendar_agenda.dart';
import '../../calendar/calendar_model.dart';
import '../../calendar/calendar_region.dart';
import '../../calendar/calendar_source.dart';
import '../../core/theme.dart';
import '../../sync/device_name.dart';
import 'calendar_memory.dart';
import 'calendar_page.dart';
import 'calendar_parts.dart';
import 'calendar_when.dart';

/// The Calendar page's sidebar (V05 to V07): a small month, the calendars to
/// show grouped by account, or Connect a calendar while none is, and To
/// plan, the open tasks with no time from other days, which hides when
/// there's nothing to plan.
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
    final palette = context.palette;
    final source = this.source;
    final today = dateOf(now());
    final toPlan = agenda.toPlan(today);
    Widget rule() => Container(
      height: AppHairline.of(context),
      margin: const EdgeInsets.symmetric(vertical: 16),
      color: palette.separator,
    );
    return SafeArea(
      right: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          windowBar,
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _SmallMonth(memory: memory, today: today),
                  rule(),
                  if (source == null)
                    _Calendars(source: null, onConnect: actions.connect)
                  else
                    ListenableBuilder(
                      listenable: source,
                      builder: (context, _) => _Calendars(
                        source: source,
                        onConnect: actions.connect,
                      ),
                    ),
                  if (toPlan.isNotEmpty) ...[
                    rule(),
                    CalendarHeading(title: 'To plan', count: toPlan.length),
                    CalendarCard(
                      children: [
                        for (final (index, task) in toPlan.indexed) ...[
                          if (index > 0)
                            Container(
                              height: AppHairline.of(context),
                              margin: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              color: palette.pageBorder,
                            ),
                          _PlanRow(task: task, actions: actions),
                        ],
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlanRow extends StatelessWidget {
  const _PlanRow({required this.task, required this.actions});

  final AgendaTask task;
  final CalendarActions actions;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return CalendarDraggable(
      drag: TaskDrag(task),
      label: task.words,
      child: Builder(
        builder: (row) => CalendarTap(
          key: ValueKey('calendar-plan-${task.id}'),
          label: task.words,
          radius: 0,
          onTap: () {
            final box = row.findRenderObject() as RenderBox?;
            actions.when(
              row,
              WhenForTask(task),
              anchor: box == null || !box.hasSize
                  ? null
                  : box.localToGlobal(Offset.zero) & box.size,
            );
          },
          child: Container(
            height: 36,
            padding: const EdgeInsets.only(left: 10, right: 12),
            child: Row(
              spacing: 8,
              children: [
                CalendarTick(task: task, onChanged: actions.setDone),
                Expanded(
                  child: Text(
                    task.words,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: taskWordsStyle(palette, done: false),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The calendars to show, under the accounts they're in, or the way to
/// connect one while none is.
class _Calendars extends StatelessWidget {
  const _Calendars({required this.source, required this.onConnect});

  final CalendarSource? source;
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final source = this.source;
    final groups = <(String, List<CalendarInfo>)>[
      if (source != null) ...[
        for (final account in source.accounts)
          if (source.calendarsOf(account).isNotEmpty)
            (
              source.accounts.where((a) => a.kind == account.kind).length > 1
                  ? account.label
                  : account.kind.label,
              source.calendarsOf(account),
            ),
        if (source.prefs.deviceCalendarsOn && source.deviceCalendars.isNotEmpty)
          (onThisDevice, source.deviceCalendars),
      ],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const CalendarHeading(title: 'Calendars'),
        if (groups.isEmpty)
          CalendarTap(
            key: const ValueKey('calendar-connect'),
            onTap: onConnect,
            label: 'Connect a calendar',
            radius: AppRadii.control,
            child: SizedBox(
              height: 28,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  spacing: 10,
                  children: [
                    KapyIcon(
                      KapyIcons.addRounded,
                      size: 14,
                      color: palette.textTertiary,
                    ),
                    Text(
                      'Connect a calendar',
                      style: chromeStyle(
                        size: 13,
                        line: 17,
                        weight: AppWeight.regular,
                        color: palette.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        for (final (name, calendars) in groups) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 4, 4, 2),
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: chromeStyle(
                size: 12,
                line: 16,
                weight: AppWeight.regular,
                color: palette.textTertiary,
              ),
            ),
          ),
          for (final calendar in calendars)
            _CalendarRow(source: source!, calendar: calendar),
        ],
      ],
    );
  }
}

class _CalendarRow extends StatelessWidget {
  const _CalendarRow({required this.source, required this.calendar});

  final CalendarSource source;
  final CalendarInfo calendar;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final shown = source.prefs.isShown(calendar);
    final color = source.prefs.colorOf(calendar) ?? palette.textTertiary;
    return Semantics(
      checked: shown,
      child: CalendarTap(
        key: ValueKey('calendar-show-${calendar.id}'),
        onTap: () => source.setShown(calendar, !shown),
        label: calendar.name,
        radius: AppRadii.control,
        child: SizedBox(
          height: 28,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              spacing: 10,
              children: [
                Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    color: shown ? color : null,
                    border: shown
                        ? null
                        : Border.all(color: palette.checkboxBorder, width: 1.3),
                    borderRadius: BorderRadius.circular(AppRadii.small),
                  ),
                  child: shown
                      ? const KapyIcon(
                          KapyIcons.checkRounded,
                          size: 10,
                          color: Color(0xFFFFFFFF),
                        )
                      : null,
                ),
                Expanded(
                  child: Text(
                    calendar.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: chromeStyle(
                      size: 13,
                      line: 17,
                      weight: AppWeight.regular,
                      color: palette.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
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
      final lit = switch (widget.memory.view) {
        CalendarView.month => null,
        _ => region.weekOf(day),
      };
      Widget arrow(KapyIconData icon, String tooltip, int by) => CalendarTap(
        key: ValueKey('calendar-small-month-$by'),
        onTap: () =>
            setState(() => _month = DateTime(month.year, month.month + by)),
        label: tooltip,
        radius: AppRadii.control,
        child: SizedBox(
          width: 22,
          height: 22,
          child: Center(
            child: KapyIcon(icon, size: 13, color: palette.textTertiary),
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
        spacing: 2,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 0, 4),
            child: Row(
              spacing: 6,
              children: [
                Text(
                  monthName(month),
                  style: chromeStyle(
                    size: 13,
                    line: 17,
                    weight: AppWeight.semibold,
                    color: palette.textPrimary,
                  ),
                ),
                Text(
                  '${month.year}',
                  style: chromeStyle(
                    size: 13,
                    line: 17,
                    weight: AppWeight.regular,
                    color: palette.textTertiary,
                  ),
                ),
                const Spacer(),
                arrow(KapyIcons.chevronLeftRounded, 'Previous month', -1),
                arrow(KapyIcons.chevronRightRounded, 'Next month', 1),
              ],
            ),
          ),
          Row(
            children: [
              for (final weekday in region.weekdays)
                Expanded(
                  child: Center(
                    child: Text(
                      'MTWTFSS'[weekday - 1],
                      style: chromeStyle(
                        size: 11,
                        line: 14,
                        weight: AppWeight.regular,
                        color: palette.textTertiary,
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
                        ? palette.selectedBackground
                        : null,
                    borderRadius: BorderRadius.circular(AppRadii.group),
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
                              final isToday = sameDay(date, widget.today);
                              final inMonth = date.month == month.month;
                              return CalendarTap(
                                key: ValueKey(
                                  'calendar-small-${date.month}-${date.day}',
                                ),
                                onTap: () => widget.memory.showDay(date),
                                label: longDate(date),
                                radius: AppRadii.group,
                                child: SizedBox(
                                  height: 28,
                                  child: Center(
                                    child: isToday
                                        ? Container(
                                            width: 24,
                                            height: 24,
                                            alignment: Alignment.center,
                                            decoration: BoxDecoration(
                                              color: palette.accentFill,
                                              shape: BoxShape.circle,
                                            ),
                                            child: Text(
                                              '${date.day}',
                                              style: small(
                                                palette.onAccent,
                                                weight: AppWeight.semibold,
                                              ),
                                            ),
                                          )
                                        : Opacity(
                                            opacity: inMonth ? 1 : 0.5,
                                            child: Text(
                                              '${date.day}',
                                              style: small(
                                                inMonth
                                                    ? palette.textPrimary
                                                    : palette.textTertiary,
                                              ),
                                            ),
                                          ),
                                  ),
                                ),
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
  );
}
