import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show GestureBinding;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../calendar/calendar_agenda.dart';
import '../../calendar/calendar_copies.dart';
import '../../calendar/calendar_model.dart';
import '../../calendar/calendar_region.dart';
import '../../calendar/calendar_source.dart';
import '../../calendar/calendar_times.dart';
import '../../core/haptics.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import 'calendar_day.dart';
import 'calendar_details.dart';
import 'calendar_memory.dart';
import 'calendar_parts.dart';
import 'calendar_when.dart';
import 'change_event.dart';
import '../tasks/task_marks.dart';
import '../tasks/task_place.dart' show TaskUndo;
import '../kapy_ai/kapy_ask_bar.dart' show KapyBarGround, KapyBarRoom;
import '../context_menu.dart';
import '../page_taken.dart' show PageTaken, onePage;
import '../reminders/when_route.dart' show globalRectOf;
import '../page_toolbar.dart'
    show ActionsRoom, ToolbarActionsRoom, ToolbarCrumb;
import '../split_view.dart' show PageStart;

/// What can be dragged on the page: a task, a note, or a meeting where the
/// build changes events.
sealed class CalendarDrag {
  const CalendarDrag();
}

class TaskDrag extends CalendarDrag {
  const TaskDrag(this.task);
  final AgendaTask task;
}

class NoteDrag extends CalendarDrag {
  const NoteDrag(this.note);
  final AgendaNote note;
}

/// A meeting carried to another time, which [moveCalendarEvent] writes to
/// its calendar. [from] is the quarter hour it was picked up at, so it moves
/// by as much as the pointer did.
class MeetingDrag extends CalendarDrag {
  MeetingDrag(this.event);
  final CalendarEvent event;
  DateTime? from;
}

/// Puts what was dragged on [day] at [minute], or on [day] with no hour
/// when it was dropped into All day. A time keeps its alert. False when the
/// time couldn't be kept.
bool dropOnCalendar(
  CalendarTimes times,
  CalendarDrag drag,
  DateTime day, {
  int? minute,
}) {
  final date = dateOf(day);
  switch (drag) {
    case TaskDrag(:final task) when task.kind != AgendaTaskKind.live:
      return false;
    case TaskDrag(:final task):
      if (minute == null) return times.setTaskDay(task.item, date);
      return times.setTask(task.item, (
        day: date,
        minute: minute,
        alert: task.time?.alert ?? false,
      ));
    case MeetingDrag():
      return false;
    case NoteDrag(:final note):
      return times.setNote(
        note.note.id,
        date,
        minute == null
            ? null
            : (day: date, minute: minute, alert: note.time?.alert ?? false),
      );
  }
}

/// The span of days [view] shows around [day]: one day, its week, or every
/// week its month touches; with [threeDays], Week's three days from [day].
(DateTime, DateTime) calendarRange(
  CalendarView view,
  DateTime day,
  CalendarRegion region, {
  bool threeDays = false,
}) {
  switch (view) {
    case CalendarView.day:
      return (dateOf(day), DateTime(day.year, day.month, day.day + 1));
    case CalendarView.week when threeDays:
      return (dateOf(day), DateTime(day.year, day.month, day.day + 3));
    case CalendarView.week:
      final start = region.weekOf(day);
      return (start, DateTime(start.year, start.month, start.day + 7));
    case CalendarView.month:
      final first = region.weekOf(DateTime(day.year, day.month));
      final last = DateTime(day.year, day.month + 1, 0);
      final weeks = (last.difference(first).inHours / 24 / 7).floor() + 1;
      return (first, DateTime(first.year, first.month, first.day + 7 * weeks));
  }
}

/// The Calendar page's keys, wherever focus is on the page: D, W and M for
/// the view, the arrows to step, T for today and Esc to close Details. They
/// leave a text field's typing alone, and a click on the page brings focus
/// back inside it. Off, it passes everything through untouched, so the
/// window keeps one shape whichever space shows.
class CalendarKeys extends StatefulWidget {
  const CalendarKeys({
    super.key,
    required this.memory,
    required this.enabled,
    required this.child,
  });

  final CalendarMemory memory;
  final bool enabled;
  final Widget child;

  @override
  State<CalendarKeys> createState() => _CalendarKeysState();
}

class _CalendarKeysState extends State<CalendarKeys> {
  final _node = FocusNode(debugLabel: 'Calendar page', skipTraversal: true);

  @override
  void initState() {
    super.initState();
    if (widget.enabled) _claim();
  }

  @override
  void didUpdateWidget(CalendarKeys old) {
    super.didUpdateWidget(old);
    if (widget.enabled && !old.enabled) _claim();
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  /// Takes focus once this frame's own focus changes have settled, unless
  /// something on the page already holds it.
  void _claim() {
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (mounted && widget.enabled && !_node.hasFocus) _node.requestFocus();
      })
      ..scheduleFrame();
  }

  static bool get _typing =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorStateOfType<EditableTextState>() !=
      null;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (!widget.enabled || event is KeyUpEvent || _typing) {
      return KeyEventResult.ignored;
    }
    // ⌘Z takes back the last Remove time, Remove from calendar, move or
    // Delete while its toast shows.
    if (TaskUndo.isUndoKey(event) && TaskUndo.undo()) {
      return KeyEventResult.handled;
    }
    final keyboard = HardwareKeyboard.instance;
    if (keyboard.isMetaPressed ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final memory = widget.memory;
    final key = event.logicalKey;
    final step = switch (key) {
      LogicalKeyboardKey.arrowLeft => -1,
      LogicalKeyboardKey.arrowRight => 1,
      _ => 0,
    };
    if (step != 0) {
      memory.step(step);
      return KeyEventResult.handled;
    }
    if (event is KeyRepeatEvent) return KeyEventResult.ignored;
    switch (key) {
      case LogicalKeyboardKey.keyD:
        memory.setView(CalendarView.day);
      case LogicalKeyboardKey.keyW:
        memory.setView(CalendarView.week);
      case LogicalKeyboardKey.keyM:
        memory.setView(CalendarView.month);
      case LogicalKeyboardKey.keyT:
        memory.showToday();
      case LogicalKeyboardKey.escape when memory.pagePick != null:
        memory.pickOnPage(null);
      case LogicalKeyboardKey.escape when memory.dayFrom != null:
        memory.setView(memory.dayFrom!);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: (_) {
      if (widget.enabled) _claim();
    },
    child: Focus(
      focusNode: _node,
      canRequestFocus: widget.enabled,
      onKeyEvent: _onKey,
      child: widget.child,
    ),
  );
}

/// [text]'s width in [style] at the reader's text size.
double _widthOf(BuildContext context, String text, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: DefaultTextStyle.of(context).style.merge(style),
    ),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// The page's title over its view, in the longest form that fits whole:
/// "Thursday 10 December", "Thu 10 Dec", "Thu 10" or "10" for a day; the
/// days a week shows, "4–10 January 2027", "4–10 Jan" or "Jan" (three of
/// them where Week shows three); and "December 2026", "Dec 2026" or "Dec"
/// for a month. It stands at
/// the page name's size wherever that form fits whole at it, and a size down
/// where only the smaller size keeps it, so it never gives up words to be
/// larger, and the row's right end makes room for it as at the smaller
/// size. Never cut short: with room for none, it shows none, and a screen
/// reader still hears it whole.
class CalendarPageTitle extends StatelessWidget implements ToolbarCrumb {
  const CalendarPageTitle({super.key, required this.memory});

  final CalendarMemory memory;

  static const double _inset = 6;

  static TextStyle _style(
    bool large, [
    Color color = const Color(0xFF000000),
  ]) => large
      ? TextRole.headline.inColor(color, touch: false)
      : TextRole.title.inColor(color, touch: false);

  /// The title's forms, longest first: a week's from the first day it
  /// shows, on [region]'s first weekday, to its last.
  static List<String> forms(
    CalendarView view,
    DateTime day,
    CalendarRegion region, {
    bool threeDays = false,
  }) {
    if (view == CalendarView.day) {
      return [
        longDate(day),
        shortDate(day),
        '${shortWeekday(day)} ${day.day}',
        '${day.day}',
      ];
    }
    String short(DateTime day) => dayAndMonth(day).split(' ').last;
    final month = short(day);
    if (view == CalendarView.month) {
      return ['${monthName(day)} ${day.year}', '$month ${day.year}', month];
    }
    final (from, to) = calendarRange(view, day, region, threeDays: threeDays);
    final last = DateTime(to.year, to.month, to.day - 1);
    if (from.month == last.month) {
      return [
        '${from.day}–${last.day} ${monthName(from)} ${from.year}',
        '${from.day}–${last.day} ${short(from)}',
        month,
      ];
    }
    final year = from.year == last.year ? '' : ' ${from.year}';
    return [
      '${from.day} ${monthName(from)}$year – '
          '${last.day} ${monthName(last)} ${last.year}',
      '${from.day} ${short(from)} – ${last.day} ${short(last)}',
      month,
    ];
  }

  List<String> _formsIn(BuildContext context) => forms(
    memory.view,
    memory.day,
    CalendarRegion.of(context),
    threeDays: memory.threeDays,
  );

  double _width(BuildContext context, String form, {bool large = false}) =>
      (_inset + _widthOf(context, form, _style(large))).ceilToDouble();

  @override
  double leastWidth(BuildContext context) =>
      _width(context, _formsIn(context).first);

  @override
  double shortestWidth(BuildContext context) =>
      _width(context, _formsIn(context).last);

  @override
  double? largeWidth(BuildContext context) => null;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: memory,
    builder: (context, _) => LayoutBuilder(
      builder: (context, box) {
        final all = _formsIn(context);
        int fits({required bool large}) => all.indexWhere(
          (form) => _width(context, form, large: large) <= box.maxWidth,
        );
        final small = fits(large: false);
        final larger = fits(large: true);
        final large = larger >= 0 && larger == small;
        final form = small < 0 ? '' : all[small];
        return Padding(
          padding: const EdgeInsets.only(left: _inset),
          child: Semantics(
            header: true,
            label: all.first,
            excludeSemantics: true,
            child: Text(
              form,
              key: const ValueKey('calendar-page-title'),
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.clip,
              style: _style(large, context.palette.textPrimary),
            ),
          ),
        );
      },
    ),
  );
}

/// Day, Week and Month, then the way back and forward through time.
class CalendarViewControls extends StatelessWidget {
  const CalendarViewControls({super.key, required this.memory});

  final CalendarMemory memory;

  static const String _inMore = 'calendar-view-';

  /// Day, Week and Month with a tick by the one showing, then with
  /// [travel] the way back, Today and the way forward; each line's value
  /// after [prefix].
  static List<List<KapyMenuAction>> _lines(
    CalendarMemory memory, {
    required bool travel,
    String prefix = '',
  }) {
    final unit = memory.labelOf(memory.view).toLowerCase();
    return [
      [
        for (final view in CalendarView.values)
          KapyMenuAction(
            value: '$prefix${view.name}',
            label: memory.labelOf(view),
            checked: view == memory.view,
          ),
      ],
      if (travel)
        [
          KapyMenuAction(value: '${prefix}previous', label: 'Previous $unit'),
          KapyMenuAction(value: '${prefix}today', label: 'Today'),
          KapyMenuAction(value: '${prefix}next', label: 'Next $unit'),
        ],
    ];
  }

  /// Does what the line of [_lines] with [prefix] whose value is [value]
  /// says, and says whether it was one of them.
  static bool _choose(
    CalendarMemory memory,
    String value, {
    String prefix = '',
  }) {
    if (!value.startsWith(prefix)) return false;
    switch (value.substring(prefix.length)) {
      case 'previous':
        memory.step(-1);
      case 'today':
        memory.showToday();
      case 'next':
        memory.step(1);
      case final name:
        final view = CalendarView.values.asNameMap()[name];
        if (view == null) return false;
        memory.setView(view);
    }
    return true;
  }

  /// The controls as lines of the toolbar's More, where the row has no room
  /// for them even as one button beside the page's title.
  static List<List<KapyMenuAction>> linesInMore(CalendarMemory memory) =>
      _lines(memory, travel: true, prefix: _inMore);

