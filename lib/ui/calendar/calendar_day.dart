import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:material_ui/material_ui.dart';

import '../../calendar/calendar_agenda.dart';
import '../../calendar/calendar_model.dart';
import '../../calendar/calendar_region.dart';
import '../../calendar/calendar_source.dart';
import '../../core/permissions.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../sync/device_name.dart' show thisPhoneWord;
import '../calendars_pane.dart' show calendarConnectWords, googleBoxesHint;
import '../compact_icon_button.dart';
import '../notes_list.dart' show NoteGlance, listCardEdge;
import 'calendar_memory.dart';
import 'calendar_page.dart'
    show CalendarDrag, CalendarDraggable, MeetingDrag, NoteDrag, TaskDrag;
import 'calendar_parts.dart';
import 'change_event.dart' show showCalendarEventMenu;
import 'meeting_line.dart' show meetingMention;
import '../tasks/task_marks.dart';

/// The sizes one day's list is drawn at: the panel's beside a note, a
/// phone's Calendar tab (P01), which is the same list a step larger, or the
/// Calendar page's Day in a narrow window.
class CalendarDayStyle {
  const CalendarDayStyle._({
    required this.forPhone,
    this.forPage = false,
    required this.inset,
    required this.label,
    required this.title,
    required this.line,
    required this.head,
    required this.chip,
    required this.labelWidth24,
    required this.labelWidth12,
    required this.rowPad,
    required this.meetingPad,
  });

  static const panel = CalendarDayStyle._(
    forPhone: false,
    inset: 16,
    label: (12, 16),
    title: (13, 17),
    line: (12, 16),
    head: (13, 17),
    chip: (12, 16),
    labelWidth24: 52,
    labelWidth12: 68,
    rowPad: 4,
    meetingPad: 7,
  );

  static const phone = CalendarDayStyle._(
    forPhone: true,
    inset: 18,
    label: (13, 17),
    title: (15, 20),
    line: (13, 17),
    head: (17, 22),
    chip: (14, 18),
    labelWidth24: 58,
    labelWidth12: 72,
    rowPad: 12,
    meetingPad: 9,
  );

  /// The Calendar page's Day in a narrow window, one column rather than two
  /// halves (KAP-1051): the panel's sizes on the page's inset, every name
  /// whole however many lines it takes, the day's notes after its hours as
  /// on a phone, and Anytime on today alone, as the wide Day's list has it.
  static const page = CalendarDayStyle._(
    forPhone: false,
    forPage: true,
    inset: 20,
    label: (12, 16),
    title: (13, 17),
    line: (12, 16),
    head: (15, 20),
    chip: (12, 16),
    labelWidth24: 52,
    labelWidth12: 68,
    rowPad: 5,
    meetingPad: 7,
  );

  final bool forPhone;

  /// Whether it is the Calendar page's own day, [page].
  final bool forPage;

  /// How many lines a name may take: all it needs on the page, one
  /// elsewhere, cut short with an ellipsis.
  int? get nameLines => forPage ? null : 1;
  TextOverflow get nameOverflow =>
      forPage ? TextOverflow.visible : TextOverflow.ellipsis;
  final double inset;

  /// Each text's size and line height.
  final (double, double) label;
  final (double, double) title;
  final (double, double) line;
  final (double, double) head;
  final (double, double) chip;

  /// The times' column on a 24- or 12-hour clock.
  final double labelWidth24;
  final double labelWidth12;

  /// Above and below a task's or a note's words.
  final double rowPad;

  /// Above and below a meeting's words.
  final double meetingPad;

  TextStyle text(
    (double, double) size,
    Color color, {
    double weight = AppWeight.regular,
    bool tabular = false,
  }) => chromeStyle(
    size: size.$1,
    line: size.$2,
    weight: weight,
    color: color,
    tabular: tabular,
  );
}

/// One day as a list (V02, P01): All day, the tasks with no time under
/// Anytime, then the hours with a Now line, all read from [AgendaDay]. A
/// phone and the page carry on with the day's Notes in one card, and a
/// phone with [after], To plan's row. A meeting or a task opens its Details
/// through [onPick], and on the page a note with a time does too.
///
/// With [plan], as on the page, every hour has its line, so what's dragged
/// can be dropped on any hour or on All day and a click on an empty hour
/// adds there, and its tasks and notes with a time can be picked up.
class CalendarDay extends StatelessWidget {
  const CalendarDay({
    super.key,
    required this.day,
    required this.now,
    required this.events,
    required this.source,
    required this.agenda,
    required this.actions,
    required this.intro,
    required this.onPick,
    this.style = CalendarDayStyle.panel,
    this.after,
    this.bottom = 16,
    this.plan,
  });

  final DateTime day;
  final DateTime now;
  final List<CalendarEvent> events;
  final CalendarSource? source;
  final CalendarAgenda agenda;
  final CalendarActions actions;
  final Widget? intro;
  final ValueChanged<CalendarPick?> onPick;
  final CalendarDayStyle style;

  /// What closes the list on a phone: To plan's row.
  final Widget? after;

  /// The room under the list, clear of what floats over its foot.
  final double bottom;

