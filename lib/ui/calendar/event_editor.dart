import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../calendar/calendar_copies.dart';
import '../../calendar/calendar_model.dart';
import '../../calendar/calendar_region.dart';
import '../../calendar/calendar_source.dart';
import '../../calendar/calendar_writer.dart';
import '../../core/theme.dart';
import '../day_strip.dart' show showDayPicker;
import '../list_picker_dialog.dart';
import '../notes_grouping.dart' show firstWeekday;
import '../settings_rows.dart' show SettingsSwitch;
import 'calendar_details.dart' show peopleWords;
import 'calendar_parts.dart';
import 'change_event.dart';

/// The key of the meeting whose details are being changed, set by its
/// menu's Change… or the details' own Change, cleared on Done.
final ValueNotifier<String?> calendarChanging = ValueNotifier(null);

/// A meeting's details with each line editable where it is (P03 and the
/// panel): its title, day, time, all day and place, then who's invited,
/// which calendar takes the change, and Delete event. Done writes what
/// changed through [changeCalendarEvent]; nothing is written before.
class CalendarEventEditor extends StatefulWidget {
  const CalendarEventEditor({
    super.key,
    required this.event,
    required this.source,
    required this.sheet,
    required this.today,
  });

  final CalendarEvent event;
  final CalendarSource source;
  final bool sheet;
  final DateTime today;

  @override
  State<CalendarEventEditor> createState() => _CalendarEventEditorState();
}

class _CalendarEventEditorState extends State<CalendarEventEditor> {
  late final _title = TextEditingController(text: widget.event.title);
  late final _place = TextEditingController(text: widget.event.location ?? '');
  late DateTime _day;
  late int _start;
  late int _end;
  late bool _allDay;

  @override
  void initState() {
    super.initState();
    final start = eventStart(widget.event);
    final end = eventEnd(widget.event);
    _day = DateTime(start.year, start.month, start.day);
    _allDay = widget.event.allDay;
    _start = _allDay ? 9 * 60 : start.hour * 60 + start.minute;
    _end = _allDay ? 10 * 60 : _minutesOn(_day, end);
  }

  /// Minutes from [day]'s midnight to [at]'s clock, counting whole calendar
  /// days so a later day keeps its hour across a daylight change.
  int _minutesOn(DateTime day, DateTime at) {
    final days = DateTime.utc(
      at.year,
      at.month,
      at.day,
    ).difference(DateTime.utc(day.year, day.month, day.day)).inDays;
    return days * 24 * 60 + at.hour * 60 + at.minute;
  }

  /// The end chip's words: the clock, and the day when it isn't the start's,
  /// named as a time chip already names one.
  String _clockWords(CalendarRegion region, int minute) {
    final at = DateTime(_day.year, _day.month, _day.day, 0, minute);
    final clock = region.minute(at.hour * 60 + at.minute);
    if (sameDay(at, _day)) return clock;
    return '${relativeDay(at, widget.today)} · $clock';
  }

  @override
  void dispose() {
    _title.dispose();
    _place.dispose();
    super.dispose();
  }

  /// What the event becomes, as the lines say now.
  CalendarChange get _change {
    final event = widget.event;
    final title = _title.text.trim().isEmpty ? event.title : _title.text.trim();
    final place = _place.text.trim();
    final location = place.isEmpty
        ? (event.location == null ? null : '')
        : place;
    if (_allDay) {
      final days = event.allDay
          ? event.end.difference(event.start).inDays.clamp(1, 366)
          : 1;
      final start = DateTime.utc(_day.year, _day.month, _day.day);
      return CalendarChange(
        title: title,
        start: start,
        end: start.add(Duration(days: days)),
        allDay: true,
        location: location == '' && event.location == null ? null : location,
      );
    }
    final start = DateTime(_day.year, _day.month, _day.day, 0, _start);
    return CalendarChange(
      title: title,
      start: start.toUtc(),
      end: DateTime(_day.year, _day.month, _day.day, 0, _end).toUtc(),
      location: location,
    );
  }

  bool get _changed {
    final to = _change;
    final event = widget.event;
    return to.title != event.title ||
        to.allDay != event.allDay ||
        !to.start.isAtSameMomentAs(event.start) ||
        !to.end.isAtSameMomentAs(event.end) ||
        (to.location ?? '') != (event.location ?? '');
  }

  void _done() {
    calendarChanging.value = null;
    if (_changed) {
      unawaited(
        changeCalendarEvent(context, widget.source, widget.event, _change),
      );
    }
  }

