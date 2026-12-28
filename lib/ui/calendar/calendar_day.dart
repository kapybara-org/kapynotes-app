import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../calendar/calendar_agenda.dart';
import '../../calendar/calendar_model.dart';
import '../../calendar/calendar_region.dart';
import '../../calendar/calendar_source.dart';
import '../../core/permissions.dart';
import '../../core/theme.dart';
import '../../sync/device_name.dart' show thisPhoneWord;
import '../calendars_pane.dart' show calendarConnectWords, googleBoxesHint;
import '../notes_list.dart' show NoteGlance, listCardEdge;
import 'calendar_memory.dart';
import 'calendar_parts.dart';
import 'meeting_line.dart' show meetingMention;
import '../tasks/task_marks.dart';

/// The sizes one day's list is drawn at: the panel's beside a note, or a
/// phone's Calendar tab (P01), which is the same list a step larger.
class CalendarDayStyle {
  const CalendarDayStyle._({
    required this.forPhone,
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

  final bool forPhone;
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
/// phone carries on with the day's Notes in one card and [after], To plan's
/// row. A meeting or a task opens its Details through [onPick].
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

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, box) => _list(context, box.maxWidth));

  Widget _list(BuildContext context, double width) {
    final palette = context.palette;
    final region = CalendarRegion.of(context);
    final today = sameDay(day, now);
    final list = AgendaDay.of(agenda, day, events);
    final labelWidth = _labelWidth(context, style, [
      if (list.allDay.isNotEmpty || list.allDayTasks.isNotEmpty) 'All day',
      if (list.anytime.isNotEmpty) 'Anytime',
      for (final item in list.timed) region.time(item.at),
      region.time(now),
    ], least: region.use24Hour ? style.labelWidth24 : style.labelWidth12);
    // At the largest text, where the times would take over a third of the
    // line, each stands over what's on it and leaves it the whole line.
    final stacked = labelWidth > (width - 2 * style.inset) / 3;
    final notes = style.forPhone ? list.notes : const <AgendaNote>[];
    final empty = list.empty && notes.isEmpty;
    final soon = list.soonAfter(now);
    final nowAt = list.nowIndex(now);
    final inset = style.inset;

    final head = Padding(
      padding: EdgeInsets.fromLTRB(inset, style.forPhone ? 18 : 16, inset, 4),
      child: Wrap(
        spacing: 8,
        children: [
          Text(
            today ? 'Today' : weekdayName(day),
            style: style.text(
              style.head,
              palette.textPrimary,
              weight: AppWeight.semibold,
            ),
          ),
          Text(
            today ? shortDate(day) : dayAndMonth(day),
            style: style.text(style.head, palette.textTertiary),
          ),
        ],
      ),
    );
    final after = this.after;

    if (empty && intro == null) {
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

    final rows = <Widget>[];
    String? lastLabel;
    for (final (index, item) in list.timed.indexed) {
      if (index == nowAt) rows.add(nowLine());
      final label = region.time(item.at);
      final shown = label == lastLabel ? null : label;
      lastLabel = label;
      rows.add(
        slot(
          shown,
          item is TimedMeeting ? style.meetingPad + 1 : style.rowPad + 2,
          switch (item) {
            TimedMeeting(:final event) => CalendarDayMeeting(
              event: event,
              color: eventColor(source, event),
              region: region,
              now: now,
              style: style,
              overlaps: list.overlapping.contains(event.key),
              soon: identical(item, soon),
              onTap: () => onPick(MeetingPick(event)),
            ),
            TimedTask(:final task) => _DayTask(
              task: task,
              actions: actions,
              style: style,
              onTap: () => onPick(TaskPick(task.id)),
            ),
            TimedNote(:final note) => _DayTimedNote(
              note: note,
              style: style,
              onTap: () => actions.openNote(note.note.id),
            ),
          },
        ),
      );
      if (item is TimedMeeting) rows.addAll(notesOf(item.event));
    }
    if (nowAt == list.timed.length) rows.add(nowLine());

    return SingleChildScrollView(
      padding: EdgeInsets.only(bottom: bottom),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?intro,
          head,
          const SizedBox(height: 6),
          if (list.allDay.isNotEmpty)
            slot(
              'All day',
              style.forPhone ? 7 : 4,
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final event in list.allDay)
                    _AllDayChip(
                      event: event,
                      color: eventColor(source, event),
                      style: style,
                      onTap: () => onPick(MeetingPick(event)),
                    ),
                ],
              ),
            ),
          for (final event in list.allDay) ...notesOf(event),
          for (final (index, task) in list.allDayTasks.indexed)
            slot(
              index == 0 && list.allDay.isEmpty ? 'All day' : null,
              style.rowPad + 2,
              _DayTask(
                task: task,
                actions: actions,
                style: style,
                onTap: () => onPick(TaskPick(task.id)),
              ),
            ),
          for (final (index, task) in list.anytime.indexed)
            slot(
              index == 0 ? 'Anytime' : null,
              style.rowPad + 2,
              _DayTask(
                task: task,
                actions: actions,
                style: style,
                onTap: () => onPick(TaskPick(task.id)),
              ),
            ),
          ...rows,
          if (notes.isNotEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(inset, 24, inset, 0),
              child: _DayNotes(notes: notes, region: region, actions: actions),
            ),
          if (empty)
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
  }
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
          color: eventFill(color, palette.brightness, past: past),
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
                    palette.textSecondary,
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
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: style.text(
                                style.title,
                                past
                                    ? palette.textSecondary
                                    : palette.textPrimary,
                                weight: AppWeight.medium,
                              ),
                            ),
                          ),
                          if (soon && !soonApart) soonText,
                        ],
                      ),
                      if (soonApart) soonText,
                      Text(
                        line,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: style.text(
                          style.line,
                          past ? palette.textTertiary : palette.textSecondary,
                          tabular: true,
                        ),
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
              child: ColoredBox(color: past ? color.withAlpha(0x80) : color),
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
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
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
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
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
      radius: AppRadii.pill,
      hover: false,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: style.forPhone ? 11 : 9,
          vertical: style.forPhone ? 6 : 4,
        ),
        decoration: BoxDecoration(
          color: calendarChipFill(palette),
          borderRadius: BorderRadius.circular(AppRadii.pill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            Flexible(
              child: Text(
                event.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: style.text(style.chip, palette.textPrimary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A phone day's notes after its hours (P01): one card of the notes, each
/// with its v2 highlight line.
class _DayNotes extends StatelessWidget {
  const _DayNotes({
    required this.notes,
    required this.region,
    required this.actions,
  });

  final List<AgendaNote> notes;
  final CalendarRegion region;
  final CalendarActions actions;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final hairline = AppHairline.of(context);
    return Column(
      key: const ValueKey('calendar-day-notes'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CalendarHeading(title: 'Notes', count: notes.length, phone: true),
        CalendarCard(
          children: [
            for (final (index, note) in notes.indexed) ...[
              if (index > 0)
                Container(
                  height: hairline,
                  margin: const EdgeInsets.symmetric(horizontal: 16),
                  color: palette.pageBorder,
                ),
              CalendarNoteRow(
                note: note,
                region: region,
                phone: true,
                onTap: () => actions.openNote(note.note.id),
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
  });

  final AgendaNote note;
  final CalendarRegion region;
  final VoidCallback onTap;
  final bool phone;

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
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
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
/// Settings.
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
    final problem = source.connecting == null ? source.connectProblem : null;
    final only = Text(
      source.connecting == CalendarKind.google
          ? '$googleBoxesHint.'
          : problem != null
          ? calendarConnectWords(problem)
          : 'Kapy Notes only reads your calendars.',
      key: const ValueKey('calendar-intro-note'),
      style: style.text(
        style.forPhone ? style.line : (12, 16),
        problem != null ? palette.dangerText : palette.textTertiary,
      ),
    );
    if (!style.forPhone) {
      return Container(
        key: const ValueKey('calendar-panel-intro'),
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 18),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: palette.separator,
              width: AppHairline.of(context),
            ),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            title,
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
      );
    }
    return Container(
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
          title,
          const SizedBox(height: 6),
          line,
          const SizedBox(height: 16),
          buttons.first,
          if (buttons.length > 1) ...[
            const SizedBox(height: 8),
            Row(
              spacing: 8,
              children: [
                for (final button in buttons.skip(1)) Expanded(child: button),
              ],
            ),
          ],
          const SizedBox(height: 14),
          only,
        ],
      ),
    );
  }
}