  /// Dropping, adding and picking up, where the day is planned in place.
  final CalendarDayPlan? plan;

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, box) => _list(context, box.maxWidth));

  Widget _list(BuildContext context, double width) {
    final palette = context.palette;
    final region = CalendarRegion.of(context);
    final today = sameDay(day, now);
    // Where an event whose change waits on an open question was shows too,
    // outlined ([CalendarLook.was]).
    final was =
        source?.wasBetween(day, DateTime(day.year, day.month, day.day + 1)) ??
        const <CalendarEvent>[];
    final list = AgendaDay.of(agenda, day, [...events, ...was]);
    final overlapping = was.isEmpty
        ? list.overlapping
        : overlappingEvents(events);
    CalendarLook lookOf(CalendarEvent event) =>
        source?.lookOf(event) ?? CalendarLook.asRead;
    final plan = this.plan;
    final anytime = style.forPage && !today
        ? const <AgendaTask>[]
        : list.anytime;
    final labelWidth = _labelWidth(context, style, [
      if (plan != null || list.allDay.isNotEmpty || list.allDayTasks.isNotEmpty)
        'All day',
      if (anytime.isNotEmpty) 'Anytime',
      for (final item in list.timed) region.time(item.at),
      region.time(now),
      if (plan != null)
        for (var hour = 0; hour < 24; hour++) region.hour(hour),
    ], least: region.use24Hour ? style.labelWidth24 : style.labelWidth12);
    // At the largest text, where the times would take over a third of the
    // line, each stands over what's on it and leaves it the whole line.
    final stacked = labelWidth > (width - 2 * style.inset) / 3;
    final notes = style.forPhone || style.forPage
        ? list.notes
        : const <AgendaNote>[];
    final empty =
        list.allDay.isEmpty &&
        list.allDayTasks.isEmpty &&
        anytime.isEmpty &&
        list.timed.isEmpty &&
        notes.isEmpty;
    final soon = list.soonAfter(now);
    final nowAt = list.nowIndex(now);
    final inset = style.inset;

    final head = Padding(
      padding: EdgeInsets.fromLTRB(inset, style.forPhone ? 18 : 16, inset, 4),
      child: Wrap(
        spacing: 8,
        children: [
          // A phone's today is in orange, then the whole date.
          Text(
            today ? 'Today' : weekdayName(day),
            style: style.text(
              style.head,
              today && style.forPhone
                  ? palette.accentText
                  : palette.textPrimary,
              weight: AppWeight.semibold,
            ),
          ),
          Text(
            today && style.forPhone
                ? '${weekdayName(day)} ${day.day} ${monthName(day)}'
                : today
                ? shortDate(day)
                : dayAndMonth(day),
            style: style.text(style.head, palette.textTertiary),
          ),
        ],
      ),
    );
    final after = this.after;

    if (empty && intro == null && plan == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          head,
          Expanded(child: CalendarEmptyDay(style: style)),
          if (after != null) ...[after, SizedBox(height: bottom)],
        ],
      );
    }

    Widget slot(String? label, double top, Widget child) => _Slot(
      label: label,
      width: stacked ? null : labelWidth,
      top: top,
      style: style,
      child: child,
    );
    Widget nowLine() => _NowLine(
      label: region.time(now),
      width: stacked ? null : labelWidth,
      style: style,
    );

    /// [child], picked up by a drag where the day is planned in place.
    Widget pickUp(CalendarDrag drag, String label, Widget child) => plan == null
        ? child
        : CalendarDraggable(drag: drag, label: label, child: child);

    /// A meeting, where the build changes events: its menu on a long
    /// press or a right-click, and carried to another hour where the day is
    /// planned in place (after a long press on a touch screen).
    Widget meeting(CalendarEvent event, Widget child) {
      final source = this.source;
      if (source == null || !source.changesEvents) return child;
      if (source.isChanging(event)) return child;
      void menu(Offset at) => unawaited(
        showCalendarEventMenu(
          context,
          source,
          event,
          at,
          change: () => onPick(MeetingPick(event)),
        ),
      );
      if (plan == null) {
        return GestureDetector(
          onLongPressStart: (press) => menu(press.globalPosition),
          onSecondaryTapUp: (tap) => menu(tap.globalPosition),
          child: child,
        );
      }
      Offset? down;
      return Listener(
        onPointerDown: (pointer) => down = pointer.position,
        child: GestureDetector(
          onSecondaryTapUp: (tap) => menu(tap.globalPosition),
          child: CalendarDraggable(
            drag: MeetingDrag(event)..from = eventStart(event),
            label: event.title,
            onDragEnd: AppPlatform.isMobile
                ? (end) {
                    if (down case final at?
                        when (end.offset - at).distance < 8) {
                      menu(at);
                    }
                  }
                : null,
            child: child,
          ),
        ),
      );
    }

    Widget task(AgendaTask task) => pickUp(
      TaskDrag(task),
      task.words,
      _DayTask(
        task: task,
        actions: actions,
        style: style,
        onTap: () => onPick(TaskPick(task.id)),
      ),
    );

    Iterable<Widget> notesOf(CalendarEvent event) => [
      for (final note in agenda.notesOfMeeting(event))
        slot(
          null,
          4,
          _DayTimedNote(
            note: note,
            style: style,
            edited: region.time(note.note.updatedAt.toLocal()),
            onTap: () => actions.openNote(note.note.id),
          ),
        ),
    ];

    /// [child] for [event] as its change has it: faded where it waits, and
    /// outlined where it was while a question about it is open.
    Widget looked(CalendarEvent event, double radius, Widget child) =>
        switch (lookOf(event)) {
          CalendarLook.waiting => Opacity(
            opacity: calendarWaitingFade,
            child: child,
          ),
          CalendarLook.was => CalendarWasOutline(
            key: ValueKey('calendar-meeting-was-${event.key}'),
            color: eventColor(source, event),
            radius: radius,
            child: child,
          ),
          CalendarLook.asRead => child,
        };

    String? lastLabel;
    Iterable<Widget> timedRow(AgendaTimed item) {
      final label = region.time(item.at);
      final shown = label == lastLabel ? null : label;
      lastLabel = label;
      return [
        slot(
          shown,
          item is TimedMeeting ? style.meetingPad + 1 : style.rowPad + 2,
          switch (item) {
            TimedMeeting(:final event) => looked(
              event,
              AppRadii.group,
              meeting(
                event,
                CalendarDayMeeting(
                  event: event,
                  color: eventColor(source, event),
                  region: region,
                  now: now,
                  style: style,
                  overlaps: overlapping.contains(event.key),
                  soon: identical(item, soon) && !was.contains(event),
                  onTap: () => onPick(MeetingPick(event)),
                ),
              ),
            ),
            TimedTask(task: final each) => task(each),
            TimedNote(:final note) => pickUp(
              NoteDrag(note),
              note.note.name,
              _DayTimedNote(
                note: note,
                style: style,
                onTap: style.forPage
                    ? () => onPick(NotePick(note.note.id))
                    : () => actions.openNote(note.note.id),
              ),
            ),
          },
        ),
        if (item is TimedMeeting && !was.contains(item.event))
          ...notesOf(item.event),
      ];
    }

    final rows = <Widget>[];
    if (plan == null) {
      for (final (index, item) in list.timed.indexed) {
        if (index == nowAt) rows.add(nowLine());
        rows.addAll(timedRow(item));
      }
      if (nowAt == list.timed.length) rows.add(nowLine());
    } else {
      // Every hour, each taking a drop: what starts in it, or a line that
      // adds there; something from before the day starts at its first.
      var next = 0;
      for (var hour = 0; hour < 24; hour++) {
        final group = <Widget>[];
        var nowShown = !today || now.hour != hour;
        while (next < list.timed.length) {
          final item = list.timed[next];
          if (sameDay(item.at, day) && item.at.hour > hour) break;
          if (!nowShown && item.at.isAfter(now)) {
            group.add(nowLine());
            nowShown = true;
          }
          group.addAll(timedRow(item));
          next++;
        }
        if (group.isEmpty) {
          lastLabel = null;
          group.add(
            _EmptyHour(
              hour: hour,
              label: region.hour(hour),
              width: stacked ? null : labelWidth,
              style: style,
              onAdd: (context, anchor) => plan.add(context, hour * 60, anchor),
            ),
          );
        }
        if (!nowShown) group.add(nowLine());
        rows.add(
          _Anchor(
            hour: hour,
            child: _DropOn(
              key: ValueKey('calendar-day-hour-drop-$hour'),
              onDrop: (context, drag) => plan.drop(context, drag, hour * 60),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: group,
              ),
            ),
          ),
        );
      }
    }

    Widget scroll([ScrollController? controller]) => SingleChildScrollView(
      controller: controller,
      padding: EdgeInsets.only(bottom: bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?intro,
          head,
          const SizedBox(height: 6),
          _allDay(context, plan, [
            if (list.allDay.isNotEmpty)
              slot(
                'All day',
                style.forPhone ? 7 : 4,
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final event in list.allDay)
                      looked(
                        event,
                        7,
                        _AllDayChip(
                          event: event,
                          color: eventColor(source, event),
                          style: style,
                          onTap: () => onPick(MeetingPick(event)),
                        ),
                      ),
                  ],
                ),
              ),
            for (final event in list.allDay)
              if (!was.contains(event)) ...notesOf(event),
            for (final (index, each) in list.allDayTasks.indexed)
              slot(
                index == 0 && list.allDay.isEmpty ? 'All day' : null,
                style.rowPad + 2,
                task(each),
              ),
            if (plan != null && list.allDay.isEmpty && list.allDayTasks.isEmpty)
              slot('All day', 0, _HourLine(style: style, shown: !stacked)),
          ]),
          for (final (index, each) in anytime.indexed)
            slot(index == 0 ? 'Anytime' : null, style.rowPad + 2, task(each)),
          ...rows,
          if (notes.isNotEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(inset, 24, inset, 0),
              child: _DayNotes(
                notes: notes,
                region: region,
                actions: actions,
                style: style,
                pickUp: pickUp,
              ),
            ),
          if (empty && plan == null)
            Padding(
              padding: EdgeInsets.only(
                top: 40,
                bottom: style.forPhone ? 40 : 0,
              ),
              child: CalendarEmptyDay(style: style),
            ),
          if (after != null) ...[const SizedBox(height: 16), after],
        ],
      ),
    );
    if (plan == null) return scroll();
    return _Opening(
      hour: today ? now.hour : _dayStarts,
      before: today,
      head:
          !today &&
          (list.allDay.isNotEmpty ||
              list.allDayTasks.isNotEmpty ||
              anytime.isNotEmpty),
      builder: scroll,
    );
  }

  /// All day's lines, taking a drop where the day is planned in place.
  Widget _allDay(
    BuildContext context,
    CalendarDayPlan? plan,
    List<Widget> lines,
  ) {
    final column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: lines,
    );
    if (plan == null) return column;
    return _DropOn(
      key: ValueKey('calendar-day-all-day-${day.toIso8601String()}'),
      onDrop: (context, drag) => plan.drop(context, drag, null),
      child: column,
    );
  }
}

