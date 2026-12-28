import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../calendar/calendar_agenda.dart';
import '../../calendar/calendar_source.dart';
import '../../core/theme.dart';
import '../compact_icon_button.dart';
import '../side_panel.dart';
import 'calendar_day.dart';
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
        icon: const KapyIcon(KapyIcons.calendarDateOutlined, size: 17),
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
              builder: (context, _) => CalendarNow(
                now: widget.now,
                showsToday: (now) => sameDay(day, now),
                builder: (context, now) {
                  final pick = widget.window.panelPick;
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
                  final intro = source != null && offersCalendarIntro(source);
                  if (intro) _introShown = true;
                  return CalendarDay(
                    day: day,
                    now: now,
                    events: events,
                    source: source,
                    agenda: widget.agenda,
                    actions: widget.actions,
                    intro: intro ? CalendarIntro(source: source) : null,
                    onPick: widget.window.pickInPanel,
                  );
                },
              ),
            ),
          ),
        ),
        _OpenInCalendar(onPressed: () => widget.actions.openInCalendar(day)),
      ],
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
                    style: TextRole.control.inColor(
                      palette.textPrimary,
                      weight: AppWeight.medium,
                      line: 17,
                      touch: false,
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
