import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

import '../../calendar/calendar_agenda.dart';
import '../../calendar/calendar_model.dart';
import '../../calendar/calendar_prefs.dart';
import '../../calendar/calendar_region.dart';
import '../../calendar/calendar_source.dart';
import '../../calendar/calendar_times.dart';
import '../../core/haptics.dart';
import '../../core/platform.dart';
import '../../meetings/meeting_prefs.dart';
import '../../core/theme.dart';
import '../notes_list.dart' show listCardEdge;
import '../reminders/reminder_notices.dart';
import '../tasks/task_marks.dart';
import '../tasks/task_sheet.dart' show TaskEditorBack;
import 'calendar_when.dart';

/// Where the calendar's items lead, wired by the window.
class CalendarActions {
  const CalendarActions({
    required this.openNote,
    required this.openTask,
    required this.openInCalendar,
    required this.setDone,
    required this.connect,
    required this.when,
    this.meetingNote,
    this.meetingNoteOf,
    this.earlierNoteOf,
    this.meetingPrefs,
    this.taskPane,
    this.taskSheet,
    this.taskMenu,
    this.taskOnDay,
  });

  /// Opens a note in Notes.
  final ValueChanged<String> openNote;

  /// Opens a task in Tasks, with its Details.
  final ValueChanged<String> openTask;

  /// Opens the Calendar page at a day.
  final ValueChanged<DateTime> openInCalendar;

  /// Ticks or unticks a task in its note.
  final void Function(AgendaTask task, bool done) setDone;

  /// Where a calendar is connected: Settings › Calendars.
  final VoidCallback connect;

  /// Makes a meeting's note, or opens the one made already.
  final ValueChanged<CalendarEvent>? meetingNote;

  /// The note made from a meeting, this occurrence of it, when there is
  /// one: Meeting note then reads Open note.
  final String? Function(CalendarEvent event)? meetingNoteOf;

  /// The note of the last meeting with any of the same people, while "Link
  /// earlier notes with the same people" is on.
  final String? Function(CalendarEvent event)? earlierNoteOf;

  /// The person's choices about recording meetings, on a computer that
  /// records them: each meeting then says whether its call is asked about,
  /// recorded by itself, or let be.
  final MeetingPrefs? meetingPrefs;

  /// Opens When for a task's or a note's time, or an empty hour's new
  /// task or note.
  final CalendarWhen when;

  /// A task in the pane beside the calendar (KAP-1031): the Tasks page's
  /// own editor, under [back], the way to the day.
  final Widget Function(AgendaTask task, TaskEditorBack back)? taskPane;

  /// A task on a phone: the Tasks page's own sheet.
  final void Function(BuildContext context, AgendaTask task)? taskSheet;

  /// A task dropped on a day's All day, or on To plan with a null day:
  /// Remove time on its own day, on another day without an hour, or
  /// Remove from calendar, with Undo.
  final void Function(BuildContext context, AgendaTask task, DateTime? day)?
  taskOnDay;

  /// A task's menu at [at], from a right-click, the menu key or a long
  /// press, which a phone shows as a sheet; [open] is its Open task.
  final void Function(
    BuildContext context,
    AgendaTask task,
    Offset at, {
    VoidCallback? open,
  })?
  taskMenu;
}

/// Icons only the calendar draws.
class CalendarIcons {
  const CalendarIcons._();

  static const bell = KapyIconData(
    0xE1C0,
    HugeIcons.strokeRoundedNotification01,
  );
  static const clock = KapyIconData(0xE1C1, HugeIcons.strokeRoundedClock01);
  static const video = KapyIconData(0xE1C2, HugeIcons.strokeRoundedVideo01);
  static const people = KapyIconData(
    0xE1C3,
    HugeIcons.strokeRoundedUserMultiple,
  );
  static const place = KapyIconData(0xE1C4, HugeIcons.strokeRoundedLocation01);
  static const meetingNote = KapyIconData(
    0xE1C5,
    HugeIcons.strokeRoundedNoteEdit,
  );
}