/// Where a day planned in place opens on a day other than today: the hour
/// the page's grid starts its days at.
const int _dayStarts = 8;

/// A day planned in place, opened as the page's grid opens: today at its
/// head where now and the hour after show from there, else at the hour now
/// is in, with a little of the one before it ([before]); another day at
/// its first hour of the morning, or at the top where that hour already
/// shows there and the day can't scroll it up, or where it has something
/// all day ([head]), so that shows. It keeps to that
/// hour while what's on the day loads, until the person scrolls; from then
/// on it's left where they put it.
class _Opening extends StatefulWidget {
  const _Opening({
    required this.hour,
    required this.before,
    required this.builder,
    this.head = false,
  });

  final int hour;
  final bool before;

  /// Whether it opens at its head, where what's on the day with no hour
  /// leads the list.
  final bool head;

  /// The day's list, scrolled by the controller given, its hours [_Anchor]s.
  final Widget Function(ScrollController controller) builder;

  @override
  State<_Opening> createState() => _OpeningState();
}

class _OpeningState extends State<_Opening> {
  final _scroll = ScrollController();
  final _hours = <int, BuildContext>{};

  /// The hour it opened at, kept as the clock turns past it.
  late final int _hour = widget.hour;
  bool _held = true;
  bool _placing = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  RenderBox? _boxOf(int hour) {
    final box = _hours[hour]?.findRenderObject();
    return box is RenderBox && box.attached && box.hasSize ? box : null;
  }

