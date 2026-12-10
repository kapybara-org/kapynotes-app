import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../calendar/calendar_agenda.dart';
import '../../calendar/calendar_model.dart';
import '../../calendar/calendar_region.dart';
import '../../calendar/calendar_source.dart';
import '../../calendar/calendar_times.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../compact_icon_button.dart';
import '../side_panel.dart';
import 'calendar_details.dart';
import 'calendar_parts.dart';
import 'calendar_memory.dart';

/// The panel's width, as wide as Details.
const double calendarPanelWidth = CalendarDetails.width;

/// The calendar icon in the note's header, before Kapy AI: opens and closes
/// the panel, tonal while it's open.
class CalendarPanelButton extends StatelessWidget {
  const CalendarPanelButton({
    super.key,
    required this.window,
    required this.extent,
    required this.radius,
    this.shortcut,
  });

  final CalendarMemory window;
  final double extent;
  final double radius;
  final String? shortcut;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: window,
    builder: (context, _) {
      final palette = context.palette;
      final open = window.panelOpen;
      return CompactIconButton(
        key: const ValueKey('page-calendar'),
        tooltip: [
          open ? 'Close calendar' : 'Show calendar',
          ?shortcut,
        ].join('  '),
        extent: extent,
        radius: radius,
        selected: open,
        selectedBackground: palette.tonalBackground,
        foregroundColor: open ? palette.tonalForeground : null,
        onPressed: window.togglePanel,
        icon: const KapyIcon(KapyIcons.calendarDateOutlined, size: 16),
      );
    },
  );
}

/// The day beside a note (V02, F03, F15, F17): All day, the day's tasks with
/// no time under Anytime, then the hours with a Now line, and Open in
/// Calendar at the foot. A meeting opens its Details in place of the day.
///
/// It follows [day], the note's day in the day strip. While it's on screen
/// the calendars are open, and read again every few minutes. The first time
/// it opens with nothing connected, it offers to connect one (F13, V11).
class CalendarPanel extends StatefulWidget {
  const CalendarPanel({
    super.key,
    required this.window,
    required this.source,
    required this.agenda,
    required this.day,
    required this.actions,
    required this.now,
  });

  final CalendarMemory window;
  final CalendarSource? source;
  final CalendarAgenda agenda;
  final DateTime day;
  final CalendarActions actions;
  final DateTime Function() now;

  @override
  State<CalendarPanel> createState() => _CalendarPanelState();
}

class _CalendarPanelState extends State<CalendarPanel> {
  bool _introShown = false;

  @override
  void didUpdateWidget(CalendarPanel old) {
    super.didUpdateWidget(old);
    if (!sameDay(old.day, widget.day) && widget.window.panelPick != null) {
      scheduleMicrotask(() => widget.window.pickInPanel(null));
    }
  }

  @override
  void dispose() {
    if (_introShown) widget.source?.prefs.panelIntroSeen = true;
    super.dispose();
  }

  bool _offersIntro(CalendarSource source) =>
      !source.prefs.panelIntroSeen &&
      source.loaded &&
      source.accounts.isEmpty &&
      !source.prefs.appleCalendar &&
      (source.apple != null || source.providers.isNotEmpty);

  @override
  Widget build(BuildContext context) {
    final day = dateOf(widget.day);
    final source = widget.source;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SidePanelHeader(
          title: 'Calendar',
          actions: [
            CompactIconButton(
              key: const ValueKey('calendar-panel-close'),
              tooltip: 'Close calendar',
              extent: SidePanelHeader.button.extent,
              radius: SidePanelHeader.button.radius,
              onPressed: () => widget.window.setPanelOpen(false),
              icon: const KapyIcon(KapyIcons.closeRounded, size: 16),
            ),
          ],
        ),
        Expanded(
          child: CalendarEvents(
            source: source,
            from: day,
            to: DateTime(day.year, day.month, day.day + 1),
            builder: (context, events) => ListenableBuilder(
              listenable: Listenable.merge([widget.window, ?source]),
              builder: (context, _) {
                final pick = widget.window.panelPick;
                final now = widget.now();
                if (pick != null) {
                  return SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                    child: CalendarDetails(
                      pick: pick,
                      agenda: widget.agenda,
                      events: events,
                      source: source,
                      actions: widget.actions,
                      now: now,
                      back: sameDay(day, now) ? 'Today' : shortDate(day),
                      onBack: () => widget.window.pickInPanel(null),
                    ),
                  );
                }
                final intro = source != null && _offersIntro(source);
                if (intro) _introShown = true;
                return _PanelDay(
                  day: day,
                  now: now,
                  events: events,
                  source: source,
                  agenda: widget.agenda,
                  actions: widget.actions,
                  intro: intro ? _Intro(source: source) : null,
                  onPick: widget.window.pickInPanel,
                );
              },
            ),
          ),
        ),
        _OpenInCalendar(onPressed: () => widget.actions.openInCalendar(day)),
      ],
    );
  }
}