const _shortWeekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];
const _shortMonths = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
const _months = [
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

String shortWeekday(DateTime day) => _shortWeekdays[day.weekday - 1];
String weekdayName(DateTime day) => _weekdays[day.weekday - 1];
String monthName(DateTime day) => _months[day.month - 1];

/// "Thu 10 Dec".
String shortDate(DateTime day) =>
    '${shortWeekday(day)} ${day.day} ${_shortMonths[day.month - 1]}';

/// "10 Dec".
String dayAndMonth(DateTime day) => '${day.day} ${_shortMonths[day.month - 1]}';

/// "Thursday 10 December".
String longDate(DateTime day) =>
    '${weekdayName(day)} ${day.day} ${monthName(day)}';

DateTime dateOf(DateTime at) => DateTime(at.year, at.month, at.day);

bool sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// "Today", "Tomorrow", "Yesterday", or "Thu 10 Dec".
String relativeDay(DateTime day, DateTime today) {
  final days = dateOf(day).difference(dateOf(today)).inHours ~/ 24;
  return switch (days) {
    0 => 'Today',
    1 => 'Tomorrow',
    -1 => 'Yesterday',
    _ => shortDate(day),
  };
}

/// "in 20 min" or "in 1 h 5 min" for a start [ahead] of now, within the hour
/// it's said for.
String inMinutes(Duration ahead) {
  final minutes = (ahead.inSeconds / 60).ceil();
  if (minutes < 60) return 'in $minutes min';
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  return rest == 0 ? 'in $hours h' : 'in $hours h $rest min';
}

/// The colour [event]'s calendar is shown in: the one picked in Settings,
/// or the calendar's own, or the first calendar colour.
Color eventColor(CalendarSource? source, CalendarEvent event) {
  if (source != null) {
    final calendars = [
      ...source.deviceCalendars,
      for (final account in source.accounts) ...source.calendarsOf(account),
    ];
    for (final calendar in calendars) {
      if (calendar.key == event.calendarKey) {
        return source.prefs.colorOf(calendar) ?? calendarColors.first;
      }
    }
  }
  return calendarColors.first;
}

/// Where a meeting happens, as a person reads it: its call's app, or else
/// its place.
String? eventPlace(CalendarEvent event) {
  final host = event.videoLink?.host.toLowerCase();
  if (host != null) {
    if (host == 'meet.google.com') return 'Google Meet';
    if (host.contains('teams.')) return 'Microsoft Teams';
    if (host.contains('zoom.us')) return 'Zoom';
  }
  final location = event.location?.trim();
  return location == null || location.isEmpty ? null : location;
}

/// A meeting's fill: a light tint of its calendar's own colour, or a deep
/// one in dark, opaque so no line shows through it; once it's over, the
/// past's grey, [DeskRoles.pastWash], so only what is over fades. Laid on
/// a [ground] it would melt into, as a phone's grey page, the grey steps
/// darker until it stands [pastWashRatio] apart from it.
Color eventFill(
  Color color,
  CalcPalette palette, {
  bool past = false,
  Color? ground,
}) {
  if (past) {
    var wash = palette.desk.pastWash;
    if (ground == null) return wash;
    for (var step = 0; step < 50; step++) {
      if (_contrast(wash, ground) >= pastWashRatio) break;
      wash = Color.lerp(wash, palette.textPrimary, 0.02)!;
    }
    return wash;
  }
  final (_, chroma, hue) = _lchOf(color);
  final dark = palette.brightness == Brightness.dark;
  return _fromLch(dark ? 0.32 : 0.92, math.min(chroma, 0.05), hue);
}

/// A meeting's words, its time and its place: a deep shade of its
/// calendar's own colour, or a pale one in dark, at [eventInkRatio] or
/// better on its [eventFill]; once it's over, [DeskRoles.past], stepped
/// toward the text until it reads at 4.5:1 or better on the past's fill
/// over [ground].
Color eventInk(
  Color color,
  CalcPalette palette, {
  bool past = false,
  Color? ground,
}) {
  if (past) {
    var ink = palette.desk.past;
    if (ground == null) return ink;
    final fill = eventFill(color, palette, past: true, ground: ground);
    for (var step = 0; step < 50; step++) {
      if (_contrast(ink, fill) >= 4.5) break;
      ink = Color.lerp(ink, palette.textPrimary, 0.05)!;
    }
    return ink;
  }
  final fill = eventFill(color, palette).computeLuminance();
  final (_, chroma, hue) = _lchOf(color);
  final dark = palette.brightness == Brightness.dark;
  final step = dark ? 0.02 : -0.02;
  for (var lightness = dark ? 0.88 : 0.40; ; lightness += step) {
    final ink = _fromLch(lightness, math.min(chroma * 0.75, 0.12), hue);
    final mine = ink.computeLuminance();
    final ratio = (math.max(mine, fill) + 0.05) / (math.min(mine, fill) + 0.05);
    if (ratio >= eventInkRatio || lightness <= 0 || lightness >= 1) {
      return ink;
    }
  }
}

/// How far a meeting's words stand from its fill: the board's least.
const double eventInkRatio = 7.34;

/// How far an ended meeting's grey stands from the page under it: as far as
/// #F1F1F1 from white.
const double pastWashRatio = 1.13;

double _contrast(Color a, Color b) {
  final x = a.computeLuminance(), y = b.computeLuminance();
  return (math.max(x, y) + 0.05) / (math.min(x, y) + 0.05);
}

/// [color] in Oklch: its lightness, chroma and hue in degrees.
(double, double, double) _lchOf(Color color) {
  double linear(double v) =>
      v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  final r = linear(color.r), g = linear(color.g), b = linear(color.b);
  final l = _cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b);
  final m = _cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b);
  final s = _cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b);
  final a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s;
  final bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s;
  return (
    0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
    math.sqrt(a * a + bb * bb),
    math.atan2(bb, a),
  );
}