  void _place() {
    if (!mounted || !_held || !_scroll.hasClients) return;
    if (widget.head) {
      _jump(_scroll.position.minScrollExtent);
      return;
    }
    final at = _boxOf(_hour);
    if (at == null) return;
    final position = _scroll.position;
    final viewport = RenderAbstractViewport.of(at);
    final top = viewport.getOffsetToReveal(at, 0).offset;
    // Today opens at its head, its own items in view, where now and the
    // hour after it already show from there.
    if (widget.before) {
      final next = _boxOf(_hour + 1) ?? at;
      final end = viewport.getOffsetToReveal(next, 0).offset + next.size.height;
      if (end <= position.viewportDimension) {
        _jump(position.minScrollExtent);
        return;
      }
    }
    var offset = top;
    if (widget.before && _hour > 0) {
      final room = _boxOf(_hour - 1)?.size.height ?? 0;
      offset -= math.min(room, position.viewportDimension / 4);
    }
    // A day too short to bring the hour up to where it belongs opens at its
    // head where the hour shows from there, and at its end only where not.
    if (offset > position.maxScrollExtent &&
        top + at.size.height <= position.viewportDimension) {
      offset = position.minScrollExtent;
    }
    _jump(offset.clamp(position.minScrollExtent, position.maxScrollExtent));
  }

  void _jump(double offset) {
    if ((offset - _scroll.position.pixels).abs() < 0.5) return;
    _placing = true;
    _scroll.jumpTo(offset);
    _placing = false;
  }

  @override
  Widget build(BuildContext context) {
    if (_held) WidgetsBinding.instance.addPostFrameCallback((_) => _place());
    return NotificationListener<ScrollUpdateNotification>(
      onNotification: (update) {
        if (update.depth == 0 && !_placing) _held = false;
        return false;
      },
      child: widget.builder(_scroll),
    );
  }
}

/// One hour of a day planned in place, found by the [_Opening] around it.
class _Anchor extends StatefulWidget {
  const _Anchor({required this.hour, required this.child});

  final int hour;
  final Widget child;

  @override
  State<_Anchor> createState() => _AnchorState();
}

