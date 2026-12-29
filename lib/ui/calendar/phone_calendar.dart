import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../calendar/calendar_agenda.dart';
import '../../calendar/calendar_model.dart';
import '../../calendar/calendar_region.dart';
import '../../calendar/calendar_source.dart';
import '../../core/haptics.dart';
import '../../core/theme.dart';
import '../compact_icon_button.dart';
import '../notes_list.dart' show listCardEdge;
import '../page_turn.dart' show SidewaysDragOwner;
import '../sheet_grabber.dart';
import '../sidebar.dart' show FadingFoot, PhoneListTitle;
import '../touch_sheet.dart';
import 'calendar_day.dart';
import 'calendar_details.dart';
import 'calendar_memory.dart';
import 'calendar_parts.dart';
import 'calendar_when.dart';

/// The phone's Calendar tab (P01, P02, P05): "Calendar" with the month and
/// the account, a week strip, and the day as one list. The month opens from
/// its name, over the day, turns to the months either side by a swipe or
/// its arrows without picking a day, and closes once a day is picked, the
/// strip then showing that day's week. A meeting or a task opens its Details as a
/// sheet, and To plan's row a sheet of the tasks still to plan, each opening
/// When.
///
/// On screen, and only while the app is in front, the calendars are open:
/// read, and read again every few minutes and whenever the phone's own say
/// they changed.
class PhoneCalendar extends StatefulWidget {
  const PhoneCalendar({
    super.key,
    required this.memory,
    required this.source,
    required this.agenda,
    required this.actions,
    required this.now,
    this.account,
    this.onMenu,
    this.menuDot = false,
  });

  /// Which day is shown, kept by the window.
  final CalendarMemory memory;
  final CalendarSource? source;
  final CalendarAgenda agenda;
  final CalendarActions actions;
  final DateTime Function() now;

  /// The account's avatar, which opens Settings, at the title's end.
  final Widget? account;

  /// ☰ before the title, which opens the notebooks sidebar, with Shared's
  /// dot on it; null for none.
  final VoidCallback? onMenu;
  final bool menuDot;

  @override
  State<PhoneCalendar> createState() => _PhoneCalendarState();
}

class _PhoneCalendarState extends State<PhoneCalendar> {
  bool _monthOpen = false;
  bool _introShown = false;

  /// The 1st of the month on screen while the month is open, which turning
  /// it moves without picking a day.
  DateTime? _monthShown;