double _cbrt(double v) =>
    v < 0 ? -math.pow(-v, 1 / 3).toDouble() : math.pow(v, 1 / 3).toDouble();

/// The colour of [lightness], [chroma] and [hue] (in radians) in Oklch,
/// its chroma lowered as far as it takes to show on a screen.
Color _fromLch(double lightness, double chroma, double hue) {
  double gamma(double v) =>
      v <= 0.0031308 ? 12.92 * v : 1.055 * math.pow(v, 1 / 2.4) - 0.055;
  for (var c = chroma; ; c = math.max(0, c - 0.004)) {
    final a = c * math.cos(hue), b = c * math.sin(hue);
    final l = math.pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3);
    final m = math.pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3);
    final s = math.pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3);
    final rgb = [
      4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
      -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
      -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
    ];
    if (c == 0 || rgb.every((v) => v >= -0.0005 && v <= 1.0005)) {
      final [r, g, b2] = [for (final v in rgb) gamma(v.clamp(0, 1))];
      return Color.from(alpha: 1, red: r, green: g, blue: b2);
    }
  }
}

/// The events of [from] to [to], read while this is on screen.
///
/// Showing it opens the calendars, and taking it away closes them, so they
/// are read, and read again every few minutes, only while something shows
/// them. With [foregroundOnly], as on a phone, they're closed too while the
/// app is out of sight, and opened again, and so read, when it's back.
class CalendarEvents extends StatefulWidget {
  const CalendarEvents({
    super.key,
    required this.source,
    required this.from,
    required this.to,
    required this.builder,
    this.foregroundOnly = false,
  });

  final CalendarSource? source;
  final DateTime from;
  final DateTime to;
  final Widget Function(BuildContext context, List<CalendarEvent> events)
  builder;
  final bool foregroundOnly;

  @override
  State<CalendarEvents> createState() => _CalendarEventsState();
}

class _CalendarEventsState extends State<CalendarEvents> {
  CalendarRangeView? _view;
  AppLifecycleListener? _lifecycle;

  /// Whether this holds the source open: not while the app is out of sight
  /// with [CalendarEvents.foregroundOnly].
  bool _open = false;

  @override
  void initState() {
    super.initState();
    _setOpen(true);
    _watch(refresh: false);
    if (widget.foregroundOnly) {
      _lifecycle = AppLifecycleListener(
        onHide: () => _setOpen(false),
        onShow: () => _setOpen(true),
      );
    }
  }