class _AnchorState extends State<_Anchor> {
  _OpeningState? _opening;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _opening = context.findAncestorStateOfType<_OpeningState>();
    _opening?._hours[widget.hour] = context;
  }

  @override
  void didUpdateWidget(_Anchor old) {
    super.didUpdateWidget(old);
    if (old.hour == widget.hour) return;
    if (_opening?._hours[old.hour] == context) {
      _opening?._hours.remove(old.hour);
    }
    _opening?._hours[widget.hour] = context;
  }

  @override
  void dispose() {
    if (_opening?._hours[widget.hour] == context) {
      _opening?._hours.remove(widget.hour);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// What the page gives a day it plans in place (KAP-1051), as its hours'
/// grid does in a wide window.
class CalendarDayPlan {
  const CalendarDayPlan({required this.drop, required this.add});

  /// Puts what was dropped at [minute], or on the day with no hour where
  /// it's null, as All day.
  final void Function(BuildContext context, CalendarDrag drag, int? minute)
  drop;

  /// Adds something at [minute], from the empty hour at [anchor].
  final void Function(BuildContext context, int minute, Rect anchor) add;
}

/// What takes a drop: tinted while something is held over it.
class _DropOn extends StatelessWidget {
  const _DropOn({super.key, required this.onDrop, required this.child});

  final void Function(BuildContext context, CalendarDrag drag) onDrop;
  final Widget child;

  @override
  Widget build(BuildContext context) => DragTarget<CalendarDrag>(
    onAcceptWithDetails: (details) => onDrop(context, details.data),
    builder: (context, candidates, _) => ColoredBox(
      color: candidates.isEmpty
          ? const Color(0x00000000)
          : context.palette.hover.withAlpha(0x80),
      child: child,
    ),
  );
}

/// An hour with nothing on it, where the day is planned in place: its
/// time and a hairline, as the grid's hours have, adding there on a click.
class _EmptyHour extends StatelessWidget {
  const _EmptyHour({
    required this.hour,
    required this.label,
    required this.width,
    required this.style,
    required this.onAdd,
  });

  final int hour;
  final String label;
  final double? width;
  final CalendarDayStyle style;
  final void Function(BuildContext context, Rect anchor) onAdd;

  @override
  Widget build(BuildContext context) {
    return Builder(
      builder: (context) => CalendarTap(
        key: ValueKey('calendar-day-hour-$hour'),
        label: 'Add at $label',
        radius: 0,
        onTap: () {
          final box = context.findRenderObject() as RenderBox?;
          if (box == null) return;
          onAdd(context, box.localToGlobal(Offset.zero) & box.size);
        },
        child: _Slot(
          label: label,
          width: width,
          top: 0,
          style: style,
          child: _HourLine(style: style, shown: width != null),
        ),
      ),
    );
  }
}

/// A hairline across a line of the day with nothing on it, level with its
/// label, as the grid's hours and All day have; none where the label
/// stands over the line.
class _HourLine extends StatelessWidget {
  const _HourLine({required this.style, required this.shown});

  final CalendarDayStyle style;
  final bool shown;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: shown ? MediaQuery.textScalerOf(context).scale(style.label.$2) : 0,
    child: Center(
      child: Container(
        height: AppHairline.of(context),
        color: context.palette.pageBorder,
      ),
    ),
  );
}

/// The first column's width: [least], or wider where the reader's text size
/// would cut one of [labels].
double _labelWidth(
  BuildContext context,
  CalendarDayStyle style,
  List<String> labels, {
  required double least,
}) {
  var widest = least;
  for (final label in labels) {
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: style.text(
          style.label,
          const Color(0xFF000000),
          weight: AppWeight.medium,
          tabular: true,
        ),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    widest = math.max(widest, painter.width.ceilToDouble() + 1);
    painter.dispose();
  }
  return widest;
}

/// One line of the day: a time, or a word, in the first column, and what's
/// on it.
class _Slot extends StatelessWidget {
  const _Slot({
    required this.label,
    required this.width,
    required this.top,
    required this.style,
    required this.child,
  });

  final String? label;

  /// The first column's width, or null where the label stands over [child].
  final double? width;
  final double top;
  final CalendarDayStyle style;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final label = this.label;
    final width = this.width;
    final words = label == null
        ? null
        : Text(
            label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.fade,
            style: style.text(style.label, palette.textTertiary, tabular: true),
          );
    return Padding(
      padding: EdgeInsets.fromLTRB(style.inset, 3, style.inset, 3),
      child: width == null
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 4,
              children: [?words, child],
            )
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                SizedBox(
                  width: width,
                  child: Padding(
                    padding: EdgeInsets.only(top: top),
                    child: words,
                  ),
                ),
                Expanded(child: child),
              ],
            ),
    );
  }
}

/// Now: the time in text secondary, then a dot and a line in the accent.
class _NowLine extends StatelessWidget {
  const _NowLine({
    required this.label,
    required this.width,
    required this.style,
  });

  final String label;
  final double? width;
  final CalendarDayStyle style;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      key: const ValueKey('calendar-panel-now'),
      padding: EdgeInsets.fromLTRB(style.inset, 4, style.inset, 4),
      child: Row(
        spacing: style.forPhone ? 8 : 6,
        children: [
          SizedBox(
            width: width,
            child: Text(
              label,
              style: style.text(
                style.label,
                palette.textSecondary,
                weight: AppWeight.medium,
                tabular: true,
              ),
            ),
          ),
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: palette.accent,
              shape: BoxShape.circle,
            ),
          ),
          Expanded(child: Container(height: 1, color: palette.accent)),
        ],
      ),
    );
  }
}

/// A meeting on its hour: its calendar's colour as a bar and a faint fill,
/// its title, then its time, its place and whether it overlaps another.
class CalendarDayMeeting extends StatelessWidget {
  const CalendarDayMeeting({
    super.key,
    required this.event,
    required this.color,
    required this.region,
    required this.now,
    required this.overlaps,
    required this.soon,
    required this.onTap,
    this.style = CalendarDayStyle.panel,
  });