/// Every timed thing of the day in order, for the panel's run of hours.
sealed class _Timed {
  const _Timed(this.at);
  final DateTime at;
}

class _TimedMeeting extends _Timed {
  const _TimedMeeting(super.at, this.event);
  final CalendarEvent event;
}

class _TimedTask extends _Timed {
  const _TimedTask(super.at, this.task);
  final AgendaTask task;
}

class _TimedNote extends _Timed {
  const _TimedNote(super.at, this.note);
  final AgendaNote note;
}

class _PanelDay extends StatelessWidget {
  const _PanelDay({
    required this.day,
    required this.now,
    required this.events,
    required this.source,
    required this.agenda,
    required this.actions,
    required this.intro,
    required this.onPick,
  });

  final DateTime day;
  final DateTime now;
  final List<CalendarEvent> events;
  final CalendarSource? source;
  final CalendarAgenda agenda;
  final CalendarActions actions;
  final Widget? intro;
  final ValueChanged<CalendarPick?> onPick;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final region = CalendarRegion.of(context);
    final labelWidth = region.use24Hour ? 52.0 : 68.0;
    final today = sameDay(day, now);
    final allDay = [
      for (final event in events)
        if (event.allDay) event,
    ];
    final anytime = agenda.anytimeOn(day);
    final timed = <_Timed>[
      for (final event in events)
        if (!event.allDay) _TimedMeeting(eventStart(event), event),
      for (final task in agenda.timedTasksOn(day))
        _TimedTask(calendarTimeStart(task.time!), task),
      for (final note in agenda.timedNotesOn(day))
        _TimedNote(calendarTimeStart(note.time!), note),
    ];
    final order = {_TimedMeeting: 0, _TimedTask: 1, _TimedNote: 2};
    timed.sort((a, b) {
      final at = a.at.compareTo(b.at);
      return at != 0
          ? at
          : order[a.runtimeType]!.compareTo(order[b.runtimeType]!);
    });
    final overlapping = overlappingEvents(events);
    final upcoming = timed
        .whereType<_TimedMeeting>()
        .where((m) => m.at.isAfter(now))
        .firstOrNull;
    final empty = allDay.isEmpty && anytime.isEmpty && timed.isEmpty;