  void _setOpen(bool open) {
    if (open == _open) return;
    _open = open;
    final calendars = widget.source;
    if (open) {
      calendars?.open();
    } else {
      calendars?.close();
    }
  }

  void _watch({required bool refresh}) {
    _view?.dispose();
    final source = widget.source;
    if (source == null) {
      _view = null;
      return;
    }
    final read = source.window;
    _view = source.watchRange(widget.from, widget.to);
    if (refresh && !read.covers(CalendarWindow(widget.from, widget.to))) {
      source.refresh();
    }
  }

  @override
  void didUpdateWidget(CalendarEvents old) {
    super.didUpdateWidget(old);
    if (old.source != widget.source) {
      _view?.dispose();
      _view = null;
      if (_open) {
        old.source?.close();
        widget.source?.open();
      }
      _watch(refresh: false);
    } else if (old.from != widget.from || old.to != widget.to) {
      _watch(refresh: true);
    }
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    _view?.dispose();
    _setOpen(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final view = _view;
    if (view == null) return widget.builder(context, const []);
    return ValueListenableBuilder<List<CalendarEvent>>(
      valueListenable: view,
      builder: (context, events, _) => widget.builder(context, events),
    );
  }
}

/// [builder] at the time [now] gives, drawn again as each minute turns while
/// what it draws [showsToday], so the Now line, its time and words like "in
/// 20 min" keep time, and a new time zone shows within a minute.
///
/// It keeps time only while it is on screen with the app in sight: no timer
/// runs otherwise, and coming back draws it straight away. Only [builder]'s
/// part is drawn again, so a scroll, an open Details or a drag stays put.
class CalendarNow extends StatefulWidget {
  const CalendarNow({
    super.key,
    required this.now,
    required this.builder,
    this.showsToday,
  });

  final DateTime Function() now;

  /// Whether what is drawn at a time holds that time's day; always, when
  /// null.
  final bool Function(DateTime now)? showsToday;

  final Widget Function(BuildContext context, DateTime now) builder;

  /// How many are waiting for the next minute.
  @visibleForTesting
  static int get debugTicking => _CalendarNowState._ticking;

  @override
  State<CalendarNow> createState() => _CalendarNowState();
}

class _CalendarNowState extends State<CalendarNow> {
  static int _ticking = 0;

  late final AppLifecycleListener _lifecycle;
  Timer? _timer;
  bool _inSight = true;
  bool _onScreen = true;

  @override
  void initState() {
    super.initState();
    _inSight = switch (WidgetsBinding.instance.lifecycleState) {
      AppLifecycleState.hidden ||
      AppLifecycleState.paused ||
      AppLifecycleState.detached => false,
      _ => true,
    };
    _lifecycle = AppLifecycleListener(
      onHide: () {
        _inSight = false;
        _wait();
      },
      onShow: () {
        _inSight = true;
        _turn();
      },
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _onScreen = TickerMode.valuesOf(context).enabled;
    _wait();
  }

  @override
  void didUpdateWidget(CalendarNow old) {
    super.didUpdateWidget(old);
    _wait();
  }

  @override
  void dispose() {
    _stop();
    _lifecycle.dispose();
    super.dispose();
  }

  void _turn() {
    if (!mounted) return;
    setState(() {});
    _wait();
  }

  /// Sets the timer for the next minute, when this keeps time.
  void _wait() {
    _stop();
    if (!_inSight || !_onScreen) return;
    final now = widget.now();
    if (!(widget.showsToday?.call(now) ?? true)) return;
    const minute = Duration.microsecondsPerMinute;
    final into = now.microsecondsSinceEpoch % minute;
    _timer = Timer(Duration(microseconds: minute - into), () {
      _timer = null;
      _ticking--;
      _turn();
    });
    _ticking++;
  }

  void _stop() {
    final timer = _timer;
    if (timer == null) return;
    timer.cancel();
    _timer = null;
    _ticking--;
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, widget.now());
}

/// A row that answers a click and Return, with the tile the lists use under
/// the pointer and a ring under the keyboard.
class CalendarTap extends StatefulWidget {
  CalendarTap({
    super.key,
    required this.onTap,
    required this.child,
    this.label,
    double? radius,
    this.hover = true,
    this.hoverColor,
    this.onMenu,
  }) : radius = radius ?? AppRadii.group;