  final CalendarEvent event;
  final Color color;
  final CalendarRegion region;
  final DateTime now;
  final bool overlaps;
  final bool soon;
  final VoidCallback onTap;
  final CalendarDayStyle style;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final start = eventStart(event);
    final past = !eventEnd(event).isAfter(now);
    final ground = style.forPhone ? palette.sidebarBackground : null;
    final ink = eventInk(color, palette, past: past, ground: ground);
    final place = eventPlace(event);
    final line = [
      region.span(start, eventEnd(event)),
      ?place,
      if (overlaps) 'overlaps',
    ].join(' · ');
    return CalendarTap(
      key: ValueKey('calendar-meeting-${event.key}'),
      onTap: onTap,
      label: event.title,
      hover: false,
      child: Container(
        decoration: BoxDecoration(
          color: eventFill(color, palette, past: past, ground: ground),
          borderRadius: BorderRadius.circular(AppRadii.group),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                3 + (style.forPhone ? 12 : 10),
                style.meetingPad,
                style.forPhone ? 12 : 10,
                style.meetingPad,
              ),
              child: LayoutBuilder(
                builder: (context, box) {
                  final soonStyle = style.text(
                    style.line,
                    ink,
                    weight: AppWeight.medium,
                    tabular: true,
                  );
                  final soonWords = inMinutes(start.difference(now));
                  // Where "in 20 min" would take more than half the
                  // line, it stands on a line of its own.
                  final soonApart =
                      soon &&
                      !calendarFits(
                        context,
                        soonWords,
                        soonStyle,
                        box.maxWidth / 2,
                      );
                  final soonText = Text(soonWords, style: soonStyle);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 2,
                    children: [
                      Row(
                        spacing: 6,
                        children: [
                          Expanded(
                            child: Text(
                              event.title,
                              maxLines: style.nameLines,
                              overflow: style.nameOverflow,
                              style: style.text(
                                style.title,
                                ink,
                                weight: AppWeight.semibold,
                              ),
                            ),
                          ),
                          if (soon && !soonApart) soonText,
                        ],
                      ),
                      if (soonApart) soonText,
                      Text(
                        line,
                        maxLines: style.nameLines,
                        overflow: style.nameOverflow,
                        style: style.text(style.line, ink, tabular: true),
                      ),
                    ],
                  );
                },
              ),
            ),
            PositionedDirectional(
              start: 0,
              top: 0,
              bottom: 0,
              width: 3,
              child: ColoredBox(color: color),
            ),
          ],
        ),
      ),
    );
  }
}

class _DayTask extends StatelessWidget {
  const _DayTask({
    required this.task,
    required this.actions,
    required this.style,
    required this.onTap,
  });

  final AgendaTask task;
  final CalendarActions actions;
  final CalendarDayStyle style;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return CalendarTap(
      key: ValueKey('calendar-task-${task.id}'),
      onTap: onTap,
      onMenu: switch (actions.taskMenu) {
        final menu? => (at) => menu(context, task, at, open: onTap),
        null => null,
      },
      label: task.words,
      child: Padding(
        padding: EdgeInsets.fromLTRB(8, style.rowPad, 10, style.rowPad),
        child: Row(
          spacing: style.forPhone ? 10 : 6,
          children: [
            CalendarTick(task: task, onChanged: actions.setDone),
            Expanded(
              child: Text(
                task.words,
                maxLines: style.nameLines,
                overflow: style.nameOverflow,
                style: taskWordsStyle(
                  palette,
                  done: task.done,
                  ahead: task.ahead,
                  size: style.title,
                ),
              ),
            ),
            if (task.time?.alert ?? false) const ReminderBell(),
            if (task.repeat case final rule? when !task.ahead && !task.tick)
              RepeatMark(rule: rule, color: palette.textTertiary),
          ],
        ),
      ),
    );
  }
}

class _DayTimedNote extends StatelessWidget {
  const _DayTimedNote({
    required this.note,
    required this.style,
    required this.onTap,
    this.edited,
  });

  final AgendaNote note;
  final CalendarDayStyle style;
  final VoidCallback onTap;

  /// For a meeting's note under its meeting: when it was last written in.
  final String? edited;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final edited = this.edited;
    return CalendarTap(
      key: ValueKey(
        '${edited == null ? 'calendar-note' : 'calendar-meeting-note'}-'
        '${note.note.id}',
      ),
      onTap: onTap,
      label: note.note.name,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          10,
          style.rowPad + 2,
          10,
          style.rowPad + 2,
        ),
        child: Row(
          spacing: style.forPhone ? 10 : 8,
          children: [
            KapyIcon(
              KapyIcons.noteOutlined,
              size: style.forPhone ? 16 : 14,
              color: palette.textSecondary,
            ),
            Expanded(
              child: Text(
                note.note.name,
                maxLines: style.nameLines,
                overflow: style.nameOverflow,
                style: style.text(style.title, palette.textPrimary),
              ),
            ),
            if (note.reminds) const ReminderBell(),
            if (edited != null)
              Text(edited, style: style.text(style.line, palette.textTertiary)),
          ],
        ),
      ),
    );
  }
}

class _AllDayChip extends StatelessWidget {
  const _AllDayChip({
    required this.event,
    required this.color,
    required this.style,
    required this.onTap,
  });

  final CalendarEvent event;
  final Color color;
  final CalendarDayStyle style;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return CalendarTap(
      key: ValueKey('calendar-meeting-${event.key}'),
      onTap: onTap,
      label: event.title,
      radius: 7,
      hover: false,
      child: Container(
        decoration: BoxDecoration(
          color: eventFill(color, palette),
          borderRadius: BorderRadius.circular(7),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                3 + (style.forPhone ? 9 : 7),
                style.forPhone ? 5 : 3,
                style.forPhone ? 10 : 8,
                style.forPhone ? 5 : 3,
              ),
              child: Text(
                event.title,
                maxLines: style.nameLines,
                overflow: style.nameOverflow,
                style: style.text(
                  style.chip,
                  eventInk(color, palette),
                  weight: AppWeight.medium,
                ),
              ),
            ),
            PositionedDirectional(
              start: 0,
              top: 0,
              bottom: 0,
              width: 3,
              child: ColoredBox(color: color),
            ),
          ],
        ),
      ),
    );
  }
}