  Future<void> _pickDay() async {
    final picked = await showDayPicker(
      context,
      today: widget.today,
      filled: _day,
      firstWeekday: firstWeekday(context),
      sheet: widget.sheet,
      title: 'Day',
    );
    if (picked != null && mounted) setState(() => _day = picked);
  }

  Future<void> _pickTime({required bool start}) async {
    final region = CalendarRegion.of(context);
    final first = start ? 0 : _start + 15;
    final options = [for (var m = first; m <= 24 * 60 - 15; m += 15) m];
    if (!start) options.add(24 * 60);
    final selected = start ? _start : _end;
    final picked = await showDialog<int>(
      context: context,
      builder: (context) => ListPickerDialog<int>(
        title: start ? 'Starts' : 'Ends',
        options: {...options, selected}.toList()..sort(),
        selected: selected,
        label: (minute) => _clockWords(region, minute),
        keyFor: (minute) => 'calendar-edit-time-$minute',
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (start) {
        final length = _end - _start;
        _start = picked;
        _end = picked + length;
      } else {
        _end = picked;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final region = CalendarRegion.of(context);
    final event = widget.event;
    final sheet = widget.sheet;
    final size = sheet ? AppTypeScale.body + 2 : AppTypeScale.body;
    final people = peopleWords(event);
    final guests = event.guests(ownAddresses(widget.source));
    final copies = copiesLine(widget.source, event);
    final behind = behindLine(widget.source, event);
    TextStyle line([Color? color]) => chromeStyle(
      size: size,
      line: size + 5,
      weight: AppWeight.regular,
      color: color ?? palette.textPrimary,
      tabular: true,
    );
    Widget row(KapyIconData icon, String label, Widget trailing) => Container(
      constraints: BoxConstraints(minHeight: sheet ? 52 : 44),
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: palette.separator,
            width: AppHairline.of(context),
          ),
        ),
      ),
      child: Row(
        children: [
          KapyIcon(icon, size: sheet ? 17 : 15, color: palette.textSecondary),
          SizedBox(width: sheet ? 14 : 10),
          Expanded(child: Text(label, style: line())),
          trailing,
        ],
      ),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            calendarChanging.value = null,
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): _done,
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _done,
      },
      child: FocusScope(
        child: Column(
          key: const ValueKey('calendar-event-editor'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              spacing: 12,
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('calendar-edit-title'),
                    controller: _title,
                    autofocus: !sheet,
                    textCapitalization: TextCapitalization.sentences,
                    onSubmitted: (_) => _done(),
                    style: chromeStyle(
                      size: sheet ? 22 : AppTypeScale.paneTitle,
                      line: (sheet ? 22 : AppTypeScale.paneTitle) + 6,
                      weight: AppWeight.semibold,
                      color: palette.textPrimary,
                    ),
                    cursorColor: palette.accent,
                    decoration: InputDecoration(
                      isDense: true,
                      filled: false,
                      contentPadding: const EdgeInsets.only(bottom: 6),
                      enabledBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: palette.separator),
                      ),
                      focusedBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: palette.accent),
                      ),
                    ),
                  ),
                ),
                CalendarButton(
                  key: const ValueKey('calendar-edit-done'),
                  label: 'Done',
                  main: true,
                  round: sheet,
                  onPressed: _done,
                ),
              ],
            ),
            SizedBox(height: sheet ? 10 : 8),
            row(
              KapyIcons.calendarDateOutlined,
              'Day',
              _Chip(
                key: const ValueKey('calendar-edit-day'),
                label: shortDate(_day),
                large: sheet,
                onPressed: _pickDay,
              ),
            ),
            if (!_allDay)
              row(
                CalendarIcons.clock,
                'Time',
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 8,
                  children: [
                    _Chip(
                      key: const ValueKey('calendar-edit-start'),
                      label: region.minute(_start),
                      large: sheet,
                      onPressed: () => _pickTime(start: true),
                    ),
                    Text('to', style: line(palette.textTertiary)),
                    _Chip(
                      key: const ValueKey('calendar-edit-end'),
                      label: _clockWords(region, _end),
                      large: sheet,
                      onPressed: () => _pickTime(start: false),
                    ),
                  ],
                ),
              ),
            MergeSemantics(
              child: GestureDetector(
                key: const ValueKey('calendar-edit-all-day'),
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _allDay = !_allDay),
                child: row(
                  CalendarIcons.clock,
                  'All day',
                  SettingsSwitch(value: _allDay),
                ),
              ),
            ),
            row(
              CalendarIcons.place,
              'Place',
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: sheet ? 200 : 180),
                child: IntrinsicWidth(
                  child: TextField(
                    key: const ValueKey('calendar-edit-place'),
                    controller: _place,
                    textAlign: TextAlign.end,
                    onSubmitted: (_) => _done(),
                    style: line(),
                    cursorColor: palette.accent,
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: 'Add a place',
                      hintStyle: line(palette.textTertiary),
                      filled: true,
                      fillColor: palette.controlBackground,
                      contentPadding: EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: sheet ? 9 : 6,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadii.control),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (people != null && guests > 0)
              row(
                CalendarIcons.people,
                'Guests',
                Flexible(
                  child: _Guests(
                    names: people,
                    count: guests,
                    style: line(palette.textSecondary),
                  ),
                ),
              ),
            for (final words in [?copies, ?behind])
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    KapyIcon(
                      KapyIcons.calendarOutlined,
                      size: 15,
                      color: palette.textTertiary,
                    ),
                    Expanded(
                      child: Text(
                        words,
                        style: chromeStyle(
                          size: AppTypeScale.caption + (sheet ? 2 : 0),
                          line: AppTypeScale.caption + (sheet ? 7 : 5),
                          weight: AppWeight.regular,
                          color: palette.textTertiary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            SizedBox(height: sheet ? 12 : 8),
            DeleteEventButton(event: event, source: widget.source),
          ],
        ),
      ),
    );
  }
}

