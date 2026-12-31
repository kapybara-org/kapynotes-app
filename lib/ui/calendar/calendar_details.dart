import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../calendar/add_to_calendar.dart';
import '../../calendar/calendar_agenda.dart';
import '../../calendar/calendar_copies.dart';
import '../../calendar/calendar_model.dart';
import '../../calendar/calendar_region.dart';
import '../../calendar/calendar_source.dart';
import '../../calendar/calendar_times.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../meetings/meeting_prefs.dart';
import '../../meetings/meeting_rules.dart';
import '../context_menu.dart';
import '../meeting_control.dart' show meetingRed;
import '../notes_list.dart' show NoteGlance;
import 'add_to_calendar.dart';
import 'calendar_parts.dart';
import 'calendar_when.dart';
import 'calendar_memory.dart';
import 'event_editor.dart';

/// Details (F07): one card for a meeting, a task, a note or a reminder, with
/// one main action each, under a way back to the day. The same in the panel
/// and on the page, at most 372 wide, and as a phone's sheet (P03), where the
/// sheet itself is the way back and the buttons share its width.
class CalendarDetails extends StatelessWidget {
  const CalendarDetails({
    super.key,
    required this.pick,
    required this.agenda,
    required this.events,
    required this.source,
    required this.actions,
    required this.now,
    this.back,
    this.onBack,
    this.sheet = false,
  }) : assert(sheet || (back != null && onBack != null));

  static const double width = 372;

  final CalendarPick pick;
  final CalendarAgenda agenda;

  /// The events on screen, so a meeting's Details follows its changes.
  final List<CalendarEvent> events;
  final CalendarSource? source;
  final CalendarActions actions;
  final DateTime now;