  /// Does what the line of [linesInMore] whose value is [value] says, and
  /// says whether it was one of them.
  static bool chooseInMore(CalendarMemory memory, String value) =>
      _choose(memory, value, prefix: _inMore);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: memory,
    builder: (context, _) {
      final palette = context.palette;
      final unit = memory.labelOf(memory.view).toLowerCase();
      Widget arrow(KapyIconData icon, String tooltip, int by) => Tooltip(
        message: tooltip,
        child: CalendarTap(
          key: ValueKey('calendar-step-$by'),
          onTap: () => memory.step(by),
          label: tooltip,
          radius: AppRadii.pill,
          child: SizedBox(
            width: 24,
            height: 24,
            child: Center(
              child: KapyIcon(icon, size: 14, color: palette.textSecondary),
            ),
          ),
        ),
      );
      // Without room for the switch whole, one button names the view and
      // opens the three, as a segmented control does where it can't fit.
      // With less room the gaps narrow, and with the least the way back,
      // Today and the way forward move into the view's button.
      final room = ToolbarActionsRoom.of(context);
      final whole = room == ActionsRoom.whole;
      final least = room == ActionsRoom.least;
      final tight = least || room == ActionsRoom.shorter;
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!whole)
            _ViewMenuButton(memory: memory, travel: least)
          else
            Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: palette.trackBackground,
                borderRadius: BorderRadius.circular(AppRadii.pill),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 2,
                children: [
                  for (final view in CalendarView.values)
                    Semantics(
                      selected: view == memory.view,
                      child: CalendarTap(
                        key: ValueKey('calendar-view-${view.name}'),
                        onTap: () => memory.setView(view),
                        label: memory.labelOf(view),
                        radius: AppRadii.pill,
                        hover: view != memory.view,
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 24),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: view == memory.view
                                ? palette.segmentSelected
                                : null,
                            borderRadius: BorderRadius.circular(AppRadii.pill),
                            boxShadow: view == memory.view
                                ? [
                                    BoxShadow(
                                      color: palette.shadowAt(0x12),
                                      offset: const Offset(0, 1),
                                      blurRadius: 4,
                                    ),
                                  ]
                                : null,
                          ),
                          child: Center(
                            widthFactor: 1,
                            heightFactor: 1,
                            child: Text(
                              memory.labelOf(view),
                              style: TextRole.secondary.inColor(
                                view == memory.view
                                    ? palette.textPrimary
                                    : palette.textSecondary,
                                weight: view == memory.view
                                    ? AppWeight.semibold
                                    : AppWeight.regular,
                                touch: false,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          if (!least) ...[
            SizedBox(width: tight ? 8 : 12),
            Container(
              key: const ValueKey('calendar-travel'),
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: palette.trackBackground,
                borderRadius: BorderRadius.circular(AppRadii.pill),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  arrow(KapyIcons.chevronLeftRounded, 'Previous $unit', -1),
                  CalendarTap(
                    key: const ValueKey('calendar-today'),
                    onTap: memory.showToday,
                    label: 'Today',
                    radius: AppRadii.pill,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 24),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Center(
                        widthFactor: 1,
                        heightFactor: 1,
                        child: Text(
                          'Today',
                          style: TextRole.secondary.inColor(
                            palette.textPrimary,
                            weight: AppWeight.medium,
                            touch: false,
                          ),
                        ),
                      ),
                    ),
                  ),
                  arrow(KapyIcons.chevronRightRounded, 'Next $unit', 1),
                ],
              ),
            ),
          ],
          if (!tight) const SizedBox(width: 8),
        ],
      );
    },
  );
}

/// The view as one button, "Day ⌄", opening Day, Week and Month with a tick
/// by the one showing.
class _ViewMenuButton extends StatelessWidget {
  const _ViewMenuButton({required this.memory, this.travel = false});

  final CalendarMemory memory;

  /// Whether the way back, Today and the way forward are in its menu too,
  /// where the row has no room for them; then it is only as wide as the
  /// view it names, its word nearer its start.
  final bool travel;

  static TextStyle _style(Color color) =>
      TextRole.secondary.inColor(color, weight: AppWeight.medium, touch: false);