    final head = Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Row(
        spacing: 8,
        children: [
          Text(
            today ? 'Today' : weekdayName(day),
            style: chromeStyle(
              size: 13,
              line: 17,
              weight: AppWeight.semibold,
              color: palette.textPrimary,
            ),
          ),
          Text(
            today ? shortDate(day) : dayAndMonth(day),
            style: chromeStyle(
              size: 13,
              line: 17,
              weight: AppWeight.regular,
              color: palette.textTertiary,
            ),
          ),
        ],
      ),
    );

    if (empty && intro == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          head,
          const Expanded(child: _EmptyDay()),
        ],
      );
    }

    final rows = <Widget>[];
    String? lastLabel;
    var nowShown = !today;
    void nowLine() {
      nowShown = true;
      rows.add(_NowLine(label: region.time(now), width: labelWidth));
    }

    for (final item in timed) {
      if (!nowShown && item.at.isAfter(now)) nowLine();
      final label = region.time(item.at);
      final shown = label == lastLabel ? null : label;
      lastLabel = label;
      rows.add(
        _Slot(
          label: shown,
          width: labelWidth,
          top: item is _TimedMeeting ? 8 : 6,
          child: switch (item) {
            _TimedMeeting(:final event) => _PanelMeeting(
              event: event,
              color: eventColor(source, event),
              region: region,
              now: now,
              overlaps: overlapping.contains(event.key),
              soon:
                  identical(item, upcoming) &&
                  item.at.difference(now).inMinutes < 60,
              onTap: () => onPick(MeetingPick(event)),
            ),
            _TimedTask(:final task) => _PanelTask(
              task: task,
              actions: actions,
              onTap: () => onPick(TaskPick(task.id)),
            ),
            _TimedNote(:final note) => _PanelNote(
              note: note,
              onTap: () => actions.openNote(note.note.id),
            ),
          },
        ),
      );
    }
    if (!nowShown && timed.isNotEmpty) nowLine();

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ?intro,
          head,
          const SizedBox(height: 6),
          if (allDay.isNotEmpty)
            _Slot(
              label: 'All day',
              width: labelWidth,
              top: 4,
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final event in allDay)
                    _AllDayChip(
                      event: event,
                      color: eventColor(source, event),
                      onTap: () => onPick(MeetingPick(event)),
                    ),
                ],
              ),
            ),
          for (final (index, task) in anytime.indexed)
            _Slot(
              label: index == 0 ? 'Anytime' : null,
              width: labelWidth,
              top: 6,
              child: _PanelTask(
                task: task,
                actions: actions,
                onTap: () => onPick(TaskPick(task.id)),
              ),
            ),
          ...rows,
          if (empty)
            const Padding(
              padding: EdgeInsets.only(top: 40),
              child: _EmptyDay(),
            ),
        ],
      ),
    );
  }
}

/// One line of the panel: a time, or a word, in the first 52, and what's
/// on it.
class _Slot extends StatelessWidget {
  const _Slot({
    required this.label,
    required this.width,
    required this.top,
    required this.child,
  });