  final VoidCallback? onTap;

  /// Its menu at a point: a right-click, a long press on a touch screen,
  /// or the menu key or Shift+F10 at its corner.
  final ValueChanged<Offset>? onMenu;
  final Widget child;
  final String? label;
  final double radius;
  final bool hover;

  /// The fill under the pointer, where it isn't a card row's: a sidebar's
  /// rows take [DeskRoles.hover].
  final Color? hoverColor;

  @override
  State<CalendarTap> createState() => _CalendarTapState();
}

class _MenuIntent extends Intent {
  const _MenuIntent();
}

class _CalendarTapState extends State<CalendarTap> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final onTap = widget.onTap;
    final onMenu = widget.onMenu;
    return Semantics(
      button: onTap != null,
      label: widget.label,
      child: FocusableActionDetector(
        enabled: onTap != null,
        mouseCursor: onTap == null
            ? MouseCursor.defer
            : SystemMouseCursors.click,
        onShowHoverHighlight: (on) => setState(() => _hovered = on),
        onShowFocusHighlight: (on) => setState(() => _focused = on),
        shortcuts: onMenu == null
            ? null
            : const {
                SingleActivator(LogicalKeyboardKey.contextMenu): _MenuIntent(),
                SingleActivator(LogicalKeyboardKey.f10, shift: true):
                    _MenuIntent(),
              },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              onTap?.call();
              return null;
            },
          ),
          if (onMenu != null)
            _MenuIntent: CallbackAction<_MenuIntent>(
              onInvoke: (_) {
                final box = context.findRenderObject() as RenderBox?;
                if (box != null) {
                  onMenu(box.localToGlobal(box.size.bottomLeft(Offset.zero)));
                }
                return null;
              },
            ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          onSecondaryTapUp: onMenu == null
              ? null
              : (details) => onMenu(details.globalPosition),
          onLongPressStart: onMenu == null || !AppPlatform.isMobile
              ? null
              : (details) {
                  Haptics.held();
                  onMenu(details.globalPosition);
                },
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.radius),
              border: _focused
                  ? Border.all(color: palette.focusRing, width: 1.5)
                  : null,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: widget.hover && _hovered && onTap != null
                    ? widget.hoverColor ?? palette.cardRowHover
                    : null,
                borderRadius: BorderRadius.circular(widget.radius),
              ),
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}

/// A task's box, ticking it in its note. A repeating task's date ahead
/// has the repeat mark in its place, since only the next date is real; a
/// tick from before the latest has no box at all.
class CalendarTick extends StatelessWidget {
  const CalendarTick({super.key, required this.task, required this.onChanged});

  final AgendaTask task;
  final void Function(AgendaTask task, bool done)? onChanged;