/// Delete event, at the foot of a meeting's details.
class DeleteEventButton extends StatelessWidget {
  const DeleteEventButton({
    super.key,
    required this.event,
    required this.source,
  });

  final CalendarEvent event;
  final CalendarSource source;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Center(
      child: TextButton.icon(
        key: const ValueKey('calendar-details-delete'),
        onPressed: source.isChanging(event)
            ? null
            : () {
                calendarChanging.value = null;
                unawaited(deleteCalendarEvent(context, source, event));
              },
        icon: KapyIcon(
          KapyIcons.deleteOutlined,
          size: 16,
          color: palette.dangerText,
        ),
        label: Text(
          'Delete event',
          style: chromeStyle(
            size: AppTypeScale.body,
            line: AppTypeScale.body + 5,
            weight: AppWeight.medium,
            color: palette.dangerText,
          ),
        ),
      ),
    );
  }
}

/// Which calendar a change to [event] goes to, where it shows from more
/// than one: "Changes in Google Calendar. Outlook updates on its own."
String? copiesLine(CalendarSource source, CalendarEvent event) {
  final target = copyToChange(event);
  if (target == null) return null;
  final named = calendarNamed(source, target);
  final others = {
    for (final copy in [event, ...event.copies])
      if (copy.kind != target.kind) calendarNamed(source, copy),
  }.toList();
  if (others.isEmpty) return null;
  final rest = others.length == 1
      ? '${others.single} updates on its own'
      : '${others.sublist(0, others.length - 1).join(', ')} and '
            '${others.last} update on their own';
  return 'Changes in $named. $rest.';
}

/// A copy still at the old time after the hold: "Outlook still shows the
/// old time."
String? behindLine(CalendarSource source, CalendarEvent event) {
  final behind = source.behind(event);
  if (behind.isEmpty) return null;
  return '${calendarNamed(source, behind.first)} still shows the old time.';
}

class _Chip extends StatelessWidget {
  const _Chip({
    super.key,
    required this.label,
    required this.large,
    required this.onPressed,
  });

  final String label;
  final bool large;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final size = large ? AppTypeScale.body + 2 : AppTypeScale.body;
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        backgroundColor: palette.controlBackground,
        foregroundColor: palette.textPrimary,
        minimumSize: Size(0, large ? 40 : 30),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.control),
        ),
      ),
      child: Text(
        label,
        style: chromeStyle(
          size: size,
          line: size + 5,
          weight: AppWeight.regular,
          color: palette.textPrimary,
          tabular: true,
        ),
      ),
    );
  }
}

/// The guests' names when they fit whole on the row, else "3 guests".
class _Guests extends StatelessWidget {
  const _Guests({
    required this.names,
    required this.count,
    required this.style,
  });

  final String names;
  final int count;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final painter = TextPainter(
        text: TextSpan(text: names, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout(maxWidth: box.maxWidth);
      final fits = !painter.didExceedMaxLines;
      painter.dispose();
      return Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Text(
          fits || count < 2 ? names : '$count guests',
          key: const ValueKey('calendar-edit-guests'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        ),
      );
    },
  );
}