  /// What the way back says: "Today", or the day, "Thu 10 Dec". None in a
  /// sheet.
  final String? back;
  final VoidCallback? onBack;
  final bool sheet;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final region = CalendarRegion.of(context);
    // A task is the Tasks page's own editor, which draws its own way back.
    if (pick case TaskPick(:final taskId)) {
      final task = agenda.task(taskId);
      final pane = actions.taskPane;
      final back = this.back;
      final onBack = this.onBack;
      return KeyedSubtree(
        key: const ValueKey('calendar-details'),
        child: task == null || pane == null || back == null || onBack == null
            ? const SizedBox.shrink()
            : CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.escape): onBack,
                },
                child: FocusScope(
                  autofocus: true,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: width),
                      child: pane(task, (label: back, onBack: onBack)),
                    ),
                  ),
                ),
              ),
      );
    }
    final body = switch (pick) {
      MeetingPick(:final event) => _meeting(
        context,
        events.where((e) => e.answersTo(event.key)).firstOrNull ?? event,
        region,
      ),
      TaskPick() => null,
      NotePick(:final noteId) => switch (agenda.note(noteId)) {
        final note? => _note(context, note, region),
        null => null,
      },
    };
    final back = this.back;
    final onBack = this.onBack;
    if (sheet || back == null || onBack == null) {
      return KeyedSubtree(
        key: const ValueKey('calendar-details'),
        child: body ?? const SizedBox.shrink(),
      );
    }
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): onBack},
      child: FocusScope(
        autofocus: true,
        child: Align(
          alignment: Alignment.topLeft,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: width),
            child: Column(
              key: const ValueKey('calendar-details'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CalendarTap(
                  key: const ValueKey('calendar-details-back'),
                  onTap: onBack,
                  label: 'Back to $back',
                  radius: AppRadii.small,
                  hover: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 4,
                      children: [
                        KapyIcon(
                          KapyIcons.chevronLeftRounded,
                          size: 14,
                          color: palette.textTertiary,
                        ),
                        Text(
                          back,
                          style: chromeStyle(
                            size: AppTypeScale.body,
                            line: AppTypeScale.body + 4,
                            weight: AppWeight.regular,
                            color: palette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                ?body,
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _meeting(
    BuildContext context,
    CalendarEvent event,
    CalendarRegion region,
  ) {
    final source = this.source;
    final changes =
        source != null &&
        source.changesEvents &&
        !source.isChanging(event) &&
        copyToChange(event) != null;
    if (changes) {
      return ValueListenableBuilder(
        valueListenable: calendarChanging,
        builder: (context, changing, _) => changing == event.key
            ? CalendarEventEditor(
                key: ValueKey('calendar-edit-${event.key}'),
                event: event,
                source: source,
                sheet: sheet,
                today: now,
              )
            : _meetingCard(context, event, region, source),
      );
    }
    return _meetingCard(context, event, region, null);
  }

  Widget _meetingCard(
    BuildContext context,
    CalendarEvent event,
    CalendarRegion region,
    CalendarSource? changes,
  ) {
    final start = eventStart(event);
    final end = eventEnd(event);
    final when = event.allDay
        ? relativeDay(start, now)
        : [
            relativeDay(start, now),
            region.span(start, end),
            if (start.isAfter(now) && start.difference(now).inMinutes < 60)
              inMinutes(start.difference(now)),
          ].join(' · ');
    final place = eventPlace(event);
    final people = peopleWords(event);
    final link = event.videoLink;
    final meetingNote = actions.meetingNote;
    final meetingPrefs = actions.meetingPrefs;
    final made = actions.meetingNoteOf?.call(event) != null;
    final earlier = switch (actions.earlierNoteOf?.call(event)) {
      final id? => agenda.note(id),
      null => null,
    };
    final copies = changes == null ? null : copiesLine(changes, event);
    final behind = changes == null ? null : behindLine(changes, event);
    return _Card(
      sheet: sheet,
      foot: changes == null
          ? null
          : DeleteEventButton(event: event, source: changes),
      lead: Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: eventColor(source, event),
            shape: BoxShape.circle,
          ),
        ),
      ),
      title: event.title,
      subtitle: when,
      rows: [
        if (place != null)
          _Row(
            icon: link == null ? CalendarIcons.place : CalendarIcons.video,
            text: place,
          ),
        if (people != null) _Row(icon: CalendarIcons.people, text: people),
        if (earlier != null)
          CalendarTap(
            key: const ValueKey('calendar-details-last-time'),
            onTap: () => actions.openNote(earlier.note.id),
            label: 'Last time: ${earlier.note.name}',
            radius: AppRadii.small,
            hover: false,
            child: _Row(
              icon: KapyIcons.noteOutlined,
              text: 'Last time: ${earlier.note.name}',
              detail: [
                relativeDay(earlier.day, now),
                ?stillOpen(agenda.openTasksIn(earlier.note.id)),
              ].join(' · '),
            ),
          ),
        for (final words in [?copies, ?behind])
          _Row(icon: KapyIcons.calendarOutlined, text: words),
      ],
      buttons: [
        CalendarButton(
          key: const ValueKey('calendar-details-meeting-note'),
          label: made ? 'Open note' : 'Meeting note',
          icon: CalendarIcons.meetingNote,
          main: true,
          large: sheet,
          onPressed: () => meetingNote?.call(event),
        ),
        if (link != null)
          CalendarButton(
            key: const ValueKey('calendar-details-join'),
            label: 'Join',
            icon: CalendarIcons.video,
            large: sheet,
            onPressed: () => unawaited(
              launchUrl(link, mode: LaunchMode.externalApplication),
            ),
          ),
        if (meetingPrefs != null && !event.allDay)
          _RecordChoice(event: event, prefs: meetingPrefs, large: sheet),
        if (changes != null)
          CalendarButton(
            key: const ValueKey('calendar-details-change'),
            label: 'Change',
            icon: KapyIcons.editOutlined,
            large: sheet,
            onPressed: () => calendarChanging.value = event.key,
          ),
      ],
    );
  }

  Widget _note(BuildContext context, AgendaNote note, CalendarRegion region) {
    final firstWords = NoteGlance.of(note.note, null).line;
    return _Card(
      sheet: sheet,
      lead: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: KapyIcon(
          KapyIcons.noteOutlined,
          size: 16,
          color: context.palette.textSecondary,
        ),
      ),
      title: note.note.name,
      subtitle: firstWords,
      rows: [
        _TimeRow(
          time: note.time,
          region: region,
          now: now,
          onPressed: (anchor) =>
              actions.when(context, WhenForNote(note), anchor: anchor),
        ),
      ],
      buttons: [
        CalendarButton(
          key: const ValueKey('calendar-details-open-note'),
          label: 'Open note',
          main: true,
          large: sheet,
          onPressed: () => actions.openNote(note.note.id),
        ),
        if (note.time case final time?)
          _AddButton(
            large: sheet,
            label: addToCalendarLabel,
            draft: CalendarDraft(
              title: note.note.name,
              day: time.day,
              minute: time.minute,
              noteName: note.note.name,
              sourceId: note.note.id,
            ),
          ),
      ],
    );
  }
}

/// "Send the deck is still open", or "Send the deck and 2 more are still
/// open"; null with none open.
String? stillOpen(List<AgendaTask> open) => switch (open.length) {
  0 => null,
  1 => '${open.first.words} is still open',
  final n => '${open.first.words} and ${n - 1} more are still open',
};

/// Who's in [event], as a person reads it: "Arjun Mehta, Nadia Khan and
/// you", or "Asha, Ben and 3 more". Null for a meeting with no one listed.
String? peopleWords(CalendarEvent event) {
  final others = [
    for (final person in event.attendees)
      if (!person.self)
        if (person.name?.trim() ?? person.email?.trim() case final name?
            when name.isNotEmpty)
          name,
  ];
  final you = event.attendees.any((person) => person.self);
  if (others.isEmpty) return null;
  final named = others.take(2).toList();
  final rest = others.length - named.length;
  final parts = [...named, if (rest > 0) '$rest more', if (you) 'you'];
  if (parts.length == 1) return parts.single;
  return '${parts.sublist(0, parts.length - 1).join(', ')} and ${parts.last}';
}

/// Add to calendar, beside a timed task's or note's main action.
class _AddButton extends StatelessWidget {
  const _AddButton({
    required this.draft,
    required this.large,
    required this.label,
  });

  final CalendarDraft draft;
  final bool large;
  final String label;

  @override
  Widget build(BuildContext context) => CalendarButton(
    key: const ValueKey('calendar-details-add-to-calendar'),
    label: label,
    icon: KapyIcons.calendarAddOutlined,
    large: large,
    onPressed: () => unawaited(addToCalendar(context, draft)),
  );
}

class _Card extends StatelessWidget {
  const _Card({
    required this.sheet,
    required this.lead,
    required this.title,
    this.subtitle,
    required this.rows,
    required this.buttons,
    this.foot,
  });

  /// Under the buttons: Delete event, where the event can be changed.
  final Widget? foot;

  final Widget lead;
  final String title;
  final String? subtitle;
  final List<Widget> rows;
  final List<Widget> buttons;
  final bool sheet;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final subtitle = this.subtitle;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 20, child: Center(child: lead)),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      title,
                      style: chromeStyle(
                        size: AppTypeScale.paneTitle,
                        line: AppTypeScale.paneTitle + 5,
                        weight: AppWeight.semibold,
                        color: palette.textPrimary,
                      ),
                    ),
                  ),
                  if (subtitle != null && subtitle.isNotEmpty)
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: chromeStyle(
                        size: AppTypeScale.body,
                        line: AppTypeScale.body + 5,
                        weight: AppWeight.regular,
                        color: palette.textSecondary,
                        tabular: true,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        for (final row in rows)
          Container(
            constraints: const BoxConstraints(minHeight: 40),
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: palette.separator,
                  width: AppHairline.of(context),
                ),
              ),
            ),
            child: row,
          ),
        const SizedBox(height: 14),
        if (sheet)
          Row(
            spacing: 8,
            children: [
              Expanded(child: buttons.first),
              ...buttons.skip(1),
            ],
          )
        else
          Wrap(spacing: 8, runSpacing: 8, children: buttons),
        if (foot case final foot?) ...[const SizedBox(height: 8), foot],
      ],
    );
  }
}