  @override
  Widget build(BuildContext context) {
    if (task.ahead) {
      return SizedBox(
        key: ValueKey('calendar-ahead-${task.id}'),
        width: 20,
        height: 20,
        child: Center(
          child: KapyIcon(
            ReminderIcons.repeat,
            size: 14,
            color: context.palette.textTertiary,
          ),
        ),
      );
    }
    if (task.tick && !task.undoable) {
      return const SizedBox.square(dimension: 20);
    }
    final onChanged = this.onChanged;
    return Semantics(
      checked: task.done,
      label: task.words,
      button: true,
      excludeSemantics: true,
      onTap: onChanged == null ? null : () => onChanged(task, !task.done),
      child: GestureDetector(
        key: ValueKey('calendar-tick-${task.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: onChanged == null ? null : () => onChanged(task, !task.done),
        child: MouseRegion(
          cursor: onChanged == null
              ? MouseCursor.defer
              : SystemMouseCursors.click,
          child: SizedBox(
            width: 20,
            height: 20,
            child: Center(child: TaskTick(done: task.done)),
          ),
        ),
      ),
    );
  }
}

/// A task's words, struck through once it's ticked, at [size] and its line
/// height.
TextStyle taskWordsStyle(
  CalcPalette palette, {
  required bool done,
  (double, double) size = (13, 17),
  bool ahead = false,
  double weight = AppWeight.regular,
}) =>
    chromeStyle(
      size: size.$1,
      line: size.$2,
      weight: weight,
      color: done
          ? palette.textTertiary
          : ahead
          ? palette.textSecondary
          : palette.textPrimary,
    ).copyWith(
      decoration: done ? TextDecoration.lineThrough : null,
      decorationColor: palette.textTertiary,
    );

/// The bell a reminder carries, small and grey in a list.
class ReminderBell extends StatelessWidget {
  const ReminderBell({super.key, this.size = 13, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) => KapyIcon(
    CalendarIcons.bell,
    size: size,
    color: color ?? context.palette.textTertiary,
    semanticLabel: 'Reminds you',
  );
}

/// The orange bell on a grid's edge, where a note or task that reminds sits.
class ReminderPin extends StatelessWidget {
  const ReminderPin({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      width: 14,
      height: 14,
      decoration: BoxDecoration(
        color: palette.accentFill,
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: KapyIcon(
        CalendarIcons.bell,
        size: 9,
        color: palette.onAccent,
        semanticLabel: 'Reminds you',
      ),
    );
  }
}

/// One button of Details or the first run: the main action in the accent,
/// the rest on the raised fill.
class CalendarButton extends StatelessWidget {
  const CalendarButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.dot,
    this.main = false,
    this.large = false,
    this.round = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final KapyIconData? icon;

  /// A dot of this colour in the icon's place: red for recording.
  final Color? dot;
  final bool main;

  /// A phone sheet's or first run's: a full 48 high, words a step larger.
  final bool large;

  /// Drawn 34 high with round ends, as a phone sheet's Done beside its
  /// title, and pressed anywhere in the 44 high row it sits in.
  final bool round;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ink = main ? palette.onAccent : palette.textPrimary;
    final icon = this.icon;
    final dot = this.dot;
    final button = TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: Size(0, round ? 34 : (large ? 48 : 30)),
        padding: large || round
            ? const EdgeInsets.symmetric(horizontal: 16)
            : EdgeInsets.only(
                left: icon == null && dot == null ? 12 : 10,
                right: 12,
              ),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: main ? palette.accentFill : palette.controlBackground,
        foregroundColor: ink,
        shape: round
            ? const StadiumBorder()
            : RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadii.control),
              ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: large ? 8 : 6,
        children: [
          if (icon != null) KapyIcon(icon, size: large ? 18 : 14, color: ink),
          if (dot != null)
            SizedBox.square(
              dimension: large ? 18 : 14,
              child: Center(
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
                ),
              ),
            ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: chromeStyle(
              size: AppTypeScale.control,
              line: AppTypeScale.control + (large ? 5 : 4),
              weight: AppWeight.medium,
              color: ink,
            ),
          ),
        ],
      ),
    );
    if (!round) return button;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      excludeFromSemantics: true,
      onTap: onPressed,
      child: SizedBox(height: 44, child: Center(widthFactor: 1, child: button)),
    );
  }
}

/// What a day's note says under its title: how many tasks it holds and how
/// many are done, then its first words. A meeting's note leads with its
/// meeting in place of its first words: "● Standup · 2 tasks · 1 done".
String noteHighlight({
  required int tasks,
  required int done,
  required String? firstWords,
  String? meeting,
}) => [
  if (meeting != null) '● $meeting',
  if (tasks > 0) tasks == 1 ? '1 task' : '$tasks tasks',
  if (tasks > 0 && done > 0) '$done done',
  if (meeting == null) ?firstWords,
].join(' · ');

/// A time chip's words: "Today · 12:00".
String timeWords(CalendarTime time, CalendarRegion region, DateTime today) =>
    '${relativeDay(time.day, today)} · ${region.minute(time.minute)}';

/// A section's heading over its card: its name, and how many it holds.
class CalendarHeading extends StatelessWidget {
  const CalendarHeading({
    super.key,
    required this.title,
    this.count,
    this.phone = false,
  });

  final String title;
  final int? count;