  final String? label;
  final double width;
  final double top;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final label = this.label;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 3, 16, 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          SizedBox(
            width: width,
            child: Padding(
              padding: EdgeInsets.only(top: top),
              child: label == null
                  ? null
                  : Text(
                      label,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.fade,
                      style: chromeStyle(
                        size: 12,
                        line: 16,
                        weight: AppWeight.regular,
                        color: palette.textTertiary,
                        tabular: true,
                      ),
                    ),
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

class _NowLine extends StatelessWidget {
  const _NowLine({required this.label, required this.width});

  final String label;
  final double width;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      key: const ValueKey('calendar-panel-now'),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Row(
        spacing: 6,
        children: [
          SizedBox(
            width: width,
            child: Text(
              label,
              style: chromeStyle(
                size: 12,
                line: 16,
                weight: AppWeight.medium,
                color: palette.textSecondary,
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

class _PanelMeeting extends StatelessWidget {
  const _PanelMeeting({
    required this.event,
    required this.color,
    required this.region,
    required this.now,
    required this.overlaps,
    required this.soon,
    required this.onTap,
  });

  final CalendarEvent event;
  final Color color;
  final CalendarRegion region;
  final DateTime now;
  final bool overlaps;
  final bool soon;
  final VoidCallback onTap;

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
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 3, color: past ? color.withAlpha(0x80) : color),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  child: Column(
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
                              style: chromeStyle(
                                size: 13,
                                line: 17,
                                weight: AppWeight.medium,
                                color: past
                                    ? palette.textSecondary
                                    : palette.textPrimary,
                              ),
                            ),
                          ),
                          if (soon)
                            Text(
                              inMinutes(start.difference(now)),
                              style: chromeStyle(
                                size: 12,
                                line: 16,
                                weight: AppWeight.medium,
                                color: palette.textSecondary,
                                tabular: true,
                              ),
                            ),
                        ],
                      ),
                      Text(
                        line,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: chromeStyle(
                          size: 12,
                          line: 16,
                          weight: AppWeight.regular,
                          color: past
                              ? palette.textTertiary
                              : palette.textSecondary,
                          tabular: true,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PanelTask extends StatelessWidget {
  const _PanelTask({
    required this.task,
    required this.actions,
    required this.onTap,
  });

  final AgendaTask task;
  final CalendarActions actions;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return CalendarTap(
      key: ValueKey('calendar-task-${task.id}'),
      onTap: onTap,
      label: task.words,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
        child: Row(
          spacing: 6,
          children: [
            CalendarTick(task: task, onChanged: actions.setDone),
            Expanded(
              child: Text(
                task.words,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: taskWordsStyle(palette, done: task.done),
              ),
            ),
            if (task.time?.alert ?? false) const ReminderBell(),
          ],
        ),
      ),
    );
  }
}

class _PanelNote extends StatelessWidget {
  const _PanelNote({required this.note, required this.onTap});

  final AgendaNote note;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return CalendarTap(
      key: ValueKey('calendar-note-${note.note.id}'),
      onTap: onTap,
      label: note.note.title,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
        child: Row(
          spacing: 8,
          children: [
            KapyIcon(
              KapyIcons.noteOutlined,
              size: 14,
              color: palette.textSecondary,
            ),
            Expanded(
              child: Text(
                note.note.title,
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
            if (note.reminds) const ReminderBell(),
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
    required this.onTap,
  });

  final CalendarEvent event;
  final Color color;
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
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: palette.trackBackground,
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
                style: chromeStyle(
                  size: 12,
                  line: 16,
                  weight: AppWeight.regular,
                  color: palette.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyDay extends StatelessWidget {
  const _EmptyDay();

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
              style: chromeStyle(
                size: 13,
                line: 17,
                weight: AppWeight.regular,
                color: palette.textSecondary,
              ),
            ),
            Text(
              'Give a note or task a time to see it here.',
              textAlign: TextAlign.center,
              style: chromeStyle(
                size: 12,
                line: 16,
                weight: AppWeight.regular,
                color: palette.textTertiary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The first run (F13, V11): one way to see meetings here, the Mac's own
/// calendars on a Mac and Google Calendar elsewhere, with the others quiet.
class _Intro extends StatelessWidget {
  const _Intro({required this.source});

  final CalendarSource source;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final kinds = [
      if (source.apple != null && AppPlatform.isMacOS) CalendarKind.apple,
      for (final provider in source.providers) provider.kind,
    ];
    void use(CalendarKind kind) => unawaited(
      kind == CalendarKind.apple
          ? source.setAppleCalendar(true)
          : source.connect(kind),
    );
    Widget button(CalendarKind kind, {bool main = false}) => CalendarButton(
      key: ValueKey('calendar-intro-${kind.name}'),
      label: kind == CalendarKind.apple ? 'Use Apple Calendar' : kind.label,
      main: main,
      onPressed: source.connecting == null ? () => use(kind) : null,
    );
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
          Text(
            'See your meetings here',
            style: chromeStyle(
              size: 14,
              line: 18,
              weight: AppWeight.semibold,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Your notes and tasks are already on the day.',
            style: chromeStyle(
              size: 13,
              line: 17,
              weight: AppWeight.regular,
              color: palette.textSecondary,
            ),
          ),
          const SizedBox(height: 14),
          if (kinds.isNotEmpty) button(kinds.first, main: true),
          if (kinds.length > 1) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [for (final kind in kinds.skip(1)) button(kind)],
            ),
          ],
          const SizedBox(height: 12),
          Text(
            'Kapy Notes only reads your calendars.',
            style: chromeStyle(
              size: 12,
              line: 16,
              weight: AppWeight.regular,
              color: palette.textTertiary,
            ),
          ),
        ],
      ),
    );
  }
}

class _OpenInCalendar extends StatelessWidget {
  const _OpenInCalendar({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            color: palette.separator,
            width: AppHairline.of(context),
          ),
        ),
      ),
      child: CalendarTap(
        key: const ValueKey('calendar-open-in-calendar'),
        onTap: onPressed,
        radius: 0,
        label: 'Open in Calendar',
        child: SizedBox(
          height: 48,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Open in Calendar',
                    style: chromeStyle(
                      size: 13,
                      line: 17,
                      weight: AppWeight.medium,
                      color: palette.textPrimary,
                    ),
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
    );
  }
}