/// What this meeting's call does when it starts: asked about, recorded by
/// itself, or let be. It follows Settings › Meetings until chosen here, and
/// a repeating meeting keeps the choice for every time it comes round.
class _RecordChoice extends StatelessWidget {
  const _RecordChoice({
    required this.event,
    required this.prefs,
    required this.large,
  });

  final CalendarEvent event;
  final MeetingPrefs prefs;
  final bool large;

  static String _key(String value) => 'calendar-details-record-$value';

  /// What the button says the call will do.
  static String state(MeetingStart start) => switch (start) {
    MeetingStart.ask => 'Ask to record',
    MeetingStart.record => 'Records by itself',
    MeetingStart.never => 'Won’t record',
  };

  /// The menu's lines, as in Settings › Meetings.
  static String choice(MeetingStart start) => switch (start) {
    MeetingStart.ask => 'Ask me',
    MeetingStart.record => 'Record by itself',
    MeetingStart.never => 'Never',
  };

  Future<void> _choose(BuildContext context, MeetingStart now) async {
    final menu = (
      heading: 'When the call starts',
      groups: [
        [
          for (final (start, about) in [
            (MeetingStart.ask, 'A short question first'),
            (MeetingStart.record, 'Starts on its own'),
            (MeetingStart.never, 'Nothing records'),
          ])
            KapyMenuAction(
              value: start.name,
              label: choice(start),
              hint: about,
              checked: start == now,
            ),
        ],
      ],
    );
    final box = context.findRenderObject() as RenderBox?;
    final at = box == null || !box.hasSize
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    final picked = AppPlatform.hasPointer
        ? await showKapyContextMenu<String>(
            context: context,
            globalPosition: at == null
                ? Offset.zero
                : at.bottomLeft.translate(0, 4),
            avoidGlobalBounds: at,
            useRootNavigator: true,
            items: kapyMenuItems(menu, key: _key),
          )
        : await showKapyMenuSheet(
            context,
            menu,
            title: event.title,
            key: _key,
            useRootNavigator: true,
          );
    final start = MeetingStart.values
        .where((value) => value.name == picked)
        .firstOrNull;
    if (start == null) return;
    prefs.setMeetingStart(
      meetingSeriesKeys(event),
      start == prefs.start ? null : start,
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: prefs,
    builder: (context, _) {
      final now = prefs.meetingStart(meetingSeriesKeys(event)) ?? prefs.start;
      return Builder(
        builder: (context) => Semantics(
          label: 'When the call starts: ${state(now)}',
          button: true,
          excludeSemantics: true,
          child: CalendarButton(
            key: const ValueKey('calendar-details-record'),
            label: state(now),
            dot: now == MeetingStart.record ? meetingRed : null,
            large: large,
            onPressed: () => unawaited(_choose(context, now)),
          ),
        ),
      );
    },
  );
}

class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.text, this.detail});

  final KapyIconData icon;
  final String text;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final detail = this.detail;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 20,
          height: 17,
          child: Center(
            child: KapyIcon(icon, size: 15, color: palette.textTertiary),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text(
                text,
                style: chromeStyle(
                  size: AppTypeScale.body,
                  line: AppTypeScale.body + 5,
                  weight: AppWeight.regular,
                  color: palette.textPrimary,
                ),
              ),
              if (detail != null)
                Text(
                  detail,
                  style: chromeStyle(
                    size: AppTypeScale.caption,
                    line: AppTypeScale.caption + 4,
                    weight: AppWeight.regular,
                    color: palette.textTertiary,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The time chip, opening When: "Today · 12:00", tinted with a bell when it
/// reminds, or "Add a time" for something with none.
class _TimeRow extends StatelessWidget {
  const _TimeRow({
    required this.time,
    required this.region,
    required this.now,
    required this.onPressed,
  });

  final CalendarTime? time;
  final CalendarRegion region;
  final DateTime now;
  final void Function(Rect? anchor) onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final time = this.time;
    final reminds = time?.alert ?? false;
    final ink = reminds ? palette.accentText : palette.textPrimary;
    return Row(
      children: [
        SizedBox(
          width: 20,
          child: Center(
            child: KapyIcon(
              CalendarIcons.clock,
              size: 15,
              color: palette.textTertiary,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Builder(
          builder: (chip) => CalendarTap(
            key: const ValueKey('calendar-details-time'),
            radius: AppRadii.control,
            label: time == null ? 'Add a time' : null,
            onTap: () {
              final box = chip.findRenderObject() as RenderBox?;
              onPressed(
                box == null || !box.hasSize
                    ? null
                    : box.localToGlobal(Offset.zero) & box.size,
              );
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: time == null
                    ? null
                    : reminds
                    ? palette.accentFill.withAlpha(0x26)
                    : palette.selectedBackground,
                border: time == null
                    ? Border.all(
                        color: palette.separator,
                        width: AppHairline.of(context),
                      )
                    : null,
                borderRadius: BorderRadius.circular(AppRadii.control),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 5,
                children: [
                  if (time == null)
                    KapyIcon(
                      KapyIcons.addRounded,
                      size: 12,
                      color: palette.textSecondary,
                    )
                  else if (reminds)
                    ReminderBell(size: 12, color: palette.accentText),
                  Text(
                    time == null ? 'Add a time' : timeWords(time, region, now),
                    style: chromeStyle(
                      size: AppTypeScale.caption,
                      line: AppTypeScale.caption + 4,
                      weight: AppWeight.medium,
                      color: time == null ? palette.textSecondary : ink,
                      tabular: true,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