/// A phone's or the page's day's notes after its hours (P01): one card of
/// the notes, each with its v2 highlight line.
class _DayNotes extends StatelessWidget {
  const _DayNotes({
    required this.notes,
    required this.region,
    required this.actions,
    required this.style,
    required this.pickUp,
  });

  final List<AgendaNote> notes;
  final CalendarRegion region;
  final CalendarActions actions;
  final CalendarDayStyle style;

  /// A note with a time, picked up where the day is planned in place.
  final Widget Function(CalendarDrag drag, String label, Widget child) pickUp;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final hairline = AppHairline.of(context);
    return Column(
      key: const ValueKey('calendar-day-notes'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CalendarHeading(
          title: 'Notes',
          count: notes.length,
          phone: style.forPhone,
        ),
        CalendarCard(
          children: [
            for (final (index, note) in notes.indexed) ...[
              if (index > 0)
                Container(
                  height: hairline,
                  margin: const EdgeInsets.symmetric(horizontal: 16),
                  color: palette.pageBorder,
                ),
              if (note.time == null)
                CalendarNoteRow(
                  note: note,
                  region: region,
                  phone: style.forPhone,
                  wraps: style.forPage,
                  onTap: () => actions.openNote(note.note.id),
                )
              else
                pickUp(
                  NoteDrag(note),
                  note.note.name,
                  CalendarNoteRow(
                    note: note,
                    region: region,
                    phone: style.forPhone,
                    wraps: style.forPage,
                    onTap: () => actions.openNote(note.note.id),
                  ),
                ),
            ],
          ],
        ),
      ],
    );
  }
}

/// A day's note in a list (V03, P01): its title and time, then one quiet
/// line of highlights.
class CalendarNoteRow extends StatelessWidget {
  const CalendarNoteRow({
    super.key,
    required this.note,
    required this.region,
    required this.onTap,
    this.phone = false,
    this.wraps = false,
  });

  final AgendaNote note;
  final CalendarRegion region;
  final VoidCallback onTap;
  final bool phone;

  /// Whether its title takes as many lines as it needs, rather than one.
  final bool wraps;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final glance = NoteGlance.of(note.note, null);
    final time = note.time;
    final highlight = noteHighlight(
      meeting: switch (note.meeting) {
        final meeting? => meetingMention(meeting, note.note.name, region),
        null => null,
      },
      tasks: glance.boxes,
      done: glance.done,
      firstWords: glance.line,
    );
    final small = phone ? (13.0, 17.0) : (12.0, 16.0);
    return CalendarTap(
      key: ValueKey('calendar-day-note-${note.note.id}'),
      onTap: onTap,
      label: note.note.name,
      radius: 0,
      child: Padding(
        padding: phone
            ? const EdgeInsets.symmetric(horizontal: 16, vertical: 13)
            : const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            LayoutBuilder(
              builder: (context, box) {
                final when = time == null
                    ? region.time(note.note.updatedAt.toLocal())
                    : region.minute(time.minute);
                final whenStyle = chromeStyle(
                  size: small.$1,
                  line: small.$2,
                  weight: AppWeight.regular,
                  color: palette.textTertiary,
                  tabular: true,
                );
                final title = Text(
                  note.note.name,
                  maxLines: wraps ? null : 1,
                  overflow: wraps
                      ? TextOverflow.visible
                      : TextOverflow.ellipsis,
                  style: chromeStyle(
                    size: phone ? 15 : 14,
                    line: phone ? 20 : 18,
                    weight: AppWeight.medium,
                    color: palette.textPrimary,
                  ),
                );
                final marks = [
                  if (note.reminds) const ReminderBell(),
                  Text(when, style: whenStyle),
                ];
                // Where the time would take more than half the line, it
                // goes under the title.
                if (!calendarFits(context, when, whenStyle, box.maxWidth / 2)) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 4,
                    children: [
                      title,
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        spacing: 6,
                        children: marks,
                      ),
                    ],
                  );
                }
                return Row(
                  spacing: 6,
                  children: [
                    Expanded(child: title),
                    ...marks,
                  ],
                );
              },
            ),
            if (highlight.isNotEmpty)
              Text(
                highlight,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: chromeStyle(
                  size: small.$1,
                  line: small.$2,
                  weight: AppWeight.regular,
                  color: palette.textSecondary,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A day with nothing on it: one line, and one more on how to fill it.
class CalendarEmptyDay extends StatelessWidget {
  const CalendarEmptyDay({super.key, this.style = CalendarDayStyle.panel});

  final CalendarDayStyle style;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          key: const ValueKey('calendar-panel-empty'),
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            Text(
              'Nothing on this day',
              textAlign: TextAlign.center,
              style: style.text(style.title, palette.textSecondary),
            ),
            Text(
              'Give a note or task a time to see it here.',
              textAlign: TextAlign.center,
              style: style.text(style.line, palette.textTertiary),
            ),
          ],
        ),
      ),
    );
  }
}

/// Whether a first run is still to show: the first time a calendar view
/// opens with nothing connected, where something can be.
bool offersCalendarIntro(CalendarSource source) =>
    !source.prefs.panelIntroSeen &&
    source.loaded &&
    source.accounts.isEmpty &&
    !source.prefs.deviceCalendarsOn &&
    (source.device != null || source.providers.isNotEmpty);