  @override
  void dispose() {
    // Once the frame that takes it down is over: the setting tells the
    // calendars, and what listens to them can't rebuild mid-teardown.
    final prefs = _introShown ? widget.source?.prefs : null;
    if (prefs != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => prefs.panelIntroSeen = true,
      );
    }
    super.dispose();
  }

  void _pick(DateTime day) {
    setState(() {
      _monthOpen = false;
      _monthShown = null;
    });
    widget.memory.showDay(day);
  }

  void _toggleMonth() {
    final day = widget.memory.day;
    setState(() {
      _monthOpen = !_monthOpen;
      _monthShown = _monthOpen ? DateTime(day.year, day.month) : null;
    });
  }

  /// The month open on screen: the one turned to, else the shown day's.
  DateTime get _month {
    final day = widget.memory.day;
    return _monthShown ?? DateTime(day.year, day.month);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.memory, ?widget.source]),
    builder: (context, _) => CalendarNow(
      now: widget.now,
      showsToday: (now) {
        final (from, to) = _shown(CalendarRegion.of(context));
        final today = dateOf(now);
        return !today.isBefore(from) && today.isBefore(to);
      },
      builder: _page,
    ),
  );

  /// The days on screen: the picked day's week, or its month's grid while
  /// the month is open.
  (DateTime, DateTime) _shown(CalendarRegion region) {
    final day = widget.memory.day;
    if (_monthOpen) {
      final grid = _MonthPages.gridOf(_month, region);
      return (grid.first, grid.last.add(const Duration(days: 1)));
    }
    final week = region.weekOf(day);
    return (week, DateTime(week.year, week.month, week.day + 7));
  }

  Widget _page(BuildContext context, DateTime now) {
    final region = CalendarRegion.of(context);
    final day = widget.memory.day;
    final week = region.weekOf(day);
    // The day's list reads the shown day's week, and the open month its own
    // six weeks, so turning to another month leaves the day's list as it is.
    return CalendarEvents(
      source: widget.source,
      from: week,
      to: DateTime(week.year, week.month, week.day + 7),
      foregroundOnly: true,
      builder: (context, events) {
        if (!_monthOpen) return _body(context, now, events, events);
        final (from, to) = _shown(region);
        return CalendarEvents(
          source: widget.source,
          from: from,
          to: to,
          foregroundOnly: true,
          builder: (context, marked) => _body(context, now, events, marked),
        );
      },
    );
  }

  /// The tab with the day's [events] listed and [marked] dotting the strip
  /// or the month.
  Widget _body(
    BuildContext context,
    DateTime now,
    List<CalendarEvent> events,
    List<CalendarEvent> marked,
  ) {
    final region = CalendarRegion.of(context);
    final day = widget.memory.day;
    final today = dateOf(now);
    final week = region.weekOf(day);
    final month = _month;
    final dayEvents = [
      for (final event in events)
        if (event.overlaps(day, DateTime(day.year, day.month, day.day + 1)))
          event,
    ];
    final source = widget.source;
    final intro = source != null && offersCalendarIntro(source);
    if (intro) _introShown = true;
    final toPlan = widget.agenda.toPlan(today);
    return Column(
      key: const ValueKey('phone-calendar'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PhoneListTitle(
          title: 'Calendar',
          handwritten: true,
          onMenu: widget.onMenu,
          menuDot: widget.menuDot,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _MonthButton(
                month: _monthTitle(_monthOpen ? month : day, today),
                open: _monthOpen,
                onPressed: _toggleMonth,
              ),
              ?widget.account,
            ],
          ),
        ),
        if (_monthOpen)
          _MonthPages(
            month: month,
            today: today,
            picked: day,
            region: region,
            marks: (date) => _marks(date, marked, source),
            onPick: _pick,
            onTurn: (by) => setState(
              () => _monthShown = DateTime(month.year, month.month + by),
            ),
            onToday: () {
              setState(() => _monthShown = DateTime(today.year, today.month));
              widget.memory.showDay(today);
            },
          )
        else
          _WeekStrip(
            week: week,
            today: today,
            picked: day,
            region: region,
            marks: (date) => _marks(date, marked, source).length,
            onPick: _pick,
            onSwipe: (weeks) => widget.memory.showDay(
              DateTime(day.year, day.month, day.day + 7 * weeks),
            ),
          ),
        Container(
          height: AppHairline.of(context),
          color: context.palette.separator,
        ),
        // The day stops at the bar's top and fades out there, as
        // Notes' and Tasks' lists do, so the bar floats over the
        // page alone.
        Expanded(
          child: SafeArea(
            top: false,
            left: false,
            right: false,
            child: FadingFoot(
              child: CalendarDay(
                key: ValueKey('phone-calendar-day-${day.toIso8601String()}'),
                day: day,
                now: now,
                events: dayEvents,
                source: source,
                agenda: widget.agenda,
                actions: widget.actions,
                style: CalendarDayStyle.phone,
                intro: intro
                    ? CalendarIntro(
                        source: source,
                        style: CalendarDayStyle.phone,
                      )
                    : null,
                onPick: (pick) {
                  if (pick != null) unawaited(_details(pick, dayEvents));
                },
                after: toPlan.isEmpty
                    ? null
                    : _ToPlanRow(
                        count: toPlan.length,
                        onTap: () => unawaited(_showToPlan(today)),
                      ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  /// What's on [date], for its dots: each meeting in its calendar's colour,
  /// then the person's own tasks and notes in grey.
  List<Color?> _marks(
    DateTime date,
    List<CalendarEvent> events,
    CalendarSource? source,
  ) {
    final next = DateTime(date.year, date.month, date.day + 1);
    return [
      for (final event in events)
        if (event.overlaps(date, next)) eventColor(source, event),
      for (final _ in widget.agenda.tasksOn(date)) null,
      for (final _ in widget.agenda.notesOn(date)) null,
    ];
  }

  Future<void> _details(CalendarPick pick, List<CalendarEvent> events) =>
      showCalendarDetails(
        context,
        pick: pick,
        agenda: widget.agenda,
        events: events,
        source: widget.source,
        actions: widget.actions,
        now: widget.now,
        changes: widget.memory,
      );

  /// To plan (P02): the open tasks with no time from other days, each giving
  /// itself a time with When.
  Future<void> _showToPlan(DateTime today) => showCalendarSheet<void>(
    context,
    key: const ValueKey('phone-calendar-to-plan'),
    builder: (sheet) {
      final palette = sheet.palette;
      final tasks = widget.agenda.toPlan(today);
      final hairline = AppHairline.of(sheet);
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CalendarHeading(title: 'To plan', count: tasks.length, phone: true),
          Flexible(
            child: SingleChildScrollView(
              child: CalendarCard(
                children: [
                  for (final (index, task) in tasks.indexed) ...[
                    if (index > 0)
                      Container(
                        height: hairline,
                        margin: const EdgeInsets.only(left: 16),
                        color: palette.pageBorder,
                      ),
                    CalendarTap(
                      key: ValueKey('phone-calendar-plan-${task.id}'),
                      onTap: switch (widget.actions.taskSheet) {
                        final open? => () => open(sheet, task),
                        null => () => unawaited(
                          widget.actions.when(sheet, WhenForTask(task)),
                        ),
                      },
                      onMenu: switch (widget.actions.taskMenu) {
                        final menu? => (at) => menu(sheet, task, at),
                        null => null,
                      },
                      label: task.words,
                      radius: 0,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
                        child: Row(
                          spacing: 10,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                spacing: 2,
                                children: [
                                  Text(
                                    task.words,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: taskWordsStyle(
                                      palette,
                                      done: false,
                                      size: (15, 20),
                                    ),
                                  ),
                                  Text(
                                    task.note.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextRole.meta.inColor(
                                      palette.textTertiary,
                                      line: 17,
                                      touch: true,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            KapyIcon(
                              KapyIcons.chevronRightRounded,
                              size: 16,
                              color: palette.textTertiary,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}

/// A calendar sheet on a phone: the grabber, then [builder]'s content on
/// the paper, clear of the home indicator.
/// A meeting's, a task's or a note's Details as a sheet (P03): the same
/// card as the desktop's. What it opens leaves the sheet first.
Future<void> showCalendarDetails(
  BuildContext context, {
  required CalendarPick pick,
  required CalendarAgenda agenda,
  required List<CalendarEvent> events,
  required CalendarSource? source,
  required CalendarActions actions,
  required DateTime Function() now,
  Listenable? changes,
}) async {
  // A task opens in the Tasks page's own sheet.
  if (pick case TaskPick(:final taskId)) {
    final task = agenda.task(taskId);
    if (task != null) actions.taskSheet?.call(context, task);
    return;
  }
  return showCalendarSheet<void>(
    context,
    key: const ValueKey('phone-calendar-details'),
    builder: (sheet) {
      void leave(VoidCallback go) {
        Navigator.of(sheet).pop();
        go();
      }

      return ListenableBuilder(
        listenable: Listenable.merge([?changes, ?source]),
        builder: (sheet, _) => CalendarNow(
          now: now,
          builder: (sheet, now) => CalendarDetails(
            pick: pick,
            agenda: agenda,
            events: events,
            source: source,
            now: now,
            sheet: true,
            actions: CalendarActions(
              openNote: (id) => leave(() => actions.openNote(id)),
              openTask: (id) => leave(() => actions.openTask(id)),
              openInCalendar: actions.openInCalendar,
              setDone: actions.setDone,
              connect: actions.connect,
              meetingNote: (event) =>
                  leave(() => actions.meetingNote?.call(event)),
              meetingNoteOf: actions.meetingNoteOf,
              earlierNoteOf: actions.earlierNoteOf,
              when: actions.when,
            ),
          ),
        ),
      );
    },
  );
}

Future<T?> showCalendarSheet<T>(
  BuildContext context, {
  required Key key,
  required WidgetBuilder builder,
}) => showTouchSheet<T>(
  context,
  useSafeArea: true,
  builder: (sheet) {
    final palette = sheet.palette;
    final card = inTouchCard(sheet);
    return DecoratedBox(
      key: key,
      decoration: BoxDecoration(
        color: palette.paperColor,
        borderRadius: card
            ? null
            : const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          card ? 20 : 0,
          20,
          MediaQuery.paddingOf(sheet).bottom + 16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!card) const SheetPill(),
            if (!card) const SizedBox(height: 16),
            Flexible(child: Builder(builder: builder)),
          ],
        ),
      ),
    );
  },
);

/// "December ⌄": the month's name, which opens the month over the day and
/// closes it again, on the grey fill while it's open.
class _MonthButton extends StatelessWidget {
  const _MonthButton({
    required this.month,
    required this.open,
    required this.onPressed,
  });

  final String month;
  final bool open;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      expanded: open,
      label: open ? 'Close the month' : 'Show the month',
      excludeSemantics: true,
      onTap: onPressed,
      child: GestureDetector(
        key: const ValueKey('phone-calendar-month'),
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: SizedBox(
          height: 44,
          child: Center(
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 6, 10, 6),
              decoration: BoxDecoration(
                color: open
                    ? palette.selectedBackground
                    : palette.trackBackground,
                borderRadius: BorderRadius.circular(AppRadii.pill),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 4,
                children: [
                  Text(
                    month,
                    style: TextRole.secondary.inColor(
                      palette.textPrimary,
                      weight: AppWeight.medium,
                      line: 18,
                      touch: true,
                    ),
                  ),
                  KapyIcon(
                    open
                        ? KapyIcons.chevronUpRounded
                        : KapyIcons.chevronDownRounded,
                    size: 14,
                    color: palette.textTertiary,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A day's cell: its number, today an orange pill, the picked day on the
/// grey fill, then its dots.
class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.today,
    required this.picked,
    required this.dots,
    required this.onTap,
    this.weekday,
    this.faded = false,
  });

  final DateTime day;
  final bool today;
  final bool picked;
  final List<Color?> dots;
  final VoidCallback onTap;

  /// The weekday's name over the number, in the week strip.
  final String? weekday;
  final bool faded;

  static TextStyle _numberStyle(
    Color color, {
    double weight = AppWeight.semibold,
  }) => chromeStyle(
    size: 16,
    line: 21,
    weight: weight,
    color: color,
    tabular: true,
  );

  static TextStyle _weekdayStyle(Color color) =>
      TextRole.label.inColor(color, touch: false);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final weekday = this.weekday;
    final scaler = MediaQuery.textScalerOf(context);
    final number = LayoutBuilder(
      builder: (context, box) {
        final size = math.min(
          box.maxWidth,
          math.max(32.0, scaler.scale(16) / 16 * 21 + 11),
        );
        return Container(
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: today
              ? BoxDecoration(color: palette.accentFill, shape: BoxShape.circle)
              : null,
          child: Text(
            '${day.day}',
            style: _numberStyle(
              today
                  ? palette.onAccent
                  : faded
                  ? palette.textTertiary
                  : palette.textPrimary,
              weight: today || picked ? AppWeight.semibold : AppWeight.medium,
            ),
          ),
        );
      },
    );
    return Semantics(
      button: true,
      selected: picked,
      label: [
        longDate(day),
        if (today) 'today',
        if (dots.isNotEmpty)
          dots.length == 1 ? '1 thing' : '${dots.length} things',
      ].join(', '),
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        key: ValueKey('phone-calendar-day-${day.year}-${day.month}-${day.day}'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 3),
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            color: picked && !today ? palette.controlBackground : null,
            borderRadius: BorderRadius.circular(AppRadii.surface),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (weekday != null) ...[
                Text(
                  weekday,
                  style: _weekdayStyle(
                    today ? palette.accentText : palette.textTertiary,
                  ),
                ),
                const SizedBox(height: 4),
              ],
              number,
              const SizedBox(height: 4),
              SizedBox(
                height: 4,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 3,
                  children: [
                    for (final color in dots.take(weekday == null ? 4 : 3))
                      Container(
                        width: 4,
                        height: 4,
                        decoration: BoxDecoration(
                          color: weekday == null
                              ? color ?? palette.textTertiary
                              : palette.textTertiary,
                          shape: BoxShape.circle,
                        ),
                      ),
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

/// The week the shown day is in (P01): each day's short name and number,
/// with dots for what's on it. A swipe goes a week back or on, and keeps
/// the phone's tabs from turning under it.
class _WeekStrip extends StatelessWidget {
  const _WeekStrip({
    required this.week,
    required this.today,
    required this.picked,
    required this.region,
    required this.marks,
    required this.onPick,
    required this.onSwipe,
  });

  final DateTime week;
  final DateTime today;
  final DateTime picked;
  final CalendarRegion region;
  final int Function(DateTime day) marks;
  final ValueChanged<DateTime> onPick;
  final ValueChanged<int> onSwipe;

  @override
  Widget build(BuildContext context) => MetaData(
    metaData: SidewaysDragOwner.always,
    child: GestureDetector(
      key: const ValueKey('phone-calendar-week'),
      onHorizontalDragEnd: (drag) {
        final speed = drag.primaryVelocity ?? 0;
        if (speed.abs() < 200) return;
        Haptics.stepped();
        onSwipe(speed < 0 ? 1 : -1);
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        child: _FittedDays(
          weekdays: [
            for (var i = 0; i < 7; i++)
              shortWeekday(DateTime(week.year, week.month, week.day + i))[0],
          ],
          child: Row(
            children: [
              for (var i = 0; i < 7; i++)
                if (DateTime(week.year, week.month, week.day + i)
                    case final day)
                  Expanded(
                    child: _DayCell(
                      day: day,
                      weekday: shortWeekday(day)[0],
                      faded: day.isBefore(today),
                      today: sameDay(day, today),
                      picked: sameDay(day, picked),
                      dots: List.filled(marks(day), null),
                      onTap: () => onPick(day),
                    ),
                  ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Seven days side by side at the reader's text size, or smaller where it
/// would cut the widest number, or the widest of [weekdays], in a column.
class _FittedDays extends StatelessWidget {
  const _FittedDays({required this.weekdays, required this.child});

  final List<String> weekdays;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: calendarFitted(context, box.maxWidth / 7 - 6 - 4, [
          ('00', _DayCell._numberStyle(const Color(0xFF000000))),
          for (final weekday in weekdays)
            (weekday, _DayCell._weekdayStyle(const Color(0xFF000000))),
        ]),
      ),
      child: child,
    ),
  );
}

/// "December", or "January 2027" outside [today]'s year.
String _monthTitle(DateTime month, DateTime today) => month.year == today.year
    ? monthName(month)
    : '${monthName(month)} ${month.year}';

/// The month (P02): Today while another month or day is shown, the arrows
/// to the months either side, the weekdays, then six whole weeks from the
/// region's first weekday, the days of the months either side faded. A
/// sideways swipe pulls the month before or after in under the finger, and
/// turns to it when let go past halfway or flicked; neither picks a day.
class _MonthPages extends StatefulWidget {
  const _MonthPages({
    required this.month,
    required this.today,
    required this.picked,
    required this.region,
    required this.marks,
    required this.onPick,
    required this.onTurn,
    required this.onToday,
  });

  /// The 1st of the month on screen.
  final DateTime month;
  final DateTime today;
  final DateTime picked;
  final CalendarRegion region;
  final List<Color?> Function(DateTime day) marks;
  final ValueChanged<DateTime> onPick;

  /// Turns [by] months, -1 to the month before.
  final ValueChanged<int> onTurn;
  final VoidCallback onToday;

  /// Six whole weeks from the one [month]'s 1st is in.
  static List<DateTime> gridOf(DateTime month, CalendarRegion region) {
    final first = region.weekOf(DateTime(month.year, month.month));
    return [
      for (var at = 0; at < 42; at++)
        DateTime(first.year, first.month, first.day + at),
    ];
  }

  @override
  State<_MonthPages> createState() => _MonthPagesState();
}

class _MonthPagesState extends State<_MonthPages>
    with SingleTickerProviderStateMixin {
  /// How far the month is pulled, in widths: towards the month before
  /// above 0, the month after below.
  late final AnimationController _pull = AnimationController(
    vsync: this,
    lowerBound: -1,
    upperBound: 1,
    value: 0,
  );
  double _width = 1;

  /// The room between a month and the one pulled in beside it.
  static const double _gap = 24;

  @override
  void dispose() {
    _pull.dispose();
    super.dispose();
  }

  /// +1 where the month before lies to the left, -1 right to left.
  int get _side => Directionality.of(context) == TextDirection.rtl ? -1 : 1;

  bool get _still => MediaQuery.disableAnimationsOf(context);

  /// Settles the pull at [to], -1, 0 or 1, then turns to the month it
  /// brought in.
  Future<void> _settle(double to) async {
    if (_still) {
      _pull.value = to;
    } else {
      await _pull.animateTo(
        to,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
    if (!mounted || to == 0) return;
    Haptics.stepped();
    widget.onTurn(to > 0 ? -1 : 1);
    _pull.value = 0;
  }

  void _turn(int by) {
    if (_pull.isAnimating) return;
    unawaited(_settle(-by.toDouble()));
  }

  void _dragged(DragUpdateDetails drag) {
    _pull.stop();
    _pull.value += (drag.primaryDelta ?? 0) / _width * _side;
  }

  void _letGo(DragEndDetails drag) {
    final speed = (drag.primaryVelocity ?? 0) * _side;
    final pull = _pull.value;
    final to = speed > 300
        ? 1.0
        : speed < -300
        ? -1.0
        : pull > 0.5
        ? 1.0
        : pull < -0.5
        ? -1.0
        : 0.0;
    unawaited(_settle(to));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final month = widget.month;
    final today = widget.today;
    final region = widget.region;
    final rtl = _side < 0;
    final away =
        month.year != today.year ||
        month.month != today.month ||
        !sameDay(widget.picked, today);
    DateTime moved(int by) => DateTime(month.year, month.month + by);
    Widget arrow(int by) => CompactIconButton(
      key: ValueKey(
        by < 0 ? 'phone-calendar-month-back' : 'phone-calendar-month-on',
      ),
      tooltip: by < 0 ? 'Previous month' : 'Next month',
      semanticLabel:
          '${by < 0 ? 'Previous month' : 'Next month'}, '
          '${_monthTitle(moved(by), today)}',
      extent: 44,
      radius: 22,
      foregroundColor: palette.textSecondary,
      onPressed: () => _turn(by),
      icon: KapyIcon(
        (by < 0) != rtl
            ? KapyIcons.chevronLeftRounded
            : KapyIcons.chevronRightRounded,
        size: 18,
      ),
    );
    Widget grid(DateTime shown) => _MonthGrid(
      days: _MonthPages.gridOf(shown, region),
      month: shown,
      today: today,
      picked: widget.picked,
      marks: widget.marks,
      onPick: widget.onPick,
    );
    return Padding(
      key: const ValueKey('phone-calendar-month-grid'),
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: _FittedDays(
        weekdays: [
          for (final weekday in region.weekdays)
            shortWeekday(DateTime(2024, 1, weekday))[0],
        ],
        child: Column(
          children: [
            Row(
              children: [
                if (away)
                  _TodayButton(onPressed: widget.onToday)
                else
                  const SizedBox(height: 44),
                const Spacer(),
                arrow(-1),
                arrow(1),
              ],
            ),
            Row(
              children: [
                for (final weekday in region.weekdays)
                  Expanded(
                    child: Center(
                      child: Text(
                        shortWeekday(DateTime(2024, 1, weekday))[0],
                        style: _DayCell._weekdayStyle(palette.textTertiary),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            MetaData(
              metaData: SidewaysDragOwner.always,
              child: GestureDetector(
                key: const ValueKey('phone-calendar-month-pages'),
                onHorizontalDragUpdate: _dragged,
                onHorizontalDragEnd: _letGo,
                child: LayoutBuilder(
                  builder: (context, box) {
                    // A month's width and the gap that keeps the next
                    // one apart from it as it comes in.
                    _width = math.max(box.maxWidth, 1) + _MonthPagesState._gap;
                    return ClipRect(
                      child: AnimatedBuilder(
                        animation: _pull,
                        builder: (context, _) {
                          final pull = _pull.value;
                          Offset at(double by) =>
                              Offset((pull + by) * _width * _side, 0);
                          return Stack(
                            children: [
                              Transform.translate(
                                offset: at(0),
                                child: Semantics(
                                  container: true,
                                  label: _monthTitle(month, today),
                                  child: grid(month),
                                ),
                              ),
                              if (pull > 0)
                                Positioned.fill(
                                  child: Transform.translate(
                                    offset: at(-1),
                                    child: ExcludeSemantics(
                                      child: grid(moved(-1)),
                                    ),
                                  ),
                                ),
                              if (pull < 0)
                                Positioned.fill(
                                  child: Transform.translate(
                                    offset: at(1),
                                    child: ExcludeSemantics(
                                      child: grid(moved(1)),
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One month's six weeks of days.
class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.days,
    required this.month,
    required this.today,
    required this.picked,
    required this.marks,
    required this.onPick,
  });

  final List<DateTime> days;
  final DateTime month;
  final DateTime today;
  final DateTime picked;
  final List<Color?> Function(DateTime day) marks;
  final ValueChanged<DateTime> onPick;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (var row = 0; row < days.length ~/ 7; row++)
        Row(
          children: [
            for (final day in days.sublist(row * 7, row * 7 + 7))
              Expanded(
                child: _DayCell(
                  day: day,
                  today: sameDay(day, today),
                  picked: sameDay(day, picked),
                  faded: day.month != month.month,
                  dots: marks(day),
                  onTap: () => onPick(day),
                ),
              ),
          ],
        ),
    ],
  );
}

/// Today, back to today's month with today picked, as a quiet pill.
class _TodayButton extends StatelessWidget {
  const _TodayButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      label: 'Today',
      excludeSemantics: true,
      onTap: onPressed,
      child: GestureDetector(
        key: const ValueKey('phone-calendar-month-today'),
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
          child: Center(
            widthFactor: 1,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: palette.controlBackground,
                borderRadius: BorderRadius.circular(AppRadii.pill),
              ),
              child: Text(
                'Today',
                style: TextRole.secondary.inColor(
                  palette.textPrimary,
                  weight: AppWeight.medium,
                  line: 18,
                  touch: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// To plan, as one row at the day's foot, with how many wait.
class _ToPlanRow extends StatelessWidget {
  const _ToPlanRow({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        decoration: BoxDecoration(
          color: palette.cardBackground,
          borderRadius: BorderRadius.circular(AppRadii.card),
          boxShadow: listCardEdge(palette),
        ),
        clipBehavior: Clip.antiAlias,
        child: CalendarTap(
          key: const ValueKey('phone-calendar-to-plan-row'),
          onTap: onTap,
          label: 'To plan, $count',
          radius: 0,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 14, 4),
              child: Row(
                spacing: 8,
                children: [
                  Expanded(
                    child: Text(
                      'To plan',
                      style: TextRole.body.inColor(
                        palette.textPrimary,
                        touch: true,
                      ),
                    ),
                  ),
                  Text(
                    '$count',
                    style: TextRole.meta.inColor(
                      palette.textTertiary,
                      line: 17,
                      touch: true,
                    ),
                  ),
                  KapyIcon(
                    KapyIcons.chevronRightRounded,
                    size: 14,
                    color: palette.textTertiary,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