  Future<void> _open(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox;
    final bounds = box.localToGlobal(Offset.zero) & box.size;
    final picked = await showKapyContextMenu<String>(
      context: context,
      globalPosition: bounds.bottomLeft + const Offset(0, 4),
      avoidGlobalBounds: bounds,
      items: kapyMenuItems((
        heading: null,
        groups: CalendarViewControls._lines(memory, travel: travel),
      ), key: (value) => 'calendar-view-$value'),
    );
    if (picked != null) CalendarViewControls._choose(memory, picked);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    // As wide as its longest view, so it holds its place as the view
    // changes, unless the row has room for nothing more.
    // "3 days" widens it only while it shows.
    final widest =
        [
              if (!travel)
                for (final view in CalendarView.values) view.label,
              memory.labelOf(memory.view),
            ]
            .map(
              (label) => _widthOf(context, label, _style(palette.textPrimary)),
            )
            .reduce(math.max)
            .ceilToDouble();
    return Builder(
      builder: (context) => CalendarTap(
        key: const ValueKey('calendar-view-menu'),
        onTap: () => _open(context),
        label: 'View, ${memory.labelOf(memory.view)}',
        radius: AppRadii.pill,
        hover: false,
        child: Container(
          height: math.max(
            28,
            TextRole.secondary.lineOn(touch: false) *
                    calendarGrowth(
                      context,
                      TextRole.secondary.sizeOn(touch: false),
                    ) +
                8,
          ),
          padding: EdgeInsets.only(left: travel ? 8 : 12, right: 9),
          decoration: BoxDecoration(
            color: palette.trackBackground,
            borderRadius: BorderRadius.circular(AppRadii.pill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 4,
            children: [
              SizedBox(
                width: widest,
                child: Text(
                  memory.labelOf(memory.view),
                  maxLines: 1,
                  softWrap: false,
                  style: _style(palette.textPrimary),
                ),
              ),
              KapyIcon(
                KapyIcons.chevronDownRounded,
                size: 13,
                color: palette.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The Calendar page under its bar: Day (V03, V04), Week (V05) or Month
/// (V06), with the person's own notes, tasks and reminders on their hours
/// whether or not a calendar is connected (V07).
///
/// While it's on screen the calendars are open. On the page, tasks and notes
/// can be dragged onto an hour or a day; into All day, they lose their time.
class CalendarPageBody extends StatelessWidget {
  const CalendarPageBody({
    super.key,
    required this.memory,
    required this.source,
    required this.agenda,
    required this.times,
    required this.actions,
    required this.now,
  });

  final CalendarMemory memory;
  final CalendarSource? source;
  final CalendarAgenda agenda;
  final CalendarTimes times;
  final CalendarActions actions;
  final DateTime Function() now;

  @override
  Widget build(BuildContext context) {
    final region = CalendarRegion.of(context);
    return _OneColumn(
      builder: (context, narrow) {
        // Week shows three days in a page of one column, on a computer;
        // the bar's view menu, title and arrows learn it after this frame.
        final three = narrow && AppPlatform.isDesktop;
        if (memory.threeDays != three) {
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => memory.setThreeDays(three),
          );
        }
        return ListenableBuilder(
          listenable: memory,
          builder: (context, _) => CalendarNow(
            now: now,
            showsToday: (now) {
              final (from, to) = calendarRange(
                memory.view,
                memory.day,
                region,
                threeDays: three,
              );
              final today = dateOf(now);
              return !today.isBefore(from) && today.isBefore(to);
            },
            builder: (context, now) {
              final (from, to) = calendarRange(
                memory.view,
                memory.day,
                region,
                threeDays: three,
              );
              return CalendarEvents(
                source: source,
                from: from,
                to: to,
                builder: (context, events) {
                  final view = _ViewArgs(
                    memory: memory,
                    source: source,
                    agenda: agenda,
                    times: times,
                    actions: actions,
                    now: now,
                    region: region,
                    events: events,
                    from: from,
                    to: to,
                    narrow: narrow,
                  );
                  return switch (memory.view) {
                    CalendarView.day => _DayView(view),
                    CalendarView.week => _WithPane(
                      view,
                      labels: _labelsOf(context),
                      child: _WeekView(view),
                    ),
                    CalendarView.month => _WithPane(
                      view,
                      labels: 0,
                      child: _MonthView(view),
                    ),
                  };
                },
              );
            },
          ),
        );
      },
    );
  }
}

/// Whether the page is one column ([onePage]): Day is its list, as a
/// phone's is, rather than two halves too narrow for a name, Week shows
/// three days, and an open item's pane takes the page in every view.
class _OneColumn extends StatefulWidget {
  const _OneColumn({required this.builder});

  final Widget Function(BuildContext context, bool narrow) builder;

  @override
  State<_OneColumn> createState() => _OneColumnState();
}

class _OneColumnState extends State<_OneColumn> {
  bool _narrow = false;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      // By the page's width once the list has settled, as the row decides
      // ([calendarFitWeek]), so nothing changes while the list slides.
      final settled =
          box.maxWidth + PageStart.of(context) - PageStart.settledOf(context);
      _narrow = onePage(context, settled, was: _narrow);
      return widget.builder(context, _narrow);
    },
  );
}

/// Settles, as the Calendar's row is laid out above the page, whether Week
/// shows three days, so the row names it right from the first frame and
/// the page, laid out after it, agrees: on a computer, where the page once
/// the list has settled is one column ([onePage]). [rowWidth] is the row's,
/// which the page under it shares.
void calendarFitWeek(
  BuildContext context,
  CalendarMemory memory,
  double rowWidth,
) => memory.fitThreeDays(
  AppPlatform.isDesktop &&
      onePage(
        context,
        rowWidth - PageStart.settledOf(context),
        was: memory.threeDays,
      ),
);

class _ViewArgs {
  const _ViewArgs({
    required this.memory,
    required this.source,
    required this.agenda,
    required this.times,
    required this.actions,
    required this.now,
    required this.region,
    required this.events,
    required this.from,
    required this.to,
    required this.narrow,
  });

  final CalendarMemory memory;
  final CalendarSource? source;
  final CalendarAgenda agenda;
  final CalendarTimes times;
  final CalendarActions actions;
  final DateTime now;
  final CalendarRegion region;
  final List<CalendarEvent> events;
  final DateTime from;
  final DateTime to;

  /// Whether the page is one column: see [onePage].
  final bool narrow;

  List<DateTime> get days => [
    for (var d = from; d.isBefore(to); d = DateTime(d.year, d.month, d.day + 1))
      d,
  ];

  List<CalendarEvent> eventsOn(DateTime day) {
    final next = DateTime(day.year, day.month, day.day + 1);
    return [
      for (final event in events)
        if (event.overlaps(day, next)) event,
    ];
  }

  /// Where the events whose change waits on an open question were on
  /// [day] ([CalendarSource.wasBetween]).
  List<CalendarEvent> wasOn(DateTime day) =>
      source?.wasBetween(day, DateTime(day.year, day.month, day.day + 1)) ??
      const [];

  /// Opens [pick] in the pane beside the view, Day's, Week's or Month's
  /// (KAP-1031), so the view stays where it was.
  void open(DateTime day, CalendarPick pick) =>
      memory.pickOnPage(pick, on: day);

  /// The pane's way back, named for where the open item is: a task's own
  /// day, or To plan for one without a day; anything else's [day].
  String backFor(CalendarPick pick, DateTime day) {
    if (pick case TaskPick(:final taskId)) {
      if (agenda.task(taskId) case final task?) {
        return switch (task.placedDay) {
          final placed? => shortDate(placed),
          null => 'To plan',
        };
      }
    }
    return shortDate(day);
  }

  /// [day]'s tasks with no hour as the grid draws them: only those put on
  /// it.
  List<AgendaTask> allDayOn(DateTime day) => agenda.allDayOn(day);

  /// Whether [pick] is open in the pane, to be drawn as the open item.
  bool picked(CalendarPick pick) => memory.pagePick == pick;

  /// Opens When for something new on [day], at [minute] or with no time,
  /// Task first with the cursor in its title, under [anchor]; a quiet block
  /// shows where it will land while When is open.
  void addOn(BuildContext context, DateTime day, int? minute, {Rect? anchor}) {
    memory.land((day: day, minute: minute));
    unawaited(
      actions
          .when(
            context,
            WhenForNew(
              day,
              minute,
              onTitle: (title) => memory.landingTitle.value = title,
            ),
            anchor: anchor,
          )
          .whenComplete(() => memory.land(null)),
    );
  }

  /// Whether something new lands on [day], and at [minute] where given.
  bool landsOn(DateTime day, {int? minute}) => switch (memory.landing) {
    (day: final at, minute: final m) => sameDay(at, day) && m == minute,
    null => false,
  };

  void drop(CalendarDrag drag, DateTime day, {int? minute}) =>
      dropOnCalendar(times, drag, day, minute: minute);
}

/// Week or Month with the open item's pane beside it (KAP-1031), on the
/// sidebar's surface, as Day has it right of its divider. In a window too
/// narrow to keep the view's days beside it, the pane lies over the days
/// instead, on whichever side keeps the open item's day in sight, narrowed
/// when neither side would.
class _WithPane extends StatelessWidget {
  const _WithPane(this.args, {required this.labels, required this.child});

  final _ViewArgs args;

  /// The width of the hours' labels left of the days: Week's, or none.
  final double labels;
  final Widget child;

  static const double _width = CalendarDetails.width + 40;

  /// The narrowest the pane gets to keep the open item's day in sight.
  static const double _narrowest = 320;

  /// The least room a day keeps beside the pane.
  static const double _dayRoom = 56;

  /// Where the pane lies over a view [width] wide: its side and width.
  ({bool left, double width}) _over(double width) {
    final day = args.memory.pickDay;
    final column =
        (DateTime(day.year, day.month, day.day).difference(args.from).inHours /
                24)
            .round();
    final full = math.min(_width, width);
    if (column < 0 || !dateOf(day).isBefore(args.to)) {
      return (left: false, width: full);
    }
    final dayWidth = (width - labels) / 7;
    final start = labels + column % 7 * dayWidth;
    final end = start + dayWidth;
    if (end <= width - full) return (left: false, width: full);
    if (start >= full) return (left: true, width: full);
    final right = width - end;
    final room = math.max(right, start);
    if (room < _narrowest) return (left: false, width: full);
    return (left: start > right, width: math.min(room, _width));
  }

  @override
  Widget build(BuildContext context) {
    final pick = args.memory.pagePick;
    if (args.narrow) {
      return _PageTaken(
        args,
        pick: pick,
        day: args.memory.pickDay,
        under: child,
      );
    }
    if (pick == null) return child;
    final palette = context.palette;
    final hairline = AppHairline.of(context);
    final pane = _Pane(args, pick: pick, day: args.memory.pickDay);
    return LayoutBuilder(
      builder: (context, box) {
        Widget framed({required bool over, bool left = false, double? width}) {
          final edge = BorderSide(color: palette.pageBorder, width: hairline);
          return KapyBarGround(
            color: palette.sidebarBackground,
            child: Container(
              key: const ValueKey('calendar-pane'),
              width: width ?? _width,
              decoration: BoxDecoration(
                color: palette.sidebarBackground,
                border: left ? Border(right: edge) : Border(left: edge),
                boxShadow: over
                    ? [
                        BoxShadow(
                          color: palette.shadowAt(0x29),
                          blurRadius: 24,
                          offset: Offset(left ? 4 : -4, 0),
                        ),
                      ]
                    : null,
              ),
              child: pane,
            ),
          );
        }

        if (box.maxWidth - _width < 7 * _dayRoom + labels) {
          final (:left, :width) = _over(box.maxWidth);
          return Stack(
            children: [
              Positioned.fill(child: child),
              Positioned(
                top: 0,
                bottom: 0,
                left: left ? 0 : null,
                right: left ? null : 0,
                child: framed(over: true, left: left, width: width),
              ),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: child),
            framed(over: false),
          ],
        );
      },
    );
  }
}

/// The open item's pane: its Details, under the way back to [day] or to
/// where the item is, which Esc takes too.
class _Pane extends StatelessWidget {
  const _Pane(this.args, {required this.pick, required this.day});

  final _ViewArgs args;
  final CalendarPick pick;
  final DateTime day;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.fromLTRB(
      20,
      18,
      20,
      math.max(24, KapyBarRoom.of(context)),
    ),
    child: _Details(args, pick: pick, day: day),
  );
}

/// The open item's Details, under the way back to [day] or to where the
/// item is.
class _Details extends StatelessWidget {
  const _Details(this.args, {required this.pick, required this.day});

  final _ViewArgs args;
  final CalendarPick pick;
  final DateTime day;

  @override
  Widget build(BuildContext context) => CalendarDetails(
    pick: pick,
    agenda: args.agenda,
    events: args.events,
    source: args.source,
    actions: args.actions,
    now: args.now,
    back: args.backFor(pick, day),
    onBack: () => args.memory.pickOnPage(null),
  );
}

/// The open item's pane over the whole page, in a page of one column
/// (KAP-1051), as Tasks' takes it (KAP-1076).
class _PageTaken extends StatelessWidget {
  const _PageTaken(
    this.args, {
    required this.pick,
    required this.day,
    required this.under,
  });

  final _ViewArgs args;

  /// What the pane shows; with none, the view shows, where it was left.
  final CalendarPick? pick;
  final DateTime day;
  final Widget under;

  @override
  Widget build(BuildContext context) {
    final pick = this.pick;
    return PageTaken(
      paneKey: const ValueKey('calendar-pane'),
      pane: pick == null ? null : _Details(args, pick: pick, day: day),
      under: under,
    );
  }
}

/// An hour's height at the default text.
const double _hour = 46;

/// How much the grid grows with the reader's text: by its blocks' words.
double _gridGrowth(BuildContext context) =>
    calendarGrowth(context, TextRole.label.size);

/// An hour's height: 46 at the default text, and taller with larger text,
/// so the shortest meeting still holds its title's line whole.
double _hourOf(BuildContext context) => _hour * _gridGrowth(context);

/// The hours' labels' column: 70 wide, or wider where the reader's text
/// size makes an hour wider than its room.
double _labelsOf(BuildContext context) {
  final region = CalendarRegion.of(context);
  final style = TextRole.label.inColor(
    const Color(0xFF000000),
    tabular: true,
    touch: false,
  );
  var widest = 0.0;
  for (var hour = 1; hour < 24; hour++) {
    widest = math.max(widest, _widthOf(context, region.hour(hour), style));
  }
  // The time now stands in the same column, in its heavier face.
  for (final hour in [10, 22]) {
    widest = math.max(
      widest,
      _widthOf(
        context,
        region.time(DateTime(2000, 1, 1, hour, 55)),
        style.copyWith(fontVariations: AppWeight.wght(AppWeight.semibold)),
      ),
    );
  }
  return math.max(70, (widest + 8 + 4).ceilToDouble());
}

/// One thing placed on a column of hours.
class _Placed {
  _Placed({required this.start, required this.end, required this.child});

  final int start;
  final int end;
  final Widget child;
  int lane = 0;
  int lanes = 1;
}

/// Sets overlapping things side by side.
void _layLanes(List<_Placed> placed) {
  placed.sort((a, b) => a.start.compareTo(b.start));
  var cluster = <_Placed>[];
  var clusterEnd = -1;
  void close() {
    final lanes = cluster.fold(0, (n, p) => math.max(n, p.lane + 1));
    for (final p in cluster) {
      p.lanes = lanes;
    }
    cluster = [];
  }

  for (final p in placed) {
    if (p.start >= clusterEnd && cluster.isNotEmpty) close();
    final taken = {
      for (final other in cluster)
        if (other.end > p.start) other.lane,
    };
    var lane = 0;
    while (taken.contains(lane)) {
      lane++;
    }
    p.lane = lane;
    cluster.add(p);
    clusterEnd = math.max(clusterEnd, p.end);
  }
  if (cluster.isNotEmpty) close();
}

/// The hours of each of [days], side by side under one run of labels, with
/// the person's items and meetings on them.
class _Hours extends StatefulWidget {
  const _Hours({required this.args, required this.days});

  final _ViewArgs args;
  final List<DateTime> days;

  @override
  State<_Hours> createState() => _HoursState();
}

class _HoursState extends State<_Hours> {
  ScrollController? _scroll;

  /// Whether the days just came to today, by the arrows, Today or a day
  /// picked, so the hours open again as they first did.
  bool _arrived = false;

  bool _hasToday(List<DateTime> days) =>
      days.any((day) => sameDay(day, widget.args.now));

  @override
  void didUpdateWidget(_Hours old) {
    super.didUpdateWidget(old);
    if (!_hasToday(old.days) && _hasToday(widget.days)) _arrived = true;
  }

  @override
  void dispose() {
    _scroll?.dispose();
    super.dispose();
  }

  /// Where the hours open in [height]: at 8, as every day does, unless that
  /// leaves now out of sight on today, as in the evening or in a low window;
  /// then at now, with a little of what came before.
  double _opensAt(double height, double hour, double room) {
    final morning = 8 * hour - 10;
    final now = widget.args.now;
    if (!height.isFinite || !_hasToday(widget.days)) {
      return morning;
    }
    final shown = height - room;
    final at = 10 + (now.hour * 60 + now.minute) * hour / 60;
    final end = math.max(0.0, 24 * hour + 20 + room - height);
    final from = math.min(morning, end);
    if (at >= from && at + 8 <= from + shown) return morning;
    return (at - math.min(hour, shown / 4) - 20).clamp(0.0, end);
  }

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, box) => _grid(context, box.maxHeight));

  Widget _grid(BuildContext context, double height) {
    final palette = context.palette;
    final args = widget.args;
    final region = args.region;
    final line = palette.desk.line;
    final hour = _hourOf(context);
    final grow = _gridGrowth(context);
    final room = KapyBarRoom.of(context);
    final now = args.now;
    final nowShown = _hasToday(widget.days);
    final nowAt = now.hour * 60 + now.minute;
    // The hour whose label the time now would touch gives it the room.
    bool nearNow(int at) =>
        nowShown && (at * 60 - nowAt).abs() / 60 * hour < 15 * grow;
    if (_arrived) {
      _arrived = false;
      final to = _opensAt(height, hour, room);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final scroll = _scroll;
        if (!mounted || scroll == null || !scroll.hasClients) return;
        final position = scroll.position;
        scroll.jumpTo(
          to.clamp(position.minScrollExtent, position.maxScrollExtent),
        );
      });
    }
    return SingleChildScrollView(
      controller: _scroll ??= ScrollController(
        initialScrollOffset: _opensAt(height, hour, room),
      ),
      padding: EdgeInsets.only(bottom: room),
      child: SizedBox(
        height: 24 * hour + 20,
        child: Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: _labelsOf(context),
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    for (var at = 1; at < 24; at++)
                      if (!nearNow(at))
                        Positioned(
                          top: at * hour - 7 * grow,
                          right: 8,
                          child: Text(
                            region.hour(at),
                            style: TextRole.label.inColor(
                              palette.textTertiary,
                              tabular: true,
                              touch: false,
                            ),
                          ),
                        ),
                    if (nowShown)
                      Positioned(
                        key: const ValueKey('calendar-now-time'),
                        top: nowAt / 60 * hour - 7 * grow,
                        right: 8,
                        child: Text(
                          region.time(now),
                          style: TextRole.label.inColor(
                            palette.accentText,
                            weight: AppWeight.semibold,
                            tabular: true,
                            touch: false,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              for (final day in widget.days)
                Expanded(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      border: Border(left: BorderSide(color: line, width: 1)),
                    ),
                    child: _DayColumn(args: args, day: day),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DayColumn extends StatelessWidget {
  const _DayColumn({required this.args, required this.day});

  final _ViewArgs args;
  final DateTime day;

  int _minuteAt(double y, double hour) =>
      ((y / hour * 60) / 15).floor().clamp(0, 24 * 4 - 1) * 15;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final region = args.region;
    final hour = _hourOf(context);
    final grow = _gridGrowth(context);
    final placed = <_Placed>[];
    (int, int) minutesOf(CalendarEvent event) {
      final start = eventStart(event);
      final end = eventEnd(event);
      final from = sameDay(start, day) ? start.hour * 60 + start.minute : 0;
      final to = sameDay(end, day) ? end.hour * 60 + end.minute : 24 * 60;
      return (from, math.max(to, from + 26));
    }

    for (final event in args.eventsOn(day)) {
      if (event.allDay) continue;
      final end = eventEnd(event);
      final (from, to) = minutesOf(event);
      final source = args.source;
      final changes =
          source != null && source.changesEvents && !source.isChanging(event);
      final waiting = source?.lookOf(event) == CalendarLook.waiting;
      Widget meeting(ValueChanged<Offset>? onMenu) => _GridMeeting(
        event: event,
        color: eventColor(source, event),
        region: region,
        past: !end.isAfter(args.now),
        whole: args.memory.view == CalendarView.day,
        notes: [
          for (final note in args.agenda.notesOfMeeting(event)) note.note.name,
        ],
        onTap: () => args.open(day, MeetingPick(event)),
        onMenu: onMenu,
      );
      placed.add(
        _Placed(
          start: from,
          end: to,
          child: waiting
              ? Opacity(opacity: calendarWaitingFade, child: meeting(null))
              : changes
              ? _MovableMeeting(
                  source: source,
                  event: event,
                  day: day,
                  hour: hour,
                  open: () => args.open(day, MeetingPick(event)),
                  builder: meeting,
                )
              : meeting(null),
        ),
      );
    }
    for (final task in args.agenda.timedTasksOn(day)) {
      final minute = task.time!.minute;
      placed.add(
        _Placed(
          start: minute,
          end: minute + 30,
          child: CalendarDraggable(
            drag: TaskDrag(task),
            label: task.words,
            child: _GridTask(
              task: task,
              actions: args.actions,
              region: args.region,
              now: args.now,
              selected: args.picked(TaskPick(task.id)),
              onTap: () => args.open(day, TaskPick(task.id)),
            ),
          ),
        ),
      );
    }
    for (final note in args.agenda.timedNotesOn(day)) {
      final minute = note.time!.minute;
      placed.add(
        _Placed(
          start: minute,
          end: minute + 30,
          child: CalendarDraggable(
            drag: NoteDrag(note),
            label: note.note.name,
            child: _GridNote(
              note: note,
              onTap: () => args.open(day, NotePick(note.note.id)),
            ),
          ),
        ),
      );
    }
    _layLanes(placed);
    final today = sameDay(day, args.now);
    final nowShown = args.days.any((day) => sameDay(day, args.now));
    final nowAt = args.now.hour * 60 + args.now.minute;

    return DragTarget<CalendarDrag>(
      key: ValueKey('calendar-hours-${day.toIso8601String()}'),
      onMove: (details) {
        final box = context.findRenderObject() as RenderBox?;
        if (box == null) return;
        final y = box.globalToLocal(details.offset).dy;
        CalendarDraggable._over(day, _minuteAt(y, hour));
      },
      onAcceptWithDetails: (details) {
        final box = context.findRenderObject() as RenderBox?;
        if (box == null) return;
        final minute = _minuteAt(box.globalToLocal(details.offset).dy, hour);
        switch ((details.data, args.source)) {
          case (MeetingDrag(:final event, :final from?), final source?)
              when event.allDay:
            moveCalendarEvent(
              context,
              source,
              event,
              day.difference(DateTime(from.year, from.month, from.day)),
            );
          case (MeetingDrag(:final event, :final from?), final source?):
            moveCalendarEvent(
              context,
              source,
              event,
              DateTime(
                day.year,
                day.month,
                day.day,
                0,
                minute,
              ).difference(from),
            );
          case (final drag, _):
            args.drop(drag, day, minute: minute);
        }
        Haptics.dropped();
      },
      builder: (context, candidates, _) => LayoutBuilder(
        builder: (context, box) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) {
            final minute = _minuteAt(details.localPosition.dy, hour) ~/ 60 * 60;
            final global = details.globalPosition;
            args.addOn(
              context,
              day,
              minute,
              anchor: Rect.fromLTWH(global.dx, global.dy, 1, 1),
            );
          },
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              for (var at = 0; at <= 24; at++)
                Positioned(
                  top: at * hour,
                  left: 0,
                  right: 0,
                  child: Container(height: 1, color: palette.desk.line),
                ),
              if (candidates.isNotEmpty)
                Positioned.fill(
                  child: ColoredBox(color: palette.hover.withAlpha(0x80)),
                ),
              if (args.memory.landing case (
                day: final at,
                minute: final minute?,
              ) when sameDay(at, day))
                Positioned(
                  top: minute / 60 * hour + 1,
                  left: 3,
                  right: 3,
                  height: hour - 3,
                  child: CalendarLanding(
                    title: args.memory.landingTitle,
                    time: region.minute(minute),
                  ),
                ),
              // Now, under what is on the hours: the dot and line on
              // today, a faint line across the rest of the days.
              if (today)
                Positioned(
                  key: const ValueKey('calendar-page-now'),
                  top: nowAt / 60 * hour - 3.5,
                  left: -3.5,
                  right: 0,
                  child: Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: palette.accent,
                          shape: BoxShape.circle,
                        ),
                      ),
                      Expanded(
                        child: Container(height: 1.5, color: palette.accent),
                      ),
                    ],
                  ),
                )
              else if (nowShown)
                Positioned(
                  key: ValueKey('calendar-page-now-faint-${day.day}'),
                  top: nowAt / 60 * hour - 0.5,
                  left: 0,
                  right: 0,
                  child: Container(
                    height: 1,
                    color: palette.accent.withAlpha(0x59),
                  ),
                ),
              for (final was in args.wasOn(day))
                if (!was.allDay)
                  if (minutesOf(was) case (final from, final to))
                    Positioned(
                      top: from / 60 * hour + 1,
                      height: math.max(20 * grow, (to - from) / 60 * hour - 2),
                      left: 3,
                      right: 3,
                      child: CalendarWasOutline(
                        key: ValueKey('calendar-meeting-was-${was.key}'),
                        color: eventColor(args.source, was),
                        radius: 6,
                      ),
                    ),
              for (final p in placed)
                Positioned(
                  top: p.start / 60 * hour + 1,
                  height: math.max(
                    20 * grow,
                    (p.end - p.start) / 60 * hour - 2,
                  ),
                  left: 3 + (box.maxWidth - 6) / p.lanes * p.lane,
                  width: (box.maxWidth - 6) / p.lanes - (p.lanes > 1 ? 2 : 0),
                  child: p.child,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A meeting on the hours, where the build changes events: carried to
/// another time (after a long press on a touch screen), its bottom edge
/// drawn longer or shorter by its bar, and its menu. Each change snaps to a
/// quarter hour and goes through [changeCalendarEvent].
class _MovableMeeting extends StatefulWidget {
  const _MovableMeeting({
    required this.source,
    required this.event,
    required this.day,
    required this.hour,
    required this.open,
    required this.builder,
  });

  final CalendarSource source;
  final CalendarEvent event;
  final DateTime day;
  final double hour;
  final VoidCallback open;

  /// The meeting itself, with its menu where a pointer opens it.
  final Widget Function(ValueChanged<Offset>? onMenu) builder;

  @override
  State<_MovableMeeting> createState() => _MovableMeetingState();
}

class _MovableMeetingState extends State<_MovableMeeting> {
  late MeetingDrag _drag = MeetingDrag(widget.event);
  Offset? _down;
  double? _stretch;
  bool _hover = false;

  @override
  void didUpdateWidget(_MovableMeeting old) {
    super.didUpdateWidget(old);
    if (old.event != widget.event) _drag = MeetingDrag(widget.event);
  }

  void _menu(Offset at) => showCalendarEventMenu(
    context,
    widget.source,
    widget.event,
    at,
    change: widget.open,
  );

  /// The quarter hour under [dy], from the top of the meeting.
  DateTime _at(double dy) {
    final start = eventStart(widget.event);
    final minute = start.hour * 60 + start.minute + dy / widget.hour * 60;
    final day = widget.day;
    return DateTime(day.year, day.month, day.day, 0, minute ~/ 15 * 15);
  }

  void _resized() {
    final stretch = _stretch ?? 0;
    setState(() => _stretch = null);
    final minutes = (stretch / widget.hour * 60).round();
    if (minutes == 0) return;
    resizeCalendarEvent(
      context,
      widget.source,
      widget.event,
      eventEnd(widget.event).add(Duration(minutes: minutes)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final event = widget.event;
    final touch = AppPlatform.isMobile;
    final meeting = widget.builder(touch ? null : _menu);
    if (!sameDay(eventStart(event), widget.day)) return meeting;
    final ends = sameDay(eventEnd(event), widget.day);
    final palette = context.palette;
    final stretch = _stretch ?? 0;
    final carried = Listener(
      onPointerDown: (down) {
        _down = down.position;
        _drag.from = _at(down.localPosition.dy);
      },
      child: CalendarDraggable(
        drag: _drag,
        label: event.title,
        onDragEnd: touch
            ? (end) {
                final down = _down;
                if (down != null && (end.offset - down).distance < 8) {
                  _menu(down);
                }
              }
            : null,
        child: meeting,
      ),
    );
    if (!ends || copyToChange(event) == null) return carried;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: LayoutBuilder(
        builder: (context, box) {
          final height = math.max(widget.hour / 4, box.maxHeight + stretch);
          return Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: height,
                child: carried,
              ),
              Positioned(
                key: ValueKey('calendar-meeting-edge-${event.key}'),
                left: 0,
                right: 0,
                top: height - 5,
                height: 8,
                child: MouseRegion(
                  cursor: SystemMouseCursors.resizeUpDown,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onVerticalDragStart: (_) => setState(() => _stretch = 0),
                    onVerticalDragUpdate: (update) => setState(
                      () => _stretch = (_stretch ?? 0) + update.delta.dy,
                    ),
                    onVerticalDragEnd: (_) => _resized(),
                    onVerticalDragCancel: () => setState(() => _stretch = null),
                    child: Center(
                      child: AnimatedOpacity(
                        opacity: _hover || _stretch != null ? 1 : 0,
                        duration: const Duration(milliseconds: 120),
                        child: Container(
                          width: 20,
                          height: 3,
                          decoration: BoxDecoration(
                            color: palette.textSecondary.withAlpha(0x99),
                            borderRadius: BorderRadius.circular(1.5),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _GridMeeting extends StatelessWidget {
  const _GridMeeting({
    required this.event,
    required this.color,
    required this.region,
    required this.past,
    required this.onTap,
    this.whole = false,
    this.notes = const [],
    this.onMenu,
  });

  final CalendarEvent event;
  final Color color;
  final CalendarRegion region;
  final bool past;
  final VoidCallback onTap;

  /// Its menu at a point, where the build changes events.
  final ValueChanged<Offset>? onMenu;

  /// Day's: its whole time, start to end, with the place after it on the
  /// same line while they fit.
  final bool whole;

  /// The titles of the notes made from it: a note mark after its title
  /// (V03), naming them on hover.
  final List<String> notes;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ink = eventInk(color, palette, past: past);
    final place = eventPlace(event);
    return CalendarTap(
      key: ValueKey('calendar-meeting-${event.key}'),
      onTap: onTap,
      onMenu: onMenu,
      label: event.title,
      radius: 6,
      hover: false,
      child: LayoutBuilder(
        builder: (context, box) {
          final line = _blockLine * calendarGrowth(context, _blockSize);
          final title = _blockStyle(ink, weight: AppWeight.semibold);
          final sub = _blockStyle(ink, tabular: true);
          final room = math.max(
            1,
            ((box.maxHeight - 10 + 1) / (line + 1)).floor(),
          );
          // In the narrowest lane the gaps give way before the words.
          final gap = math.min(6.0, math.max(0.0, (box.maxWidth - 3) / 4));
          final wordsWidth = box.maxWidth - 3 * gap - 3;
          // The title wraps before it's cut; under it, where there's room,
          // the time, then the place on a line of its own or after the time.
          final roomy = box.maxWidth >= _gridRoomy;
          final titleLines = math.min(
            room,
            calendarWholeLines(
              context,
              event.title,
              title,
              wordsWidth - (notes.isEmpty ? 0 : 15),
            ),
          );
          final rest = roomy ? room - titleLines : 0;
          final time = whole
              ? region.span(eventStart(event), eventEnd(event))
              : region.time(eventStart(event));
          final together = place == null ? time : '$time · $place';
          final oneLine =
              rest == 1 ||
              (whole && calendarLines(context, together, sub, wordsWidth) == 1);
          final subLines = [
            if (rest >= 1) oneLine ? together : time,
            if (rest >= 2 && !oneLine) ?place,
          ];
          final used = (titleLines + subLines.length) * (line + 1) - 1;
          final top = ((box.maxHeight - used) / 2).clamp(0.0, 8.0);
          final inset = math.min(5.0, box.maxHeight / 5);
          return Container(
            decoration: BoxDecoration(
              color: eventFill(color, palette, past: past),
              borderRadius: BorderRadius.circular(6),
            ),
            clipBehavior: Clip.antiAlias,
            padding: EdgeInsets.symmetric(horizontal: gap),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: gap,
              children: [
                Padding(
                  padding: EdgeInsets.symmetric(vertical: inset),
                  child: Container(
                    width: math.min(3, box.maxWidth),
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(top: top),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 1,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          spacing: 4,
                          children: [
                            Flexible(
                              child: Text(
                                event.title,
                                maxLines: titleLines,
                                overflow: TextOverflow.ellipsis,
                                style: title,
                              ),
                            ),
                            if (notes.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 3),
                                child: Tooltip(
                                  message: notes.join('\n'),
                                  child: KapyIcon(
                                    KapyIcons.noteOutlined,
                                    key: ValueKey(
                                      'calendar-meeting-notes-${event.key}',
                                    ),
                                    size: 11,
                                    color: ink,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        for (final words in subLines)
                          Text(
                            words,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: sub,
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// A block's words on the grid and in All day: 13 on a 16 line; a
/// month's lines take 17.
const double _blockSize = 13;
const double _blockLine = 16;
const double _monthLine = 17;

TextStyle _blockStyle(
  Color color, {
  double weight = AppWeight.regular,
  bool tabular = false,
}) => chromeStyle(
  size: _blockSize,
  line: _blockLine,
  weight: weight,
  color: color,
  tabular: tabular,
);

/// Narrower than this, a block on the grid shows its words alone, and its
/// hour reads from where it sits.
const double _gridRoomy = 120;

/// With less room inside it than this, as in a day under 96 px (less the
/// day's 6 and the block's 8 of padding), a task's block gives its
/// circle's room to its words; the menu and the pane still tick it.
const double _circleRoom = 82;

/// A task on the grid (KAP-1031): a chip on the page's ground with a thin
/// line, its box and its words, tinted orange with a ring while it's open
/// in the pane; in All day, [bareIn], its box and its words alone, on two
/// lines where they need them. Its time and marks follow only where the
/// words still fit whole: they go before the words are cut, then the
/// circle in the narrowest column. A time gone by with the task still open
/// reads in the danger colour; a done task fades.
class _GridTask extends StatelessWidget {
  const _GridTask({
    required this.task,
    required this.actions,
    required this.region,
    required this.now,
    required this.selected,
    required this.onTap,
    this.bareIn,
  });

  final AgendaTask task;
  final CalendarActions actions;
  final CalendarRegion region;
  final DateTime now;
  final bool selected;
  final VoidCallback onTap;

  /// In All day: how wide its day is, for it stands bare there.
  final double? bareIn;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final time = task.time;
    final late =
        time != null && !task.done && calendarTimeStart(time).isBefore(now);
    final hairline = AppHairline.of(context);
    final bare = bareIn != null;
    final words = taskWordsStyle(
      palette,
      done: task.done,
      ahead: task.ahead,
      size: (_blockSize, _blockLine),
      weight: AppWeight.medium,
    );
    final timeStyle = chromeStyle(
      size: _blockSize,
      line: _blockLine,
      weight: AppWeight.regular,
      color: late ? palette.dangerText : palette.textTertiary,
      tabular: true,
    );
    final ground = selected
        ? Color.alphaBlend(
            palette.accentFill.withAlpha(0x2E),
            palette.editorBackground,
          )
        : palette.editorBackground;
    return Align(
      alignment: Alignment.topLeft,
      child: Opacity(
        opacity: task.done ? 0.7 : 1,
        child: CalendarTap(
          key: ValueKey('calendar-task-${task.id}'),
          onTap: onTap,
          onMenu: switch (actions.taskMenu) {
            final menu? => (at) => menu(context, task, at, open: onTap),
            null => null,
          },
          label: task.words,
          radius: 6,
          child: Container(
            key: selected ? const ValueKey('calendar-task-selected') : null,
            height: bare ? null : 20 * calendarGrowth(context, _blockSize),
            padding: EdgeInsets.only(
              left: 3,
              right: 6,
              top: bare ? 2 : 0,
              bottom: bare ? 2 : 0,
            ),
            decoration: bare && !selected
                ? null
                : BoxDecoration(
                    color: ground,
                    borderRadius: BorderRadius.circular(6),
                    border: selected
                        ? Border.all(color: palette.accentFill, width: 1.5)
                        : Border.all(
                            color: Color.lerp(
                              palette.separator,
                              palette.checkboxBorder,
                              0.5,
                            )!,
                            width: math.max(1, hairline),
                          ),
                  ),
            child: switch (bareIn) {
              final width? => _row(context, width, words, timeStyle, late),
              null => LayoutBuilder(
                builder: (context, box) =>
                    _row(context, box.maxWidth, words, timeStyle, late),
              ),
            },
          ),
        ),
      ),
    );
  }

  Widget _row(
    BuildContext context,
    double width,
    TextStyle words,
    TextStyle timeStyle,
    bool late,
  ) {
    final palette = context.palette;
    final time = task.time;
    final bare = bareIn != null;
    final circle = width >= _circleRoom;
    final marks = [
      if (time != null && time.alert)
        ReminderBell(size: _blockSize, color: late ? palette.dangerText : null),
      if (task.repeat case final rule?)
        RepeatMark(rule: rule, color: palette.textTertiary),
    ];
    final hour = time == null ? null : region.minute(time.minute);
    // What the words leave: the time goes first, then the marks.
    final left =
        width - (circle ? 23 : 0) - _widthOf(context, task.words, words);
    final markWidth = marks.length * (_blockSize + 6);
    final hourWidth = hour == null
        ? 0.0
        : _widthOf(context, hour, timeStyle) + 6;
    final withMarks = !bare && left >= markWidth;
    final withHour = !bare && hour != null && left >= markWidth + hourWidth;
    return Row(
      crossAxisAlignment: bare
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        if (circle) ...[
          CalendarTick(task: task, onChanged: actions.setDone),
          const SizedBox(width: 3),
        ],
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(top: bare ? 2 : 0),
            child: Text(
              task.words,
              maxLines:
                  bare &&
                      calendarWholeLines(
                            context,
                            task.words,
                            words,
                            width - (circle ? 23 : 0),
                          ) >
                          1
                  ? 2
                  : 1,
              overflow: TextOverflow.ellipsis,
              style: words,
            ),
          ),
        ),
        if (withMarks)
          for (final mark in marks) ...[const SizedBox(width: 6), mark],
        if (withHour) ...[
          const SizedBox(width: 6),
          Text(hour, style: timeStyle),
        ],
      ],
    );
  }
}

class _GridNote extends StatelessWidget {
  const _GridNote({required this.note, required this.onTap});

  final AgendaNote note;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Align(
      alignment: Alignment.topLeft,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          CalendarTap(
            key: ValueKey('calendar-note-${note.note.id}'),
            onTap: onTap,
            label: note.note.name,
            radius: 6,
            child: Container(
              height: 20 * _gridGrowth(context),
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: palette.trackBackground,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                spacing: 5,
                children: [
                  KapyIcon(
                    KapyIcons.noteOutlined,
                    size: 11,
                    color: palette.textSecondary,
                  ),
                  Expanded(
                    child: Text(
                      note.note.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextRole.label.inColor(
                        palette.textPrimary,
                        weight: AppWeight.medium,
                        line: 15,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (note.reminds)
            const Positioned(left: -7, top: -7, child: ReminderPin()),
        ],
      ),
    );
  }
}

/// Picks up a task or a note for dropping on the page's hours. The pointer
/// becomes a hand over it. A repeating task's date ahead or tick isn't
/// picked up, as no drop could move it: the task moves from its own row.
class CalendarDraggable extends StatelessWidget {
  const CalendarDraggable({
    super.key,
    required this.drag,
    required this.label,
    required this.child,
    this.onDragEnd,
  });

  final CalendarDrag drag;
  final String label;
  final Widget child;

  /// Where it was let go: a meeting held still on a touch screen opens its
  /// menu.
  final DragEndCallback? onDragEnd;

  /// What is being carried, from its pick-up until the pointer lets go, so
  /// a sidebar lying over the page can step aside for the page's hours
  /// under it, as To plan's in a narrow window does.
  static final ValueListenable<CalendarDrag?> carrying = _carrying;
  static final _carrying = ValueNotifier<CalendarDrag?>(null);

  /// Notes [drag] as carried until the pointer that holds it lets go, which
  /// still comes once the row it was picked up from has gone.
  static void _carry(CalendarDrag drag) {
    _carrying.value = drag;
    final router = GestureBinding.instance.pointerRouter;
    void letGo(PointerEvent event) {
      if (event is! PointerUpEvent && event is! PointerCancelEvent) return;
      router.removeGlobalRoute(letGo);
      if (identical(_carrying.value, drag)) _carrying.value = null;
    }

    router.addGlobalRoute(letGo);
  }

  @override
  Widget build(BuildContext context) {
    if (drag case TaskDrag(:final task) when task.kind != AgendaTaskKind.live) {
      return child;
    }
    final palette = context.palette;
    final feedback = Material(
      color: Colors.transparent,
      child: Transform.translate(
        offset: const Offset(-12, -12),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 240),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: palette.cardBackground,
            borderRadius: BorderRadius.circular(AppRadii.control),
            boxShadow: [
              BoxShadow(
                color: palette.shadowAt(0x59),
                offset: const Offset(0, 4),
                blurRadius: 12,
              ),
            ],
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextRole.secondary.inColor(
              palette.textPrimary,
              weight: AppWeight.medium,
              touch: false,
            ),
          ),
        ),
      ),
    );
    final faded = Opacity(opacity: 0.4, child: child);
    // A meeting on a touch screen moves after a long press, so a swipe
    // still scrolls the hours.
    if (drag is MeetingDrag && AppPlatform.isMobile) {
      return LongPressDraggable<CalendarDrag>(
        data: drag,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        onDragStarted: () => _carry(drag),
        onDragEnd: (details) {
          _slot = null;
          onDragEnd?.call(details);
        },
        feedback: feedback,
        childWhenDragging: faded,
        child: child,
      );
    }
    return MouseRegion(
      cursor: SystemMouseCursors.grab,
      child: Draggable<CalendarDrag>(
        data: drag,
        dragAnchorStrategy: pointerDragAnchorStrategy,
        onDragStarted: () => _carry(drag),
        feedback: feedback,
        childWhenDragging: faded,
        onDragEnd: (details) {
          _slot = null;
          onDragEnd?.call(details);
        },
        child: child,
      ),
    );
  }

  /// Where the carried item would land: a day, and a quarter hour on it or
  /// null for All day. Reaching a new one is felt once.
  static (DateTime, int?)? _slot;

  static void _over(DateTime day, int? minute) {
    if (_slot == (day, minute)) return;
    _slot = (day, minute);
    Haptics.movedOver();
  }
}

/// The All day strip over the hours: the day's all-day meetings, and where
/// a task or note dropped loses its time.
class _AllDay extends StatelessWidget {
  const _AllDay({required this.args, required this.days});

  final _ViewArgs args;
  final List<DateTime> days;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      // As tall as an all-day meeting's bar from the first, so the grid
      // keeps its place as the calendars' meetings arrive.
      constraints: BoxConstraints(
        minHeight: 28 * calendarGrowth(context, _blockSize) + 8,
      ),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: palette.desk.line)),
      ),
      child: LayoutBuilder(
        builder: (context, box) => _row(
          context,
          (box.maxWidth - _labelsOf(context)) / days.length - 6,
        ),
      ),
    );
  }

  /// The row, each day [dayWidth] wide inside its padding.
  Widget _row(BuildContext context, double dayWidth) {
    final palette = context.palette;
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: _labelsOf(context),
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Align(
                alignment: Alignment.centerRight,
                child: Text(
                  'All day',
                  style: TextRole.label.inColor(
                    palette.textSecondary,
                    touch: false,
                  ),
                ),
              ),
            ),
          ),
          for (final day in days)
            Expanded(
              child: DragTarget<CalendarDrag>(
                key: ValueKey('calendar-all-day-${day.toIso8601String()}'),
                onMove: (_) => CalendarDraggable._over(day, null),
                onAcceptWithDetails: (details) {
                  switch ((details.data, args.actions.taskOnDay)) {
                    case (TaskDrag(:final task), final onDay?):
                      onDay(context, task, day);
                    case (MeetingDrag(:final event, :final from?), _)
                        when event.allDay && args.source != null:
                      moveCalendarEvent(
                        context,
                        args.source!,
                        event,
                        day.difference(
                          DateTime(from.year, from.month, from.day),
                        ),
                      );
                    default:
                      args.drop(details.data, day);
                  }
                  Haptics.dropped();
                },
                // A click on what's empty, or Enter, adds on the day with no
                // time.
                builder: (context, candidates, _) => CalendarTap(
                  key: ValueKey(
                    'calendar-all-day-add-${day.toIso8601String()}',
                  ),
                  onTap: () => args.addOn(
                    context,
                    day,
                    null,
                    anchor: globalRectOf(context),
                  ),
                  label: 'Add on ${longDate(day)}',
                  radius: 0,
                  hover: false,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 3,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: candidates.isEmpty
                          ? null
                          : palette.hover.withAlpha(0x80),
                      border: Border(
                        left: BorderSide(color: palette.desk.line),
                      ),
                    ),
                    child: Column(
                      spacing: 3,
                      children: [
                        for (final was in args.wasOn(day))
                          if (was.allDay)
                            CalendarWasOutline(
                              key: ValueKey('calendar-meeting-was-${was.key}'),
                              color: eventColor(args.source, was),
                              radius: 7,
                              child: _AllDayBar(
                                event: was,
                                color: eventColor(args.source, was),
                                onTap: () {},
                              ),
                            ),
                        for (final event in args.eventsOn(day))
                          if (event.allDay)
                            if (args.source?.lookOf(event)
                                case CalendarLook.waiting)
                              Opacity(
                                opacity: calendarWaitingFade,
                                child: _AllDayBar(
                                  event: event,
                                  color: eventColor(args.source, event),
                                  onTap: () =>
                                      args.open(day, MeetingPick(event)),
                                ),
                              )
                            else if (args.source case final source?
                                when source.changesEvents &&
                                    !source.isChanging(event))
                              CalendarDraggable(
                                drag: MeetingDrag(event)..from = day,
                                label: event.title,
                                child: _AllDayBar(
                                  event: event,
                                  color: eventColor(source, event),
                                  onTap: () =>
                                      args.open(day, MeetingPick(event)),
                                ),
                              )
                            else
                              _AllDayBar(
                                event: event,
                                color: eventColor(args.source, event),
                                onTap: () => args.open(day, MeetingPick(event)),
                              ),
                        for (final task in args.allDayOn(day))
                          CalendarDraggable(
                            drag: TaskDrag(task),
                            label: task.words,
                            child: _GridTask(
                              task: task,
                              actions: args.actions,
                              region: args.region,
                              now: args.now,
                              selected: args.picked(TaskPick(task.id)),
                              onTap: () => args.open(day, TaskPick(task.id)),
                              bareIn: dayWidth,
                            ),
                          ),
                        if (args.landsOn(day))
                          CalendarLanding(
                            title: args.memory.landingTitle,
                            height: 28 * calendarGrowth(context, _blockSize),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Where something new made by a click will land while When is open for
/// it: a dashed chip with its title as it's typed, "New task" until then,
/// and on the hours the time under it.
class CalendarLanding extends StatelessWidget {
  const CalendarLanding({
    super.key,
    required this.title,
    this.time,
    this.height,
  });

  /// What's typed so far; "New task" until something is.
  final ValueListenable<String> title;

  /// The hour it lands at, under its title, where it lands on one.
  final String? time;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final line = _blockLine * calendarGrowth(context, _blockSize);
    return ExcludeSemantics(
      child: CustomPaint(
        key: const ValueKey('calendar-landing'),
        foregroundPainter: _DashedEdge(color: palette.textTertiary, radius: 6),
        child: Container(
          height: height,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: palette.trackBackground,
            borderRadius: BorderRadius.circular(6),
          ),
          child: LayoutBuilder(
            builder: (context, box) {
              final room = box.hasBoundedHeight
                  ? ((box.maxHeight - 2) / line).floor()
                  : 2;
              return ValueListenableBuilder(
                valueListenable: title,
                builder: (context, typed, _) {
                  final words = typed.trim();
                  return Row(
                    crossAxisAlignment: time != null && room > 1
                        ? CrossAxisAlignment.start
                        : CrossAxisAlignment.center,
                    spacing: 6,
                    children: [
                      Padding(
                        padding: EdgeInsets.only(
                          top: time != null && room > 1 ? 6 : 0,
                        ),
                        child: Container(
                          width: 11,
                          height: 11,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: palette.checkboxBorder),
                          ),
                        ),
                      ),
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.only(
                            top: time != null && room > 1 ? 4 : 0,
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                words.isEmpty ? 'New task' : words,
                                key: const ValueKey('calendar-landing-title'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: _blockStyle(
                                  words.isEmpty
                                      ? palette.textSecondary
                                      : palette.textPrimary,
                                  weight: AppWeight.medium,
                                ),
                              ),
                              if (time case final time? when room > 1)
                                Text(
                                  time,
                                  maxLines: 1,
                                  style: _blockStyle(
                                    palette.textSecondary,
                                    tabular: true,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                },
              );
            },
          ),
        ),
      ),
    );
  }
}

/// A dashed edge round a box with [radius] corners: where something not
/// made yet will be.
class _DashedEdge extends CustomPainter {
  const _DashedEdge({required this.color, required this.radius});

  final Color color;
  final double radius;

  static const double _dash = 4;
  static const double _gap = 3;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final edge = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(0.6),
          Radius.circular(radius),
        ),
      );
    for (final metric in edge.computeMetrics()) {
      for (var at = 0.0; at < metric.length; at += _dash + _gap) {
        canvas.drawPath(metric.extractPath(at, at + _dash), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedEdge old) =>
      old.color != color || old.radius != radius;
}

class _AllDayBar extends StatelessWidget {
  const _AllDayBar({
    required this.event,
    required this.color,
    required this.onTap,
  });

  final CalendarEvent event;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final height = 28 * calendarGrowth(context, _blockSize);
    return CalendarTap(
      key: ValueKey('calendar-meeting-${event.key}'),
      onTap: onTap,
      label: event.title,
      radius: 7,
      hover: false,
      child: Container(
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 5),
        decoration: BoxDecoration(
          color: eventFill(color, palette),
          borderRadius: BorderRadius.circular(7),
        ),
        child: Row(
          spacing: 5,
          children: [
            Container(
              width: 3,
              height: height - 10,
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Expanded(
              child: Text(
                event.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _blockStyle(
                  eventInk(color, palette),
                  weight: AppWeight.semibold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Day (V03): the hours on the left, and on the right the day's tasks and
/// notes, or a meeting's Details (V04), with a divider the window keeps.
class _DayView extends StatelessWidget {
  const _DayView(this.args);

  final _ViewArgs args;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final day = args.from;
    final pick = args.memory.pagePick;
    if (args.narrow) {
      return _PageTaken(
        args,
        pick: pick,
        day: day,
        under: _DayColumnList(args: args, day: day),
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final left = box.maxWidth * args.memory.divider;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: left,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _AllDay(args: args, days: [day]),
                  Expanded(
                    child: _Hours(args: args, days: [day]),
                  ),
                ],
              ),
            ),
            _Divider(
              onDrag: (dx) =>
                  args.memory.setDivider((left + dx) / box.maxWidth),
              onStep: (by) =>
                  args.memory.setDivider(args.memory.divider + by * 0.05),
            ),
            Expanded(
              child: KapyBarGround(
                color: palette.sidebarBackground,
                child: ColoredBox(
                  color: palette.sidebarBackground,
                  child: SingleChildScrollView(
                    padding: EdgeInsets.fromLTRB(
                      20,
                      18,
                      20,
                      math.max(24, KapyBarRoom.of(context)),
                    ),
                    child: pick == null
                        ? _DayLists(args: args, day: day)
                        : CalendarDetails(
                            pick: pick,
                            agenda: args.agenda,
                            events: args.events,
                            source: args.source,
                            actions: args.actions,
                            now: args.now,
                            back: args.backFor(pick, day),
                            onBack: () => args.memory.pickOnPage(null),
                          ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Day in a page of one column (KAP-1051): the day as one list, the
/// phone's, with every hour in it, so a name has the page's width and wraps
/// rather than being cut. What's dragged drops on any hour or on All day as
/// on the grid, a click on an empty hour adds there, and a meeting, task or
/// note with a time opens its pane over the page.
class _DayColumnList extends StatelessWidget {
  const _DayColumnList({required this.args, required this.day});

  final _ViewArgs args;
  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final foot = math.max(24.0, KapyBarRoom.of(context));
    final hint = _PlanHint.on(args, day);
    final list = CalendarDay(
      key: ValueKey('calendar-day-list-${day.toIso8601String()}'),
      day: day,
      now: args.now,
      events: args.eventsOn(day),
      source: args.source,
      agenda: args.agenda,
      actions: args.actions,
      intro: null,
      style: CalendarDayStyle.page,
      bottom: hint ? 16 : foot,
      onPick: (pick) {
        if (pick != null) args.open(day, pick);
      },
      plan: CalendarDayPlan(
        drop: (context, drag, minute) =>
            switch ((drag, minute, args.actions.taskOnDay)) {
              (MeetingDrag(:final event, :final from?), final minute?, _)
                  when args.source != null =>
                moveCalendarEvent(
                  context,
                  args.source!,
                  event,
                  DateTime(
                    day.year,
                    day.month,
                    day.day,
                    0,
                    minute + from.minute,
                  ).difference(from),
                ),
              (TaskDrag(:final task), null, final onDay?) => onDay(
                context,
                task,
                day,
              ),
              _ => args.drop(drag, day, minute: minute),
            },
        add: (context, minute, anchor) =>
            args.actions.when(context, WhenForNew(day, minute), anchor: anchor),
      ),
    );
    if (!hint) return list;
    // Under the hours, where the list opens part way down the day.
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: list),
        DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: palette.pageBorder,
                width: AppHairline.of(context),
              ),
            ),
          ),
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, 14, 20, foot),
            child: _PlanHint(nothing: args.eventsOn(day).isEmpty),
          ),
        ),
      ],
    );
  }
}

/// Day's divider: a hairline with a handle that drags, and that the arrow
/// keys move once it has the focus.
class _Divider extends StatefulWidget {
  const _Divider({required this.onDrag, required this.onStep});

  final ValueChanged<double> onDrag;
  final ValueChanged<int> onStep;

  @override
  State<_Divider> createState() => _DividerState();
}

class _DividerState extends State<_Divider> {
  bool _lit = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      label: 'Divider',
      hint: 'Drag to resize',
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.resizeLeftRight,
        onShowHoverHighlight: (on) => setState(() => _lit = on),
        onShowFocusHighlight: (on) => setState(() => _lit = on),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.arrowLeft): _StepIntent(-1),
          SingleActivator(LogicalKeyboardKey.arrowRight): _StepIntent(1),
        },
        actions: {
          _StepIntent: CallbackAction<_StepIntent>(
            onInvoke: (intent) {
              widget.onStep(intent.by);
              return null;
            },
          ),
        },
        child: GestureDetector(
          key: const ValueKey('calendar-day-divider'),
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: (details) => widget.onDrag(details.delta.dx),
          child: SizedBox(
            width: 9,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned(
                  top: 0,
                  bottom: 0,
                  child: Container(width: 1, color: palette.separator),
                ),
                Container(
                  width: 4,
                  height: 36,
                  decoration: BoxDecoration(
                    color: _lit
                        ? palette.textTertiary
                        : palette.selectedBackground,
                    borderRadius: BorderRadius.circular(AppRadii.pill),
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

class _StepIntent extends Intent {
  const _StepIntent(this.by);
  final int by;
}

/// A day with no task or note on it, as Day's list says so: what to drag
/// onto it, and from where.
class _PlanHint extends StatelessWidget {
  const _PlanHint({required this.nothing});

  /// Whether nothing at all is on the day, meetings included, so it says
  /// so; else it only says what to drag.
  final bool nothing;

  /// Whether [day] has no task and no note to list, as [_DayLists] lists
  /// them.
  static bool on(_ViewArgs args, DateTime day) =>
      args.agenda.allDayOn(day).isEmpty &&
      (!sameDay(day, args.now) || args.agenda.anytimeOn(day).isEmpty) &&
      args.agenda.timedTasksOn(day).isEmpty &&
      args.agenda.timedNotesOn(day).isEmpty &&
      args.agenda.notesOn(day).every((note) => note.time != null);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      key: const ValueKey('calendar-day-empty'),
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        if (nothing)
          Text(
            'Nothing on this day',
            textAlign: TextAlign.center,
            style: TextRole.control.inColor(
              palette.textSecondary,
              line: 17,
              touch: false,
            ),
          ),
        Text(
          'Drag a task from To plan onto an hour.',
          textAlign: TextAlign.center,
          style: TextRole.meta.inColor(palette.textTertiary, touch: false),
        ),
      ],
    );
  }
}

/// Day's right half: the day's tasks, ticked in place, and its notes, each
/// with a line of what's inside.
class _DayLists extends StatelessWidget {
  const _DayLists({required this.args, required this.day});

  final _ViewArgs args;
  final DateTime day;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final region = args.region;
    // The day at a glance (KAP-1031): All day first, then Anytime on today
    // alone, as To plan beside it has another day's, then by the hour; the
    // notes with a time by it, then the rest as they were last edited.
    final tasks = [
      ...args.agenda.allDayOn(day),
      if (sameDay(day, args.now)) ...args.agenda.anytimeOn(day),
      ...args.agenda.timedTasksOn(day),
    ];
    final notes = [
      ...args.agenda.timedNotesOn(day),
      for (final note in args.agenda.notesOn(day))
        if (note.time == null) note,
    ];
    if (tasks.isEmpty && notes.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 40),
        child: Center(child: _PlanHint(nothing: args.eventsOn(day).isEmpty)),
      );
    }
    final hairline = AppHairline.of(context);
    Widget rule() => Container(
      height: hairline,
      margin: const EdgeInsets.symmetric(horizontal: 16),
      color: palette.pageBorder,
    );
    final next = sameDay(day, args.now)
        ? AgendaDay.of(
            args.agenda,
            day,
            args.eventsOn(day),
          ).timed.where((item) => item.at.isAfter(args.now)).firstOrNull
        : null;
    // The page's header names the day, so the pane opens on what's next, if
    // anything is, and names itself only for a screen reader.
    return Semantics(
      container: true,
      label: longDate(day),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (next != null) ...[
            Padding(
              key: const ValueKey('calendar-day-summary'),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Text(
                'Next: ${switch (next) {
                  TimedMeeting(:final event) => event.title,
                  TimedTask(:final task) => task.words,
                  TimedNote(:final note) => note.note.name,
                }} ${next.at.difference(args.now).inMinutes < 60 ? inMinutes(next.at.difference(args.now)) : 'at ${region.time(next.at)}'}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: chromeStyle(
                  size: AppTypeScale.body,
                  line: AppTypeScale.body + 5,
                  weight: AppWeight.medium,
                  color: palette.textPrimary,
                ),
              ),
            ),
            const SizedBox(height: 20),
          ],
          if (tasks.isNotEmpty) ...[
            CalendarHeading(
              title: 'Tasks on ${shortWeekday(day)} ${day.day}',
              count: tasks.length,
            ),
            CalendarCard(
              children: [
                for (final (index, task) in tasks.indexed) ...[
                  if (index > 0) rule(),
                  CalendarDraggable(
                    drag: TaskDrag(task),
                    label: task.words,
                    child: CalendarTap(
                      key: ValueKey('calendar-day-task-${task.id}'),
                      onTap: () => args.memory.pickOnPage(TaskPick(task.id)),
                      onMenu: switch (args.actions.taskMenu) {
                        final menu? => (at) => menu(
                          context,
                          task,
                          at,
                          open: () => args.memory.pickOnPage(TaskPick(task.id)),
                        ),
                        null => null,
                      },
                      label: task.words,
                      radius: 0,
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 38),
                        padding: const EdgeInsets.only(left: 12, right: 14),
                        child: Row(
                          spacing: 8,
                          children: [
                            CalendarTick(
                              task: task,
                              onChanged: args.actions.setDone,
                            ),
                            Expanded(child: _DayTaskWords(task: task)),
                            if (task.repeat case final rule?
                                when !task.done && !task.ahead)
                              RepeatMark(
                                rule: rule,
                                color: palette.textSecondary,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 20),
          ],
          if (notes.isNotEmpty) ...[
            CalendarHeading(title: 'Notes', count: notes.length),
            CalendarCard(
              children: [
                for (final (index, note) in notes.indexed) ...[
                  if (index > 0) rule(),
                  _DayNote(note: note, args: args),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// A Day list task's words, then its time, All day or Anytime flush right.
/// The words come first: where the two don't fit, All day and Anytime go,
/// and an hour moves under the words.
class _DayTaskWords extends StatelessWidget {
  const _DayTaskWords({required this.task});

  final AgendaTask task;

  /// How much of the words keeps them readable beside the time.
  static const int _leastLetters = 8;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final region = CalendarRegion.of(context);
    final style = taskWordsStyle(palette, done: task.done, ahead: task.ahead);
    final words = Text(
      task.words,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    final when = task.done
        ? null
        : switch (task.time) {
            final time? => region.minute(time.minute),
            null when task.day != null => 'All day',
            null => 'Anytime',
          };
    if (when == null) {
      return Align(alignment: Alignment.centerLeft, child: words);
    }
    final whenStyle = TextRole.meta.inColor(
      task.time == null ? palette.textTertiary : palette.textSecondary,
      touch: false,
    );
    final label = Text(
      when,
      key: ValueKey('calendar-day-task-when-${task.id}'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: whenStyle,
    );
    return LayoutBuilder(
      builder: (context, box) {
        final least = math.min(
          _widthOf(context, task.words, style),
          _widthOf(
            context,
            '${task.words.characters.take(_leastLetters)}…',
            style,
          ),
        );
        final side = math.min(160.0, _widthOf(context, when, whenStyle));
        if (box.maxWidth - 8 - side >= least) {
          return Row(
            spacing: 8,
            children: [
              Expanded(child: words),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 160),
                child: label,
              ),
            ],
          );
        }
        if (task.time == null) {
          return Align(alignment: Alignment.centerLeft, child: words);
        }
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [words, label],
          ),
        );
      },
    );
  }
}

class _DayNote extends StatelessWidget {
  const _DayNote({required this.note, required this.args});

  final AgendaNote note;
  final _ViewArgs args;

  @override
  Widget build(BuildContext context) {
    final row = CalendarNoteRow(
      note: note,
      region: args.region,
      onTap: () => args.actions.openNote(note.note.id),
    );
    return note.time == null
        ? row
        : CalendarDraggable(
            drag: NoteDrag(note),
            label: note.note.name,
            child: row,
          );
  }
}

/// Week (V05): seven days of hours under their names, each name opening its
/// day in Day.
class _WeekView extends StatelessWidget {
  const _WeekView(this.args);

  final _ViewArgs args;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final days = args.days;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          constraints: const BoxConstraints(minHeight: 38),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: palette.desk.line)),
          ),
          // Where one day's weekday and number don't fit side by side in its
          // column, every weekday stands over its number.
          child: LayoutBuilder(
            builder: (context, box) {
              final labels = _labelsOf(context);
              final column = (box.maxWidth - labels) / days.length - 12;
              final stacked = days.any(
                (day) => _DayName.inlineWidth(context, day, args.now) > column,
              );
              const ink = Color(0xFF000000);
              // Where even a weekday alone is wider than its column, each
              // goes by its first letter, as the small month's do.
              final letters =
                  stacked &&
                  days.any(
                    (day) => !calendarFits(
                      context,
                      shortWeekday(day),
                      _DayName._weekday(ink, today: true),
                      column,
                    ),
                  );
              final row = Row(
                children: [
                  SizedBox(width: labels),
                  for (final day in days)
                    Expanded(
                      child: Center(
                        child: CalendarTap(
                          key: ValueKey('calendar-week-day-${day.day}'),
                          onTap: () => args.memory.showDay(
                            day,
                            inDay: true,
                            clicked: true,
                          ),
                          label: longDate(day),
                          radius: AppRadii.control,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 3,
                            ),
                            child: _DayName(
                              day: day,
                              now: args.now,
                              stacked: stacked,
                              letter: letters,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
              if (!stacked) return row;
              return MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: calendarFitted(context, column - 2, [
                    for (final day in days)
                      (
                        _DayName.weekdayIn(day, letter: letters),
                        _DayName._weekday(ink, today: true),
                      ),
                    (
                      '00',
                      _DayName._number(ink).copyWith(
                        fontVariations: AppWeight.wght(AppWeight.semibold),
                      ),
                    ),
                  ]),
                ),
                child: row,
              );
            },
          ),
        ),
        _AllDay(args: args, days: days),
        Expanded(
          child: _Hours(args: args, days: days),
        ),
      ],
    );
  }
}

class _DayName extends StatelessWidget {
  const _DayName({
    required this.day,
    required this.now,
    required this.stacked,
    this.letter = false,
  });

  final DateTime day;
  final DateTime now;

  /// The weekday over the number, where they don't fit side by side.
  final bool stacked;

  /// The weekday by its first letter, where its short name doesn't fit.
  final bool letter;

  /// [day]'s weekday as the header names it.
  static String weekdayIn(DateTime day, {required bool letter}) =>
      letter ? shortWeekday(day)[0] : shortWeekday(day);

  static TextStyle _weekday(Color color, {bool today = false}) =>
      TextRole.secondary.inColor(
        color,
        weight: today ? AppWeight.semibold : AppWeight.medium,
        touch: false,
      );

  static TextStyle _number(Color color) => TextRole.secondary.inColor(
    color,
    weight: AppWeight.semibold,
    tabular: true,
    touch: false,
  );

  /// The width [day]'s name takes with its weekday beside its number.
  static double inlineWidth(BuildContext context, DateTime day, DateTime now) {
    const ink = Color(0xFF000000);
    return _widthOf(
          context,
          shortWeekday(day),
          _weekday(ink, today: sameDay(day, now)),
        ) +
        5 +
        (sameDay(day, now)
            ? _todaySize(context)
            : _widthOf(context, '${day.day}', _number(ink)));
  }

  /// Today's circle: 22 at the default text, growing with its number.
  static double _todaySize(BuildContext context) =>
      22 * calendarGrowth(context, 12);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final today = sameDay(day, now);
    final children = [
      Text(
        weekdayIn(day, letter: letter),
        style: _weekday(
          today ? palette.textPrimary : palette.textSecondary,
          today: today,
        ),
      ),
      if (today)
        Container(
          width: _todaySize(context),
          height: _todaySize(context),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: palette.accentFill,
            shape: BoxShape.circle,
          ),
          child: Text(
            '${day.day}',
            style: chromeStyle(
              size: 12,
              line: 16,
              weight: AppWeight.semibold,
              color: palette.onAccent,
              tabular: true,
            ),
          ),
        )
      else
        Text(
          '${day.day}',
          style: _number(
            day.isBefore(now) ? palette.textTertiary : palette.textPrimary,
          ),
        ),
    ];
    return stacked
        ? Column(
            key: ValueKey('calendar-week-day-stacked-${day.day}'),
            mainAxisSize: MainAxisSize.min,
            spacing: 1,
            children: children,
          )
        : Row(mainAxisSize: MainAxisSize.min, spacing: 5, children: children);
  }
}

/// One line of a month's day: a meeting, task or note with its time.
typedef _MonthLine = ({
  int order,
  String? time,
  String title,
  Color? dot,
  AgendaTask? task,
  bool reminds,
  bool past,
  bool span,
});

/// What a month's task line does: open in the pane, its menu, and whether
/// it's the open item.
typedef _MonthTask = ({
  VoidCallback open,
  void Function(BuildContext context, Offset at)? menu,
  bool selected,
});

/// Month (V06): each day's first four things, then "+n more"; a day opens
/// in Day.
class _MonthView extends StatelessWidget {
  const _MonthView(this.args);

  final _ViewArgs args;

  static const int shown = 4;

  /// Whether a meeting runs over more than one day, as a trip does: a bar
  /// in its colour on each of its days.
  static bool _spans(CalendarEvent event) => !sameDay(
    eventStart(event),
    eventEnd(event).subtract(const Duration(microseconds: 1)),
  );

  List<_MonthLine> _lines(DateTime day) {
    final region = args.region;
    return [
      for (final event in args.eventsOn(day))
        (
          order: _spans(event)
              ? -3
              : event.allDay
              ? -1
              : sameDay(eventStart(event), day)
              ? eventStart(event).hour * 60 + eventStart(event).minute
              : 0,
          time: event.allDay || !sameDay(eventStart(event), day)
              ? null
              : region.time(eventStart(event)),
          title: event.title,
          dot: eventColor(args.source, event),
          task: null,
          reminds: false,
          past: !eventEnd(event).isAfter(args.now),
          span: _spans(event),
        ),
      for (final task in args.allDayOn(day))
        (
          order: -2,
          time: null,
          title: task.words,
          dot: null,
          task: task,
          reminds: false,
          past: false,
          span: false,
        ),
      for (final task in args.agenda.timedTasksOn(day))
        (
          order: task.time!.minute,
          time: region.minute(task.time!.minute),
          title: task.words,
          dot: null,
          task: task,
          reminds: task.time!.alert,
          past: false,
          span: false,
        ),
      for (final note in args.agenda.timedNotesOn(day))
        (
          order: note.time!.minute,
          time: region.minute(note.time!.minute),
          title: note.note.name,
          dot: null,
          task: null,
          reminds: note.reminds,
          past: false,
          span: false,
        ),
    ]..sort((a, b) => a.order.compareTo(b.order));
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final days = args.days;
    final weeks = days.length ~/ 7;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height:
              32 *
              calendarGrowth(context, TextRole.secondary.sizeOn(touch: false)),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: palette.desk.line)),
          ),
          child: LayoutBuilder(
            builder: (context, box) {
              final style = TextRole.secondary.inColor(
                palette.textSecondary,
                touch: false,
              );
              final column = box.maxWidth / 7 - 10 - 2;
              // Where a weekday's short name is wider than its column, each
              // goes by its first letter, at a size that fits it whole.
              final letters = days
                  .take(7)
                  .any(
                    (day) => !calendarFits(
                      context,
                      shortWeekday(day),
                      style,
                      column,
                    ),
                  );
              String name(DateTime day) =>
                  letters ? shortWeekday(day)[0] : shortWeekday(day);
              return MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  textScaler: calendarFitted(context, column, [
                    for (final day in days.take(7)) (name(day), style),
                  ]),
                ),
                child: Row(
                  children: [
                    for (final day in days.take(7))
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(left: 10),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(name(day), style: style),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
        for (var week = 0; week < weeks; week++)
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final day in days.skip(week * 7).take(7))
                  Expanded(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border(
                          right: BorderSide(color: palette.desk.line),
                          bottom: BorderSide(color: palette.desk.line),
                        ),
                      ),
                      child: _MonthDay(
                        day: day,
                        past: dateOf(day).isBefore(dateOf(args.now)),
                        today: sameDay(day, args.now),
                        lines: _lines(day),
                        onTap: () => args.memory.showDay(
                          day,
                          inDay: true,
                          clicked: true,
                        ),
                        onAdd: (context) => args.addOn(
                          context,
                          day,
                          null,
                          anchor: globalRectOf(context),
                        ),
                        landing: args.landsOn(day)
                            ? args.memory.landingTitle
                            : null,
                        taskOf: (task) => (
                          open: () => args.open(day, TaskPick(task.id)),
                          menu: switch (args.actions.taskMenu) {
                            final menu? => (context, at) => menu(
                              context,
                              task,
                              at,
                              open: () => args.open(day, TaskPick(task.id)),
                            ),
                            null => null,
                          },
                          selected: args.picked(TaskPick(task.id)),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        SizedBox(height: KapyBarRoom.of(context)),
      ],
    );
  }
}

class _MonthDay extends StatelessWidget {
  const _MonthDay({
    required this.day,
    required this.past,
    required this.today,
    required this.lines,
    required this.onTap,
    required this.onAdd,
    required this.landing,
    required this.taskOf,
  });

  final DateTime day;

  /// Whether the day is over: its number goes grey, as a week's does.
  final bool past;
  final bool today;
  final List<_MonthLine> lines;

  /// Opens the day in Day: its number and "+n more".
  final VoidCallback onTap;

  /// Adds something new on the day with no time, from what's empty in it.
  final ValueChanged<BuildContext> onAdd;

  /// What's typed for something new landing on the day while When is open
  /// for it, under the day's lines; null while nothing lands there.
  final ValueListenable<String>? landing;
  final _MonthTask Function(AgendaTask task) taskOf;

  /// The day's number, 22 tall at the default text and growing with it.
  static double _number(BuildContext context) =>
      22 * calendarGrowth(context, TextRole.meta.size);

  /// One of the day's lines, 19 tall at the default text and growing with
  /// its words.
  static double _line(BuildContext context) =>
      19 * calendarGrowth(context, _blockSize);

  /// How many of the day's lines a cell [height] tall shows: up to
  /// [_MonthView.shown], fewer where a short window or larger text leaves
  /// less room, with "+n more" under them, [more] tall with its gap, for the
  /// rest.
  int _shownIn(BuildContext context, double height, {required double more}) {
    final line = _line(context);
    final room =
        height - 8 - 6 - _number(context) - 4 - (landing == null ? 0 : line);
    final all = math.min(lines.length, _MonthView.shown);
    if (lines.length <= _MonthView.shown && all * line <= room) return all;
    return math.max(0, math.min(all, ((room - more) / line).floor()));
  }

  /// Which of the [shown] lines take a second line: in their order, each
  /// whose words don't fit one, while the cell [box] still has room under
  /// them all and "+n more", [more] tall, for it. A title is cut only after.
  Set<int> _wraps(
    BuildContext context,
    BoxConstraints box,
    int shown, {
    required double more,
  }) {
    if (!box.hasBoundedHeight || !box.hasBoundedWidth) return const {};
    final second = _MonthItem.second(context);
    var spare =
        box.maxHeight -
        8 -
        6 -
        _number(context) -
        4 -
        shown * _line(context) -
        (landing == null ? 0 : _line(context)) -
        more;
    final width = _MonthItem.wordsIn(box.maxWidth);
    final wraps = <int>{};
    for (final (index, line) in lines.take(shown).indexed) {
      if (spare < second) break;
      if (line.span) continue;
      final words = _MonthItem.wordsOf(line);
      final style = _MonthItem.styleOf(context, line);
      if (calendarWholeLines(context, words, style, width) < 2) continue;
      wraps.add(index);
      spare -= second;
    }
    return wraps;
  }

  TextStyle _moreStyle(BuildContext context) => chromeStyle(
    size: _blockSize,
    line: _monthLine,
    weight: AppWeight.medium,
    color: context.palette.textSecondary,
  );

  /// "+n more" for the [more] lines not shown, or "+n" in a cell [width]
  /// wide too narrow for the words on one line.
  String _moreLabel(BuildContext context, int more, double width) {
    final whole = '+$more more';
    final painter = TextPainter(
      text: TextSpan(text: whole, style: _moreStyle(context)),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final fits = painter.width <= width - 10 - 8 - 2;
    painter.dispose();
    return fits ? whole : '+$more';
  }

  /// The reader's text size, down to where the day's number, today's
  /// circle and one line under them fit the cell whole.
  static TextScaler _fitted(BuildContext context, BoxConstraints box) {
    final scaler = MediaQuery.textScalerOf(context);
    var most = double.infinity;
    if (box.hasBoundedHeight) {
      most = (box.maxHeight - 8 - 6 - 4 - 1) / (22 + _monthLine + 1);
    }
    if (box.hasBoundedWidth) {
      final painter = TextPainter(
        text: TextSpan(
          text: '00',
          style: TextRole.meta.inColor(
            const Color(0xFF000000),
            weight: AppWeight.semibold,
            touch: false,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      most = math.min(
        most,
        (box.maxWidth - 10 - 8 - 2) / math.max(painter.width, 22),
      );
      painter.dispose();
    }
    return scaler.clamp(maxScaleFactor: math.max(1, most));
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: _fitted(context, box)),
      child: Builder(builder: (context) => _fill(context, box)),
    ),
  );

  Widget _fill(BuildContext context, BoxConstraints box) {
    final moreHeight = 1 + _monthLine * calendarGrowth(context, _blockSize);
    final shown = box.hasBoundedHeight
        ? _shownIn(context, box.maxHeight, more: moreHeight)
        : _MonthView.shown;
    final more = lines.length - shown;
    return _cell(
      context,
      shown,
      wraps: _wraps(context, box, shown, more: more > 0 ? moreHeight : 0),
      more: more > 0
          ? (
              text: _moreLabel(context, more, box.maxWidth),
              spoken: '$more more',
            )
          : null,
    );
  }

  /// [more] is the count as drawn, and as a screen reader says it, whole
  /// even where the cell is too narrow for the words.
  Widget _cell(
    BuildContext context,
    int shown, {
    required Set<int> wraps,
    required ({String text, String spoken})? more,
  }) {
    final palette = context.palette;
    final number = _number(context);
    // The day's number and "+n more" open the day; a click anywhere else
    // in it, or Enter, adds on the day with no time.
    return CalendarTap(
      key: ValueKey('calendar-month-day-${day.month}-${day.day}'),
      onTap: () => onAdd(context),
      label: 'Add on ${longDate(day)}',
      radius: 0,
      child: ClipRect(
        child: Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 8, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CalendarTap(
                    key: ValueKey(
                      'calendar-month-date-${day.month}-${day.day}',
                    ),
                    onTap: onTap,
                    label: longDate(day),
                    radius: number / 2,
                    child: Container(
                      height: number,
                      constraints: BoxConstraints(minWidth: number),
                      decoration: today
                          ? BoxDecoration(
                              color: palette.accentFill,
                              shape: BoxShape.circle,
                            )
                          : null,
                      child: ExcludeSemantics(
                        child: Center(
                          widthFactor: 1,
                          child: Text(
                            '${day.day}',
                            style: today
                                ? chromeStyle(
                                    size: 12,
                                    line: 16,
                                    weight: AppWeight.semibold,
                                    color: palette.onAccent,
                                    tabular: true,
                                  )
                                : TextRole.meta.inColor(
                                    past
                                        ? palette.textTertiary
                                        : palette.textPrimary,
                                    weight: AppWeight.semibold,
                                    touch: false,
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  for (final (index, line) in lines.take(shown).indexed)
                    _MonthItem(
                      line: line,
                      task: switch (line.task) {
                        final task? => taskOf(task),
                        null => null,
                      },
                      wraps: wraps.contains(index),
                    ),
                  if (landing case final title?)
                    CalendarLanding(title: title, height: _line(context)),
                  if (more != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: CalendarTap(
                        key: ValueKey(
                          'calendar-month-more-${day.month}-${day.day}',
                        ),
                        onTap: onTap,
                        label: '${more.spoken}, ${longDate(day)}',
                        radius: 4,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: Text(
                            more.text,
                            semanticsLabel: more.spoken,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.clip,
                            style: _moreStyle(context),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MonthItem extends StatelessWidget {
  const _MonthItem({required this.line, this.task, this.wraps = false});

  final _MonthLine line;

  /// Whether its words take a second line, where the day has room for it.
  final bool wraps;

  static String wordsOf(_MonthLine line) =>
      line.time == null ? line.title : '${line.time} ${line.title}';

  static TextStyle styleOf(BuildContext context, _MonthLine line) {
    final palette = context.palette;
    final bar = line.span ? line.dot : null;
    return chromeStyle(
      size: _blockSize,
      line: _monthLine,
      weight: bar == null ? AppWeight.regular : AppWeight.medium,
      color: bar != null
          ? eventInk(bar, palette, past: line.past)
          : line.past
          ? palette.desk.past
          : palette.textPrimary,
      tabular: true,
    );
  }

  /// Its words' room in a day [cell] wide: less the day's padding, and
  /// the mark and gap before them.
  static double wordsIn(double cell) => cell - 10 - 8 - 9 - 5;

  /// A second line's height, at the reader's text size.
  static double second(BuildContext context) =>
      _monthLine * calendarGrowth(context, _blockSize);

  /// A task's line opens it in the pane, offers its menu, and is tinted
  /// while it's open.
  final _MonthTask? task;

  @override
  Widget build(BuildContext context) {
    final item = _line(context);
    final task = this.task;
    final agendaTask = line.task;
    if (task == null || agendaTask == null) return item;
    final palette = context.palette;
    return CalendarDraggable(
      drag: TaskDrag(agendaTask),
      label: line.title,
      child: CalendarTap(
        key: ValueKey('calendar-month-task-${agendaTask.id}'),
        onTap: task.open,
        onMenu: switch (task.menu) {
          final menu? => (at) => menu(context, at),
          null => null,
        },
        label: line.title,
        radius: 4,
        child: task.selected
            ? DecoratedBox(
                key: const ValueKey('calendar-task-selected'),
                decoration: BoxDecoration(
                  color: palette.accentFill.withAlpha(0x2E),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: palette.accentFill, width: 1.5),
                ),
                child: item,
              )
            : item,
      ),
    );
  }

  Widget _line(BuildContext context) {
    final palette = context.palette;
    final dot = line.dot;
    final task = line.task;
    final row = _MonthDay._line(context);
    final bar = line.span ? dot : null;
    final content = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 5,
      children: [
        SizedBox(
          width: 9,
          height: row,
          child: Center(
            child: line.reminds
                ? ReminderBell(size: 10, color: palette.accent)
                : task != null
                ? Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: task.done ? palette.accentFill : null,
                      border: Border.all(
                        color: palette.checkboxBorder,
                        width: 1,
                      ),
                    ),
                  )
                : Container(
                    width: 7,
                    height: 7,
                    decoration: BoxDecoration(
                      color: dot ?? palette.textTertiary,
                      shape: BoxShape.circle,
                    ),
                  ),
          ),
        ),
        Expanded(
          child: Padding(
            padding: EdgeInsets.only(top: (row - second(context)) / 2),
            child: Text(
              wordsOf(line),
              maxLines: wraps ? 2 : 1,
              overflow: TextOverflow.ellipsis,
              style: styleOf(context, line),
            ),
          ),
        ),
      ],
    );
    return SizedBox(
      height: row + (wraps ? second(context) : 0),
      child: bar == null
          ? content
          : DecoratedBox(
              decoration: BoxDecoration(
                color: eventFill(bar, palette, past: line.past),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: content,
              ),
            ),
    );
  }
}