/// The first run (F13, V11, P05): one way to see meetings here, the
/// device's own calendars where it has them and the first account elsewhere,
/// with the others quiet. Where the system has said no, the one way is to
/// Settings. Its × puts it away for good; Settings › Calendars keeps every
/// way in.
class CalendarIntro extends StatelessWidget {
  const CalendarIntro({
    super.key,
    required this.source,
    this.style = CalendarDayStyle.panel,
  });

  final CalendarSource source;
  final CalendarDayStyle style;

  static String useLabel(CalendarKind kind) => switch (kind) {
    CalendarKind.apple => 'Use Apple Calendar',
    CalendarKind.android => "Use this $thisPhoneWord's calendars",
    _ => kind.label,
  };

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final device = source.device?.kind;
    final refused =
        device != null &&
        (source.deviceAccess == PermissionState.denied ||
            source.deviceAccess == PermissionState.restricted);
    final kinds = [
      ?device,
      for (final provider in source.providers) provider.kind,
    ];
    void use(CalendarKind kind) => unawaited(
      kind == device ? source.setDeviceCalendars(true) : source.connect(kind),
    );
    final idle = source.connecting == null;
    final buttons = [
      for (final (index, kind) in kinds.indexed)
        if (index == 0 && refused)
          CalendarButton(
            key: const ValueKey('calendar-intro-settings'),
            label: style.forPhone ? 'Open Settings' : 'Open System Settings',
            main: true,
            large: style.forPhone,
            onPressed: () => unawaited(source.openDeviceSettings()),
          )
        else
          CalendarButton(
            key: ValueKey('calendar-intro-${kind.name}'),
            label: kind == device ? useLabel(kind) : kind.label,
            main: index == 0,
            large: style.forPhone,
            onPressed: idle ? () => use(kind) : null,
          ),
    ];
    final title = Text(
      'See your meetings here',
      style: style.forPhone
          ? style.text(
              style.head,
              palette.textPrimary,
              weight: AppWeight.semibold,
            )
          : chromeStyle(
              size: 14,
              line: 18,
              weight: AppWeight.semibold,
              color: palette.textPrimary,
            ),
    );
    final line = Text(
      refused
          ? "Kapy Notes isn't allowed to see your calendars."
          : 'Your notes and tasks are already on the day.',
      key: const ValueKey('calendar-intro-line'),
      style: style.text(
        style.forPhone ? style.line : (13, 17),
        palette.textSecondary,
      ),
    );
    final close = CompactIconButton(
      key: const ValueKey('calendar-intro-close'),
      tooltip: 'Close',
      extent: style.forPhone ? 44 : 28,
      foregroundColor: palette.textTertiary,
      onPressed: () => source.prefs.panelIntroSeen = true,
      icon: const KapyIcon(KapyIcons.closeRounded, size: 16),
    );
    final head = Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: title),
        SizedBox(width: style.forPhone ? 24 : 20),
      ],
    );
    final problem = source.connecting == null ? source.connectProblem : null;
    final only = Text(
      source.connecting == CalendarKind.google
          ? '$googleBoxesHint.'
          : problem != null
          ? calendarConnectWords(problem)
          : source.changesEvents
          ? 'Drag an event to move it. Kapy Notes changes your calendars '
                'only when you do.'
          : 'Kapy Notes only reads your calendars.',
      key: const ValueKey('calendar-intro-note'),
      style: style.text(
        style.forPhone ? style.line : (12, 16),
        problem != null ? palette.dangerText : palette.textTertiary,
      ),
    );
    if (!style.forPhone) {
      return Stack(
        children: [
          // An inset card, as the phone's is, so its × reads as the card's
          // own and not as a second close beside the panel's.
          Container(
            key: const ValueKey('calendar-panel-intro'),
            margin: EdgeInsets.fromLTRB(style.inset - 2, 8, style.inset - 2, 6),
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            decoration: BoxDecoration(
              color: palette.cardBackground,
              borderRadius: BorderRadius.circular(AppRadii.card),
              boxShadow: listCardEdge(palette),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                head,
                const SizedBox(height: 6),
                line,
                const SizedBox(height: 14),
                buttons.first,
                if (buttons.length > 1) ...[
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, runSpacing: 8, children: buttons.sublist(1)),
                ],
                const SizedBox(height: 12),
                only,
              ],
            ),
          ),
          Positioned(
            top: 8 + 11,
            right: style.inset - 2 + 10,
            child: SizedBox.square(
              dimension: style.forPhone ? 44 : 28,
              child: close,
            ),
          ),
        ],
      );
    }
    return Stack(
      children: [
        Container(
          key: const ValueKey('calendar-panel-intro'),
          margin: EdgeInsets.fromLTRB(style.inset - 2, 16, style.inset - 2, 6),
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
          decoration: BoxDecoration(
            color: palette.cardBackground,
            borderRadius: BorderRadius.circular(AppRadii.card),
            boxShadow: listCardEdge(palette),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              head,
              const SizedBox(height: 6),
              line,
              const SizedBox(height: 16),
              buttons.first,
              if (buttons.length > 1) ...[
                const SizedBox(height: 8),
                Row(
                  spacing: 8,
                  children: [
                    for (final button in buttons.skip(1))
                      Expanded(child: button),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              only,
            ],
          ),
        ),
        Positioned(
          top: 16 + 8,
          right: style.inset - 2 + 8,
          child: SizedBox.square(
            dimension: style.forPhone ? 44 : 28,
            child: close,
          ),
        ),
      ],
    );
  }
}