  /// A phone's, a step larger (P01).
  final bool phone;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final count = this.count;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: chromeStyle(
                  size: phone ? 15 : 13,
                  line: phone ? 20 : 17,
                  weight: AppWeight.semibold,
                  color: palette.textPrimary,
                ),
              ),
            ),
          ),
          if (count != null)
            Text(
              '$count',
              style: TextRole.meta.inColor(
                palette.textTertiary,
                line: phone ? 17 : 16,
                touch: phone,
              ),
            ),
        ],
      ),
    );
  }
}

/// One card of hairline rows, as the lists draw them.
class CalendarCard extends StatelessWidget {
  const CalendarCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      decoration: BoxDecoration(
        color: palette.cardBackground,
        borderRadius: BorderRadius.circular(AppRadii.card),
        boxShadow: listCardEdge(palette),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

/// How many times its default height a line of words [size] stands at the
/// reader's text size: 1 at the default or smaller, 2 at twice the size. A
/// box drawn for a line at the default grows by it, so its words stay whole.
double calendarGrowth(BuildContext context, double size) =>
    math.max(1, MediaQuery.textScalerOf(context).scale(size) / size);

/// The reader's text size for words set side by side in columns [column]
/// wide, such as a week's days, down to where the widest of [words], each
/// in its style, still fits a column whole; never below the default.
TextScaler calendarFitted(
  BuildContext context,
  double column,
  Iterable<(String, TextStyle)> words,
) {
  var widest = 0.0;
  for (final (text, style) in words) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    widest = math.max(widest, painter.width);
    painter.dispose();
  }
  final scaler = MediaQuery.textScalerOf(context);
  if (widest == 0) return scaler;
  return scaler.clamp(maxScaleFactor: math.max(1, column / widest));
}

/// How many lines [text] takes in [style] wrapped at [width], at the
/// reader's text size.
int calendarLines(
  BuildContext context,
  String text,
  TextStyle style,
  double width,
) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
  )..layout(maxWidth: math.max(1, width));
  final lines = painter.computeLineMetrics().length;
  painter.dispose();
  return math.max(1, lines);
}

/// How many lines [text] takes in [style] wrapped at [width] with every
/// word whole: one, cut with an ellipsis, where a word alone is wider than
/// [width], so a narrow lane never breaks a word in two.
int calendarWholeLines(
  BuildContext context,
  String text,
  TextStyle style,
  double width,
) {
  final broken = text
      .split(RegExp(r'\s+'))
      .any((word) => !calendarFits(context, word, style, width));
  return broken ? 1 : calendarLines(context, text, style, width);
}

/// Whether [text] in [style] fits [width] whole at the reader's text size.
bool calendarFits(
  BuildContext context,
  String text,
  TextStyle style,
  double width,
) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
    maxLines: 1,
  )..layout();
  final fits = painter.width <= width;
  painter.dispose();
  return fits;
}

/// How much an event fades while its change waits on a question or on its
/// calendar ([CalendarLook.waiting]).
const calendarWaitingFade = 0.5;

/// Where an event was while a question about its change is open
/// ([CalendarLook.was]): its outline, dashed in its [color], over a faint
/// fill. Nothing in it can be pressed.
class CalendarWasOutline extends StatelessWidget {
  const CalendarWasOutline({
    super.key,
    required this.color,
    required this.radius,
    this.child,
  });

  final Color color;
  final double radius;

  /// What gives it its size, unseen: the event as it was drawn.
  final Widget? child;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: ExcludeSemantics(
      child: CustomPaint(
        foregroundPainter: _DashedOutline(color, radius),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(radius),
          ),
          child: child == null
              ? const SizedBox.expand()
              : Opacity(opacity: 0, child: child),
        ),
      ),
    ),
  );
}

class _DashedOutline extends CustomPainter {
  const _DashedOutline(this.color, this.radius);

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: 0.7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final outline = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(0.5),
          Radius.circular(radius),
        ),
      );
    for (final metric in outline.computeMetrics()) {
      for (var at = 0.0; at < metric.length; at += 7) {
        canvas.drawPath(metric.extractPath(at, at + 4), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_DashedOutline old) =>
      old.color != color || old.radius != radius;
}
