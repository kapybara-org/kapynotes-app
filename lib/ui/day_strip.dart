import 'back_forward.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/rendering.dart'
    show
        BoxHitTestEntry,
        BoxHitTestResult,
        BoxParentData,
        RenderProxyBox,
        RenderShiftedBox,
        RenderStack;
import 'package:flutter/services.dart'
    show KeyDownEvent, KeyRepeatEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import '../data/note.dart';
import 'chrome_capsule.dart';
import 'compact_icon_button.dart';
import 'context_menu.dart';
import 'floating_glass.dart';
import 'glass_motion.dart';
import 'notes_grouping.dart';
import 'sheet_grabber.dart';
import 'sidebar_timestamp.dart';
import 'tag_ui.dart' show PopoverAtPoint;
import 'touch_sheet.dart';

TextStyle _chrome(double size, double line, FontWeight weight, Color color) =>
    chromeStyle(
      size: size,
      line: line,
      weight: AppWeight.axisOf(weight),
      color: color,
    );

const _figures = [FontFeature.tabularFigures()];

/// A day as the keys of the week and the calendar name it: "2026-11-7".
String _date(DateTime day) => '${day.year}-${day.month}-${day.day}';

/// How many notes a day holds: "No notes", "1 note", "3 notes".
String _noteCount(int count) => switch (count) {
  0 => 'No notes',
  1 => '1 note',
  _ => '$count notes',
};

/// A day as a screen reader says it: "Today, Thursday, 19 November, 3 notes",
/// with no count where [notes] isn't known.
String _spoken(DateTime day, {required bool today, required int? notes}) => [
  if (today) 'Today',
  SidebarTimestamp.fullDay(day),
  if (notes != null) _noteCount(notes),
].join(', ');

/// A phone's or a regular touch layout's days: a phone note's week, or a
/// regular note's strip. A day has a dot for each of its notes, up to three,
/// and a tap on one picks it, with the notes on it.
class DayStrip extends StatefulWidget {
  const DayStrip({
    super.key,
    required this.today,
    required this.picked,
    required this.onPick,
    required this.notes,
    required this.displayTime,
    required this.firstWeekday,
    this.ownDay,
    this.regular = false,
  });

  /// The day the list shows as today.
  final DateTime today;

  /// The day last picked, which is filled; while none is, today is, only to
  /// mark it.
  final DateTime? picked;

  /// A day picked, with the notes on it, the earliest written first.
  final void Function(DateTime day, List<Note> notes) onPick;

  /// What the days count: the notes the list or the folder in front shows
  /// with its tags and Show, on any day.
  final List<Note> notes;
  final DateTime Function(DateTime) displayTime;

  /// The day a note was given, where it has one: those waiting for a later
  /// day have their dots on it, and no note of theirs sits on its last edit.
  final DateTime? Function(Note note)? ownDay;

  /// The [DateTime.weekday] the calendar's weeks start on.
  final int firstWeekday;

  /// A regular layout's note strip, on a touch screen wide enough for the
  /// list beside the note: ‹, then as many days as the width holds (seven,
  /// five or three), then ›, each day 44 across and 56 tall, weekday over
  /// date, and no month. The day picked, or today while none is, stays in the
  /// middle, filled. ‹ and › move the days by as many as are shown and leave
  /// the pick alone. A day tapped goes to [onPick] and comes to the middle,
  /// as does a day picked from outside.
  ///
  /// Otherwise a phone note's week: always seven days, the calendar week from
  /// [firstWeekday] that holds the picked day, each day its weekday over its
  /// date across the whole width, and no month. A day picked goes to
  /// [onPick], which lists its notes in a sheet, or with none offers a page
  /// to write on it. A swipe on it turns the weeks under the finger, a
  /// fling carries on for as many as its speed would, and it comes to rest on
  /// a whole week. It has no arrows, which read as Back on a phone.
  final bool regular;

  /// How many days a regular strip shows in [room], the width between its
  /// edges: seven from 396, five from 308 and otherwise three, each day
  /// 44 across between two 44 arrows.
  static int regularDaysIn(double room) => room >= 396
      ? 7
      : room >= 308
      ? 5
      : 3;

  @override
  State<DayStrip> createState() => _DayStripState();
}

/// How many of [notes] fall on each day that has any.
Map<DateTime, int> _countsByDay(
  List<Note> notes,
  DateTime Function(DateTime) displayTime,
  DateTime? Function(Note note)? ownDay,
) {
  final counts = <DateTime, int>{};
  final dayOf = noteDays(displayTime);
  for (final note in notes) {
    final day = dayOf(note, ownDay: ownDay?.call(note));
    counts[day] = (counts[day] ?? 0) + 1;
  }
  return counts;
}

/// The notes on [day], the earliest written first, so editing one never
/// moves it.
List<Note> _notesOn(
  DateTime day,
  List<Note> notes,
  DateTime Function(DateTime) displayTime,
  DateTime? Function(Note note)? ownDay,
) =>
    [
      for (final note in notes)
        if (noteDay(note, displayTime, ownDay: ownDay?.call(note)) == day) note,
    ]..sort(
      (a, b) => switch (a.createdAt.compareTo(b.createdAt)) {
        0 => a.id.compareTo(b.id),
        final order => order,
      },
    );

class _DayStripState extends State<DayStrip> {
  /// The day a regular strip is turned to, in the middle, while that is not
  /// the day picked or today: a day tapped, or the arrows' turn.
  DateTime? _centre;

  /// A phone's weeks, one a page, from the week that holds 1 January 1900.
  PageController? _weeks;

  /// The page [_turn] is turning the weeks to, until they are there.
  int? _turning;

  /// The first day of [day]'s calendar week.
  DateTime _weekStart(DateTime day) => DateTime(
    day.year,
    day.month,
    day.day - (day.weekday - widget.firstWeekday) % 7,
  );

  /// The first day of a phone's first page.
  DateTime get _firstWeek => _weekStart(DateTime(1900));

  /// The page of the week that holds [day].
  int _pageOf(DateTime day) {
    final first = _firstWeek;
    final week = _weekStart(day);
    return DateTime.utc(
          week.year,
          week.month,
          week.day,
        ).difference(DateTime.utc(first.year, first.month, first.day)).inDays ~/
        7;
  }

  /// The seven days of [page]'s week.
  List<DateTime> _weekOn(int page) {
    final first = _firstWeek;
    return [
      for (var index = 0; index < 7; index++)
        DateTime(first.year, first.month, first.day + 7 * page + index),
    ];
  }

  @override
  void initState() {
    super.initState();
    if (widget.regular) return;
    _weeks = PageController(
      initialPage: _pageOf(widget.picked ?? widget.today),
      keepPage: false,
    );
  }

  @override
  void dispose() {
    _weeks?.dispose();
    super.dispose();
  }

  /// A day picked brings its week into view, sliding there from the week
  /// beside it, as a page turned to the next day does.
  @override
  void didUpdateWidget(DayStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.regular) {
      if (widget.picked != oldWidget.picked) _centre = null;
      return;
    }
    final weeks = _weeks!;
    if (widget.picked case final picked? when picked != oldWidget.picked) {
      final page = _pageOf(picked);
      if (weeks.hasClients && weeks.page?.round() != page) {
        final by = page - weeks.page!.round();
        by.abs() == 1 ? _turn(by) : weeks.jumpToPage(page);
      }
    }
  }

  Map<DateTime, int> _counts() =>
      _countsByDay(widget.notes, widget.displayTime, widget.ownDay);

  /// A tap on [day] picks it.
  void _choose(DateTime day) => widget.onPick(
    day,
    _notesOn(day, widget.notes, widget.displayTime, widget.ownDay),
  );

  @override
  Widget build(BuildContext context) =>
      widget.regular ? _regularWeek() : _phoneWeek();

  /// A phone's week across the whole width, its seven days sharing it. The
  /// days are pages of weeks, which a swipe turns. With no arrows to press, a
  /// screen reader turns them with Previous week and Next week.
  Widget _phoneWeek() {
    final weeks = _weeks!;
    final today = widget.today;
    final counts = _counts();
    final picked = widget.picked;
    final filled = picked ?? today;
    final height = _Day.stackedHeight(MediaQuery.textScalerOf(context));
    // The fill is drawn once under the week's days, so it slides from the
    // day it left to the one picked.
    final still = MediaQuery.disableAnimationsOf(context);
    Widget week(BuildContext context, int page) {
      final days = _weekOn(page);
      final at = days.indexOf(filled);
      return Stack(
        children: [
          if (at >= 0)
            Positioned.fill(
              child: AnimatedAlign(
                alignment: Alignment(at / 3 - 1, 0),
                duration: still
                    ? Duration.zero
                    : const Duration(milliseconds: 250),
                curve: Curves.easeOutCubic,
                child: FractionallySizedBox(
                  key: const ValueKey('day-strip-fill'),
                  widthFactor: 1 / 7,
                  heightFactor: 1,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: context.palette.controlBackground,
                      borderRadius: BorderRadius.circular(7),
                    ),
                  ),
                ),
              ),
            ),
          Row(
            children: [
              for (final day in days)
                Expanded(
                  child: _Day(
                    key: ValueKey('day-strip-${_date(day)}'),
                    day: day,
                    today: day == today,
                    picked: day == picked,
                    filled: day == filled,
                    count: counts[day] ?? 0,
                    stacked: true,
                    onTap: () => _choose(day),
                  ),
                ),
            ],
          ),
        ],
      );
    }

    return Semantics(
      key: const ValueKey('day-strip-weeks'),
      container: true,
      customSemanticsActions: {
        const CustomSemanticsAction(label: 'Previous week'): () => _turn(-1),
        const CustomSemanticsAction(label: 'Next week'): () => _turn(1),
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: SizedBox(
          height: height,
          child: PageView.builder(
            controller: weeks,
            pageSnapping: false,
            physics: const _WeekScrollPhysics(),
            itemBuilder: week,
          ),
        ),
      ),
    );
  }

  /// A regular note's strip: ‹, the days with the middle one filled, ›.
  Widget _regularWeek() {
    final palette = context.palette;
    final today = widget.today;
    final picked = widget.picked;
    final filled = picked ?? today;
    final middle = _centre ?? filled;
    final counts = _counts();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: SizedBox(
        height: 60,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final count = DayStrip.regularDaysIn(constraints.maxWidth);
            final centre = (count - 1) ~/ 2;
            DateTime moved(int days) =>
                DateTime(middle.year, middle.month, middle.day + days);
            Widget arrow(
              String key,
              String tooltip,
              KapyIconData icon,
              int by,
            ) => CompactIconButton(
              key: ValueKey(key),
              tooltip: tooltip,
              semanticLabel: tooltip,
              extent: 44,
              radius: 10,
              onPressed: () => setState(() => _centre = moved(by * count)),
              icon: KapyIcon(icon, size: 16),
            );
            return Row(
              children: [
                arrow(
                  'day-strip-back',
                  'Earlier days',
                  KapyIcons.chevronLeftRounded,
                  -1,
                ),
                for (var index = 0; index < count; index++)
                  Expanded(
                    child: Center(
                      child: Builder(
                        builder: (context) {
                          final day = moved(index - centre);
                          return DecoratedBox(
                            decoration: BoxDecoration(
                              color: day == filled
                                  ? palette.controlBackground
                                  : null,
                              borderRadius: BorderRadius.circular(7),
                            ),
                            child: SizedBox(
                              width: 44,
                              height: 56,
                              child: _Day(
                                key: ValueKey('day-strip-${_date(day)}'),
                                day: day,
                                today: day == today,
                                picked: day == picked,
                                filled: day == filled,
                                count: counts[day] ?? 0,
                                stacked: true,
                                onTap: () {
                                  setState(() => _centre = day);
                                  _choose(day);
                                },
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                arrow(
                  'day-strip-forward',
                  'Later days',
                  KapyIcons.chevronRightRounded,
                  1,
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// A week's turn, by a screen reader or to a day picked elsewhere: [by]
  /// weeks on from the week the weeks are already turning to, or else the
  /// one in view, sliding there unless animations are off.
  void _turn(int by) {
    final weeks = _weeks!;
    final to = (_turning ?? weeks.page!.round()) + by;
    if (MediaQuery.disableAnimationsOf(context)) {
      weeks.jumpToPage(to);
      return;
    }
    _turning = to;
    unawaited(
      weeks
          .animateToPage(
            to,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOutCubic,
          )
          .whenComplete(() {
            if (_turning == to) _turning = null;
          }),
    );
  }
}

/// One day: in the navigator on one line, its weekday and date filled while
/// it is the day shown, with a dot under it for each of its notes up to
/// three; on a touch screen stacked, weekday over date. A day still to come
/// is as writable as any other.
class _Day extends StatefulWidget {
  const _Day({
    super.key,
    required this.day,
    required this.today,
    required this.picked,
    required this.filled,
    required this.count,
    required this.onTap,
    this.stacked = false,
  });

  /// How tall a phone's day is: its weekday, its date and its dots.
  static const double phoneHeight = 52;

  /// How tall a phone's day is with its text scaled by [scaler]: the
  /// weekday's 16 line, the date's 22, the 3 under them and the dots' 3, or
  /// [phoneHeight] where that is more. A whole number of points, so no
  /// fraction of the text's own rounding overflows it.
  static double stackedHeight(TextScaler scaler) => math.max(
    phoneHeight,
    (scaler.scale(12) * 16 / 12 + scaler.scale(16) * 22 / 16 + 6)
        .ceilToDouble(),
  );

  final DateTime day;
  final bool today;

  /// A phone's day: its weekday over its date, both in the day's colour,
  /// over a quiet fill while it is the note's, which its week draws, so the
  /// fill slides to the day picked.
  final bool stacked;

  /// Whether the list is narrowed to this day.
  final bool picked;

  /// Whether the fill marks it: the day picked or listed, or today while no
  /// day is.
  final bool filled;
  final int count;
  final VoidCallback onTap;

  @override
  State<_Day> createState() => _DayState();
}

class _DayState extends State<_Day> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final day = widget.day;
    final filled = widget.filled;
    final dots = math.min(widget.count, 3);
    final dotRow = SizedBox(
      height: 3,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          for (var dot = 0; dot < dots; dot++) ...[
            if (dot > 0) const SizedBox(width: 2),
            Container(
              width: 3,
              height: 3,
              decoration: BoxDecoration(
                color: widget.stacked
                    ? (filled ? palette.textSecondary : palette.textDivider)
                    : palette.textTertiary,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ],
      ),
    );
    // Today's date sits in the orange circle the calendar's week gives it,
    // a little past its line so the day keeps its height.
    final todaySize = MediaQuery.textScalerOf(context).scale(16) / 16 * 26;
    final column = widget.stacked
        ? Container(
            constraints: const BoxConstraints(minHeight: _Day.phoneHeight),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  SidebarTimestamp.shortWeekday(day),
                  maxLines: 1,
                  style: _chrome(
                    12,
                    16,
                    FontWeight.w400,
                    filled ? palette.textPrimary : palette.textTertiary,
                  ),
                ),
                Stack(
                  alignment: Alignment.center,
                  clipBehavior: Clip.none,
                  children: [
                    if (widget.today)
                      Positioned.fill(
                        child: OverflowBox(
                          minWidth: todaySize,
                          maxWidth: todaySize,
                          minHeight: todaySize,
                          maxHeight: todaySize,
                          child: DecoratedBox(
                            key: const ValueKey('day-strip-today'),
                            decoration: BoxDecoration(
                              color: palette.accentFill,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ),
                    Text(
                      '${day.day}',
                      maxLines: 1,
                      style: _chrome(
                        16,
                        22,
                        widget.today ? FontWeight.w600 : FontWeight.w500,
                        widget.today ? palette.onAccent : palette.textPrimary,
                      ).copyWith(fontFeatures: _figures),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                dotRow,
              ],
            ),
          )
        : Container(
            height: ChromeCapsule.inner,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: ChromeCapsule.innerFill(
              context,
              selected: filled,
              hovered: _hovered,
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Text(
                  SidebarTimestamp.weekdayAndDay(day),
                  maxLines: 1,
                  style: _chrome(
                    12,
                    16,
                    filled ? FontWeight.w500 : FontWeight.w400,
                    filled ? palette.textPrimary : palette.textSecondary,
                  ).copyWith(fontFeatures: _figures),
                ),
                Positioned(left: 0, right: 0, bottom: 2, child: dotRow),
              ],
            ),
          );
    return TextButton(
      onPressed: widget.onTap,
      onHover: (hovered) => setState(() => _hovered = hovered),
      style: TextButton.styleFrom(
        minimumSize: Size.zero,
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        visualDensity: VisualDensity.standard,
        overlayColor: Colors.transparent,
        splashFactory: NoSplash.splashFactory,
        shape: widget.stacked
            ? const RoundedRectangleBorder()
            : const StadiumBorder(),
        textStyle: _chrome(13, 16, FontWeight.w400, palette.textPrimary),
      ),
      child: Semantics(
        selected: widget.picked,
        label: _spoken(day, today: widget.today, notes: widget.count),
        excludeSemantics: true,
        child: column,
      ),
    );
  }
}

/// How a phone's weeks scroll: under the finger, and let go, on to rest on
/// the whole week nearest to where the fling's [_reach] takes them, and at
/// least the next one in its direction, as a page does. Up to the next week
/// they spring there; further, they slow to a stop on the week.
class _WeekScrollPhysics extends ScrollPhysics {
  const _WeekScrollPhysics({super.parent});

  /// How far a fling carries the weeks on: as far as it goes in this many
  /// seconds at its speed. An everyday swipe turns one week, a firm one two,
  /// and the hardest four. A scroll's own momentum goes much further (two
  /// weeks for an everyday swipe on an iPhone, months on Android), too far
  /// for a week with no month on it.
  static const double _reach = 0.15;

  @override
  _WeekScrollPhysics applyTo(ScrollPhysics? ancestor) =>
      _WeekScrollPhysics(parent: buildParent(ancestor));

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    final from = position.pixels;
    if ((velocity <= 0 && from <= position.minScrollExtent) ||
        (velocity >= 0 && from >= position.maxScrollExtent)) {
      return super.createBallisticSimulation(position, velocity);
    }
    final tolerance = toleranceFor(position);
    final week = position.viewportDimension;
    final page = from / week;
    var target = ((from + velocity * _reach) / week).roundToDouble();
    if (velocity > tolerance.velocity) {
      target = math.max(target, page.floorToDouble() + 1);
    } else if (velocity < -tolerance.velocity) {
      target = math.min(target, page.ceilToDouble() - 1);
    }
    final to = (target * week).clamp(
      position.minScrollExtent,
      position.maxScrollExtent,
    );
    if (to == from) return null;
    if ((to - from).abs() > week && (to - from).sign == velocity.sign) {
      return FrictionSimulation.through(
        from,
        to,
        velocity,
        tolerance.velocity * velocity.sign,
      );
    }
    return ScrollSpringSimulation(
      spring,
      from,
      to,
      velocity,
      tolerance: tolerance,
    );
  }
}

/// A month to pick a day from: the turned-to day in the same fill, today's
/// date in sage, and the rest plain. Any day can be picked, ahead or behind.
/// ‹ and › move a month.
class DayPicker extends StatefulWidget {
  const DayPicker({
    super.key,
    required this.month,
    required this.today,
    required this.filled,
    this.counts,
    required this.firstWeekday,
    required this.onPicked,
    this.sheet = false,
  });

  /// The month it opens on, as its first day.
  final DateTime month;
  final DateTime today;
  final DateTime filled;

  /// How many notes each day holds, which marks the days with any; null
  /// where the picker isn't about notes, which then names no count.
  final Map<DateTime, int> Function(Iterable<DateTime> days)? counts;
  final int firstWeekday;
  final ValueChanged<DateTime> onPicked;

  /// Inside a phone's sheet (M12): the month's name with Today beside it,
  /// days the sheet's width across, and a swipe to the month either side.
  final bool sheet;

  @override
  State<DayPicker> createState() => _DayPickerState();
}

class _DayPickerState extends State<DayPicker> {
  late DateTime _month = widget.month;

  void _page(int by) =>
      setState(() => _month = DateTime(_month.year, _month.month + by));

  @override
  Widget build(BuildContext context) {
    final sheet = widget.sheet;
    final extent = sheet ? 44.0 : 32.0;
    final palette = context.palette;
    final weekdays = MaterialLocalizations.of(context).narrowWeekdays;
    final month = _month;
    final today = widget.today;
    final length = DateTime(month.year, month.month + 1, 0).day;
    final days = [
      for (var date = 1; date <= length; date++)
        DateTime(month.year, month.month, date),
    ];
    final counts = widget.counts?.call(days);
    final cells = <DateTime?>[
      ...List.filled((month.weekday - widget.firstWeekday) % 7, null),
      ...days,
    ];

    Widget cell(DateTime? day) {
      if (day == null) return SizedBox(width: extent, height: extent);
      final filled = day == widget.filled;
      final notes = counts?[day] ?? 0;
      final (weight, color) = filled
          ? (FontWeight.w500, palette.tonalForeground)
          : day == today
          ? (FontWeight.w500, palette.accentText)
          : notes > 0
          ? (FontWeight.w400, palette.textPrimary)
          : (FontWeight.w400, palette.textTertiary);
      return TextButton(
        key: ValueKey('day-month-${_date(day)}'),
        // The keyboard starts on the day shown, so Return picks it again
        // and the arrows go from there.
        autofocus: filled && !sheet,
        onPressed: () => widget.onPicked(day),
        style: ButtonStyle(
          fixedSize: WidgetStatePropertyAll(
            sheet ? Size.fromHeight(extent) : Size.square(extent),
          ),
          minimumSize: const WidgetStatePropertyAll(Size.zero),
          padding: const WidgetStatePropertyAll(EdgeInsets.zero),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.standard,
          splashFactory: NoSplash.splashFactory,
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          foregroundColor: WidgetStatePropertyAll(color),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => filled
                ? palette.tonalBackground
                : states.contains(WidgetState.hovered)
                ? palette.controlBackground
                : null,
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          textStyle: WidgetStatePropertyAll(
            (sheet
                    ? _chrome(17, 22, weight, color)
                    : _chrome(13, 16, weight, color))
                .copyWith(fontFeatures: _figures),
          ),
        ),
        child: Semantics(
          selected: filled,
          label: _spoken(
            day,
            today: day == today,
            notes: counts == null ? null : notes,
          ),
          excludeSemantics: true,
          child: Text('${day.day}'),
        ),
      );
    }

    Widget spaced(List<Widget> children) => Row(
      children: [
        for (var index = 0; index < children.length; index++) ...[
          if (index > 0) const SizedBox(width: 4),
          sheet ? Expanded(child: children[index]) : children[index],
        ],
      ],
    );

    final monthName = SidebarTimestamp.monthName(month);
    final header = sheet
        ? Row(
            children: [
              Expanded(
                child: Text(
                  month.year == today.year
                      ? monthName
                      : '$monthName ${month.year}',
                  key: const ValueKey('day-month-name'),
                  style: _chrome(15, 20, FontWeight.w500, palette.textPrimary),
                ),
              ),
              TextButton(
                key: const ValueKey('day-month-today'),
                onPressed: () => widget.onPicked(today),
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  backgroundColor: palette.controlBackground,
                  foregroundColor: palette.textPrimary,
                  textStyle: _chrome(
                    14,
                    18,
                    FontWeight.w400,
                    palette.textPrimary,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: const Text('Today'),
              ),
            ],
          )
        : Row(
            children: [
              Expanded(
                child: Text(
                  '$monthName ${month.year}',
                  style: _chrome(13, 16, FontWeight.w400, palette.textPrimary),
                ),
              ),
              CompactIconButton(
                key: const ValueKey('day-month-back'),
                tooltip: 'Previous month',
                extent: 24,
                onPressed: () => _page(-1),
                icon: const KapyIcon(KapyIcons.chevronLeftRounded, size: 16),
              ),
              const SizedBox(width: 4),
              CompactIconButton(
                key: const ValueKey('day-month-forward'),
                tooltip: 'Next month',
                extent: 24,
                onPressed: () => _page(1),
                icon: const KapyIcon(KapyIcons.chevronRightRounded, size: 16),
              ),
            ],
          );
    final grid = Column(
      key: const ValueKey('day-month'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header,
        SizedBox(height: sheet ? 16 : 8),
        ExcludeSemantics(
          child: spaced([
            for (var column = 0; column < 7; column++)
              SizedBox(
                width: 32,
                child: Text(
                  weekdays[(widget.firstWeekday + column) % 7],
                  textAlign: TextAlign.center,
                  style: sheet
                      ? _chrome(13, 16, FontWeight.w400, palette.textTertiary)
                      : _chrome(11, 12, FontWeight.w400, palette.textTertiary),
                ),
              ),
          ]),
        ),
        for (var start = 0; start < cells.length; start += 7) ...[
          const SizedBox(height: 4),
          spaced([
            for (var index = start; index < start + 7; index++)
              cell(index < cells.length ? cells[index] : null),
          ]),
        ],
      ],
    );
    if (sheet) {
      return Semantics(
        label: '$monthName ${month.year}',
        onIncrease: () => _page(1),
        onDecrease: () => _page(-1),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragEnd: (details) => switch (details.primaryVelocity) {
            final speed? when speed < -200 => _page(1),
            final speed? when speed > 200 => _page(-1),
            _ => null,
          },
          child: grid,
        ),
      );
    }
    return BackForwardArea(
      onStep: (step) {
        _page(step == BackForwardStep.back ? -1 : 1);
        return true;
      },
      child: FloatingGlass(
        role: GlassRole.thick,
        look: GlassLook.of(context),
        radius: 18,
        child: Material(
          type: MaterialType.transparency,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: SizedBox(
              width: 7 * 32 + 6 * 4,
              child: BackForwardSlide(child: grid),
            ),
          ),
        ),
      ),
    );
  }
}

/// Asks for a day on a month to pick from, and gives the day picked: Move to
/// another day, or what [title] says. In the middle of the window, or on a
/// touch screen as a sheet over the dimmed page under its name (M12), a
/// centred card at regular width.
Future<DateTime?> showDayPicker(
  BuildContext context, {
  required DateTime today,
  required DateTime filled,
  required int firstWeekday,
  bool sheet = false,
  String title = 'Move to another day',
  Map<DateTime, int> Function(Iterable<DateTime> days)? counts,
}) {
  Widget picker(BuildContext context) => DayPicker(
    month: DateTime(filled.year, filled.month),
    today: today,
    filled: filled,
    counts: counts,
    firstWeekday: firstWeekday,
    sheet: sheet,
    onPicked: (day) => Navigator.of(context).pop(day),
  );
  if (!sheet) {
    return showDialog<DateTime>(
      context: context,
      barrierColor: Colors.transparent,
      builder: (context) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        child: picker(context),
      ),
    );
  }
  return showTouchSheet<DateTime>(
    context,
    backgroundColor: null,
    builder: (context) => SafeArea(
      top: false,
      child: Padding(
        key: const ValueKey('day-sheet'),
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetGrabber(),
            Text(title, style: surfaceTitleStyle(context.palette)),
            const SizedBox(height: 20),
            picker(context),
          ],
        ),
      ),
    ),
  );
}

/// The forms the day takes at rest at the start of the toolbar row, the
/// first that fits its room: "‹ Fri 21 Nov ›", then "‹ Fri 21 ›", then
/// "Fri 21" alone, which still opens the navigator and steps with ← and →.
/// ‹ and › never stand without the day between them.
enum DayRest {
  whole(arrows: true, month: true),
  short(arrows: true, month: false),
  day(arrows: false, month: false);

  const DayRest({required this.arrows, required this.month});

  final bool arrows;
  final bool month;
}

/// Puts the [DayNavigator] under it at the start of the toolbar row, after
/// the way to the list and New, in [rest] form: it grows open rightwards
/// from its left edge, over what follows it, rather than leftwards.
class DayLeads extends InheritedWidget {
  const DayLeads({
    super.key,
    required this.rest,
    this.maxWidth,
    required super.child,
  });

  final DayRest rest;

  /// The most the capsule may take, where the row leaves less than the day
  /// stands. The label gives way; previous and next stay.
  final double? maxWidth;

  static DayLeads? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DayLeads>();

  static DayRest? of(BuildContext context) => maybeOf(context)?.rest;

  @override
  bool updateShouldNotify(DayLeads oldWidget) =>
      rest != oldWidget.rest || maxWidth != oldWidget.maxWidth;
}

/// The page's day in the toolbar row (Liquid Glass, Final M1): "‹ Fri 21
/// Nov ›" at rest, where ‹ and › step a day.
///
/// Clicked or focused, never merely pointed at (resting the pointer on it
/// says what a click does), it grows leftwards from its right edge into the
/// navigator, "Nov ⌄ ‹ Thu 20 · Fri 21 · Sat 22 ›", each day with a dot for
/// each of its notes up to three, floating over what is beside it so nothing
/// moves; short of room back to the row's start ([RowStart]) it takes a
/// shorter form rather than reach under the rail or the list. "Nov ⌄" opens
/// the month. It closes [closeDelay] after the pointer leaves it, unless the
/// month is open or the keyboard is inside it; Escape closes it and leaves
/// the keyboard on the date. ← and → step a day while the keyboard is on it.
class DayNavigator extends StatefulWidget {
  const DayNavigator({
    super.key,
    required this.today,
    required this.picked,
    required this.onPick,
    required this.notes,
    required this.displayTime,
    required this.firstWeekday,
    this.ownDay,
  });

  final DateTime today;

  /// The day shown; while none is picked, today.
  final DateTime? picked;

  /// A day picked, with the notes on it, the earliest written first.
  final void Function(DateTime day, List<Note> notes) onPick;
  final List<Note> notes;
  final DateTime Function(DateTime) displayTime;
  final DateTime? Function(Note note)? ownDay;
  final int firstWeekday;

  static const Duration closeDelay = Duration(milliseconds: 400);

  /// How wide it stands at rest in [rest] form at the start of the row, in
  /// its capsule, for the widest day and month at the reader's text size.
  static double restWidth(BuildContext context, DayRest rest) => _widthOf(
    context,
    rest,
    rest.month
        ? const ['Wed 30 Sep', 'Wed 30 May', 'Wed 30 Mar', 'Wed 30 Nov']
        : const ['Wed 30'],
  );

  /// How wide it stands at rest in [rest] form at the start of the row for
  /// the day it shows now, as it is drawn.
  double shownWidth(BuildContext context, DayRest rest) {
    final shown = picked ?? today;
    return _widthOf(context, rest, [
      rest.month
          ? '${SidebarTimestamp.weekdayAndDay(shown)} '
                '${SidebarTimestamp.shortMonth(shown)}'
          : SidebarTimestamp.weekdayAndDay(shown),
    ]);
  }

  /// How wide the day is inside the actions' capsule, as "Fri 1", before
  /// the hairline. [maxScale] is the clamp a short row draws it at.
  double chipWidth(BuildContext context, {double? maxScale}) {
    final shown = picked ?? today;
    final scaler = MediaQuery.textScalerOf(context);
    final painter = TextPainter(
      text: TextSpan(
        text: SidebarTimestamp.dayAndDate(shown),
        style: _chrome(
          13,
          16,
          FontWeight.w500,
          const Color(0xFF000000),
        ).copyWith(fontFeatures: _figures),
      ),
      textScaler: maxScale == null
          ? scaler
          : scaler.clamp(maxScaleFactor: maxScale),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final width = 6 + painter.width + 8;
    painter.dispose();
    return width;
  }

  static double _widthOf(
    BuildContext context,
    DayRest rest,
    List<String> labels,
  ) {
    var label = 0.0;
    for (final text in labels) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: _chrome(
            13,
            16,
            FontWeight.w500,
            const Color(0xFF000000),
          ).copyWith(fontFeatures: _figures),
        ),
        textScaler: MediaQuery.textScalerOf(context),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      label = math.max(label, painter.width);
      painter.dispose();
    }
    return (2 * ChromeCapsule.side +
            20 +
            label +
            (rest.arrows ? 2 * CapsuleButton.width : 0))
        .ceilToDouble();
  }

  @override
  State<DayNavigator> createState() => _DayNavigatorState();
}

class _DayNavigatorState extends State<DayNavigator> {
  final FocusNode _focus = FocusNode(debugLabel: 'day-navigator');
  Timer? _timer;
  bool _open = false;
  bool _pointed = false;
  bool _monthOpen = false;
  BuildContext? _monthButton;

  /// Whether it was last built inside the actions' capsule; null before its
  /// first build.
  bool? _wasInline;

  DateTime get _shown => widget.picked ?? widget.today;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  @override
  void dispose() {
    _giveBack?.call();
    _timer?.cancel();
    _focus
      ..removeListener(_onFocus)
      ..dispose();
    super.dispose();
  }

  void _onFocus() {
    if (_focus.hasFocus) {
      _setOpen(true);
    } else if (_pointed || _monthOpen) {
      _closeSoon();
    } else {
      // The keyboard gone on, as Tab to the tabs it lies over, it shuts at
      // once, so what it covered is there to take the keyboard.
      _setOpen(false);
    }
  }

  void _setOpen(bool open) {
    _timer?.cancel();
    if (_open == open || !mounted) return;
    final hangs = _hangs;
    final rest = hangs != null && hangs.mounted
        ? hangs.findRenderObject()
        : null;
    setState(() {
      _open = open;
      if (open) {
        _room = _roomNow();
        _restWidth = rest is RenderBox && rest.hasSize ? rest.size.width : null;
      }
    });
    if (!open) _take(false);
    if (open) _watchRoom();
    // For the actions' capsule, which holds its width while it is open,
    // and for what it comes to cover, which fades beneath it.
    GrowsOpen(
      open,
      cover: _covering,
      rightwards: DayLeads.of(context) != null,
    ).dispatch(context);
  }

  /// Its faces, whose right edge it grows leftwards from.
  BuildContext? _faces;

  /// The room it has to grow into leftwards, to the row's start, where it
  /// takes a shorter form rather than reach under the rail or the list;
  /// null outside a row.
  double? _room;
  bool _watchingRoom = false;

  /// Whether, open in the actions' capsule with no form short enough for
  /// the room before it, it takes the whole capsule instead: it keeps the
  /// width it had at rest and hangs on from there over what else the
  /// capsule holds, which steps out beneath it, so the capsule keeps its
  /// edges (rc-log741 add.5).
  bool _takes = false;

  /// Its width at rest in the actions' capsule, as it opened.
  double? _restWidth;

  /// The room it has in the actions' capsule, from its place to the
  /// capsule's end, where it takes the capsule; it is made smaller rather
  /// than reach past it.
  double? _capsuleRoom;

  double? _capsuleRoomNow() {
    final hangs = _hangs;
    final box = hangs != null && hangs.mounted
        ? hangs.findRenderObject()
        : null;
    if (box is! RenderBox) return null;
    final right = RowStart.toRightOf(context, box);
    final row = RowStart.widthOf(context);
    if (right == null || row == null) return null;
    return math.max(0.0, row - ChromeCapsule.side - right + box.size.width);
  }

  /// The open row it shows, to know whether its least form fits its room.
  BuildContext? _openRow;

  /// What it takes its room from in the actions' capsule: its place there.
  BuildContext? _hangs;

  VoidCallback? _giveBack;

  void _take(bool takes) {
    if (takes == _takes) return;
    if (takes) {
      _giveBack ??= GivesCapsule.take(context);
    } else {
      _giveBack?.call();
      _giveBack = null;
    }
    setState(() => _takes = takes);
  }

  /// Its place at rest at the row's start, which it grows open from.
  BuildContext? _spot;

  /// Leading the row, how far it may reach rightwards from its place, to
  /// the row's right end, and past that back leftwards over the way to the
  /// list and New, to the row's start.
  ({double left, double right})? _leadRoom;

  ({double left, double right})? _leadRoomNow() {
    final spot = _spot;
    final box = spot != null && spot.mounted ? spot.findRenderObject() : null;
    if (box is! RenderBox || !box.hasSize) return null;
    final right = RowStart.toEndFrom(context, box);
    final end = RowStart.toRightOf(context, box);
    if (right == null || end == null) return null;
    return (left: math.max(0.0, end - box.size.width), right: right);
  }

  double? _roomNow() {
    if (DayLeads.of(context) != null) {
      final room = _leadRoomNow();
      _leadRoom = room;
      return room == null
          ? null
          : math.max(0.0, room.left + room.right - 2 * ChromeCapsule.side);
    }
    final faces = switch (_hangs) {
      final hangs? when hangs.mounted && RowFold.of(context) => hangs,
      _ => _faces,
    };
    final box = faces != null && faces.mounted
        ? faces.findRenderObject()
        : null;
    if (box is! RenderBox) return null;
    final room = RowStart.toRightOf(context, box);
    // Its capsule's glass, around it, starts with the row.
    return room == null ? null : math.max(0.0, room - ChromeCapsule.side);
  }

  /// Looks again at its room each frame while it is open, as the window or
  /// what is beside it in the row changes.
  void _watchRoom() {
    if (_watchingRoom) return;
    _watchingRoom = true;
    void frame(Duration _) {
      if (!mounted || !_open) {
        _watchingRoom = false;
        return;
      }
      final room = _roomNow();
      final was = _room;
      if (room == null
          ? was != null
          : was == null || (room - was).abs() > 0.5) {
        setState(() => _room = room);
      }
      final capsuleRoom = _capsuleRoomNow();
      final wasCapsule = _capsuleRoom;
      if (capsuleRoom == null
          ? wasCapsule != null
          : wasCapsule == null || (capsuleRoom - wasCapsule).abs() > 0.5) {
        setState(() => _capsuleRoom = capsuleRoom);
      }
      final row = _openRow;
      final shown = row != null && row.mounted ? row.findRenderObject() : null;
      _take(
        room != null &&
            _restWidth != null &&
            RowFold.of(context) &&
            shown is RenderBox &&
            shown.hasSize &&
            shown.size.width > room + 0.5,
      );
      WidgetsBinding.instance.addPostFrameCallback(frame);
    }

    WidgetsBinding.instance.addPostFrameCallback(frame);
  }

  BuildContext? _face;

  RenderObject? _covering() => switch (_face) {
    final face? when face.mounted => face.findRenderObject(),
    _ => null,
  };

  void _closeSoon() {
    _timer?.cancel();
    _timer = Timer(DayNavigator.closeDelay, () {
      if (_pointed || _monthOpen || _focus.hasFocus) return;
      _setOpen(false);
    });
  }

  void _enter() {
    _pointed = true;
    _timer?.cancel();
  }

  void _exit() {
    _pointed = false;
    if (_open) _closeSoon();
  }

  void _close() {
    _setOpen(false);
    _focus.requestFocus();
  }

  void _pick(DateTime day) => widget.onPick(
    day,
    _notesOn(day, widget.notes, widget.displayTime, widget.ownDay),
  );

  void _step(int by) {
    final shown = _shown;
    _pick(DateTime(shown.year, shown.month, shown.day + by));
  }

  Future<void> _showMonth(BuildContext button) async {
    final box = button.findRenderObject() as RenderBox?;
    if (box == null) return;
    final shown = _shown;
    setState(() => _monthOpen = true);
    final day = await showKapyPopover<DateTime>(
      context: context,
      barrierLabel: 'Close the month',
      pageBuilder: (context, _, _) => CustomSingleChildLayout(
        delegate: PopoverAtPoint(
          box.localToGlobal(Offset(0, box.size.height + 10)),
        ),
        child: DayPicker(
          month: DateTime(shown.year, shown.month),
          today: widget.today,
          filled: shown,
          counts: (days) {
            final counts = _countsByDay(
              widget.notes,
              widget.displayTime,
              widget.ownDay,
            );
            return {for (final day in days) day: counts[day] ?? 0};
          },
          firstWeekday: widget.firstWeekday,
          onPicked: (day) => Navigator.of(context).pop(day),
        ),
      ),
    );
    if (!mounted) return;
    setState(() => _monthOpen = false);
    if (day != null) _pick(day);
    if (!_pointed) _closeSoon();
  }

  /// "Date, Friday 21 November, 2 notes".
  String _spokenDate(int count) =>
      'Date, ${SidebarTimestamp.fullDay(_shown)}, ${_noteCount(count)}';

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final shown = _shown;
    final counts = _countsByDay(
      widget.notes,
      widget.displayTime,
      widget.ownDay,
    );
    final still = MediaQuery.disableAnimationsOf(context);
    final placed = DayLeads.maybeOf(context);
    final leads = placed?.rest;
    final rest = leads ?? DayRest.whole;
    final cap = placed?.maxWidth;
    final label = rest.month
        ? '${SidebarTimestamp.weekdayAndDay(shown)} '
              '${SidebarTimestamp.shortMonth(shown)}'
        : SidebarTimestamp.weekdayAndDay(shown);

    Widget arrow(String? key, String tooltip, KapyIconData icon, int by) =>
        CapsuleButton(
          key: key == null ? null : ValueKey(key),
          tooltip: tooltip,
          icon: icon,
          onPressed: () => _step(by),
        );

    Widget weekTip(Widget date, {bool live = true}) => live
        ? Tooltip(
            message: 'Show the week',
            excludeFromSemantics: true,
            child: date,
          )
        : date;

    // The date at rest; [live] false is its place-holder, with no keys.
    // Short of the width it stands, the label gives way and previous and
    // next stay. The padding gives way with it, down to the two arrows.
    Widget restRow({bool live = true}) {
      final natural = widget.shownWidth(context, rest);
      final room = cap;
      final bounded = room != null && room + 0.5 < natural;
      final date = weekTip(
        live: live,
        GestureDetector(
          key: live ? const ValueKey('day-strip-date') : null,
          behavior: HitTestBehavior.opaque,
          onTap: () {
            _focus.requestFocus();
            _setOpen(true);
          },
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Container(
              height: ChromeCapsule.inner,
              padding: EdgeInsets.symmetric(horizontal: bounded ? 2 : 10),
              alignment: Alignment.center,
              child: Text(
                label,
                maxLines: 1,
                overflow: bounded ? TextOverflow.ellipsis : null,
                style: _chrome(
                  13,
                  16,
                  FontWeight.w500,
                  palette.textPrimary,
                ).copyWith(fontFeatures: _figures),
              ),
            ),
          ),
        ),
      );
      final row = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (rest.arrows)
            arrow(
              live ? 'day-strip-back' : null,
              'The day before',
              KapyIcons.chevronLeftRounded,
              -1,
            ),
          if (bounded) Flexible(fit: FlexFit.loose, child: date) else date,
          if (rest.arrows)
            arrow(
              live ? 'day-strip-forward' : null,
              'The day after',
              KapyIcons.chevronRightRounded,
              1,
            ),
        ],
      );
      return ExcludeFocusTraversal(
        child: bounded
            ? ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: math.max(0, room - 2 * ChromeCapsule.side),
                ),
                child: row,
              )
            : row,
      );
    }

    Widget inlineDate() => weekTip(
      GestureDetector(
        key: const ValueKey('day-strip-date'),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          _focus.requestFocus();
          _setOpen(true);
        },
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: Container(
            height: ChromeCapsule.inner,
            padding: const EdgeInsets.only(left: 6, right: 8),
            alignment: Alignment.center,
            child: Text(
              SidebarTimestamp.dayAndDate(shown),
              maxLines: 1,
              style: _chrome(
                13,
                16,
                FontWeight.w500,
                palette.textPrimary,
              ).copyWith(fontFeatures: _figures),
            ),
          ),
        ),
      ),
    );

    // On a computer the day in the actions' capsule keeps previous and next,
    // the same buttons it has at the row's start. A tablet's folded row
    // keeps the day alone.
    Widget inlineDay() => !AppPlatform.isDesktop
        ? inlineDate()
        : ExcludeFocusTraversal(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                arrow(
                  'day-strip-back',
                  'The day before',
                  KapyIcons.chevronLeftRounded,
                  -1,
                ),
                inlineDate(),
                arrow(
                  'day-strip-forward',
                  'The day after',
                  KapyIcons.chevronRightRounded,
                  1,
                ),
              ],
            ),
          );

    final days = [
      for (final by in const [-1, 0, 1])
        DateTime(shown.year, shown.month, shown.day + by),
    ];
    Widget openRow(_OpenForm form) => Row(
      key: const ValueKey('day-navigator'),
      mainAxisSize: MainAxisSize.min,
      children: [
        Builder(
          builder: (button) {
            _monthButton = button;
            return _MonthButton(
              label: SidebarTimestamp.shortMonth(shown),
              spoken: SidebarTimestamp.monthName(shown),
              open: _monthOpen,
              onPressed: () => unawaited(_showMonth(button)),
            );
          },
        ),
        const CapsuleDivider(),
        if (form.arrows)
          arrow(
            'day-nav-back',
            'The day before',
            KapyIcons.chevronLeftRounded,
            -1,
          ),
        for (final day in form.around ? days : [shown])
          _Day(
            key: ValueKey('day-strip-${_date(day)}'),
            day: day,
            today: day == widget.today,
            picked: day == widget.picked,
            filled: day == shown,
            count: counts[day] ?? 0,
            // A day clicked is where the click was going: the keyboard
            // goes back to the page, and the navigator closes behind it.
            onTap: () {
              _pick(day);
              _focus.unfocus();
            },
          ),
        if (form.arrows)
          arrow(
            'day-nav-forward',
            'The day after',
            KapyIcons.chevronRightRounded,
            1,
          ),
      ],
    );
    // One stop for Tab: the navigator itself, whose keys step the day and
    // open the month, so Tab never lands on what closes behind it. Short of
    // room in the row it takes the first of its forms that fits.
    final room = _room;
    Widget measured(Widget row) => Builder(
      builder: (context) {
        _openRow = context;
        return row;
      },
    );
    // Taking the whole capsule, it shows its least form, the day as near
    // as it can be to where it was.
    final open = ExcludeFocus(
      child: room == null
          ? openRow(_OpenForm.whole)
          : _takes
          ? ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: _capsuleRoom ?? double.infinity,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: measured(openRow(_OpenForm.dayAlone)),
              ),
            )
          : FirstFit(
              maxWidth: room,
              stages: _OpenForm.values.length,
              content: (shown, widget.picked),
              builder: (context, stage) =>
                  measured(openRow(_OpenForm.values[stage])),
            ),
    );

    // In a folded row the date is the day alone, inside the actions'
    // capsule, and grows leftwards within it. Moving out, its own capsule
    // comes out of that one; moving in, the day fades in as the capsule
    // grows round it.
    final inline = leads == null && RowFold.of(context);
    final moved = _wasInline != null && _wasInline != inline;
    _wasInline = inline;
    final face = _open
        ? KeyedSubtree(key: const ValueKey('open'), child: open)
        : KeyedSubtree(
            key: const ValueKey('rest'),
            child: inline ? inlineDay() : restRow(),
          );
    // The capsule's glass springs open and shut round it (ChromeCapsule),
    // showing it only within itself, while the face crossfades; the face
    // going out hangs where it was rather than holding the capsule's size.
    // With less motion the capsule fades the new face in itself.
    final grown = still
        ? face
        : AnimatedSwitcher(
            duration: GlassMotion.fade,
            layoutBuilder: (current, previous) => Stack(
              alignment: leads == null
                  ? Alignment.centerRight
                  : Alignment.centerLeft,
              clipBehavior: Clip.none,
              children: [
                for (final face in previous)
                  leads == null
                      ? Positioned(top: 0, bottom: 0, right: 0, child: face)
                      : Positioned(top: 0, bottom: 0, left: 0, child: face),
                ?current,
              ],
            ),
            child: face,
          );
    final faces = Builder(
      builder: (context) {
        _faces = context;
        return grown;
      },
    );
    final capsule = inline
        ? _FadesIn(fades: moved && !still, child: faces)
        : ChromeCapsule(
            role: _open ? CapsuleRole.raised : CapsuleRole.group,
            // Beside the actions' capsule, it grows out of that capsule's
            // left end. Leading the row, it stands in its own place: the
            // actions' glass stays put rather than reaching across the tabs.
            splitsFrom: moved && leads == null ? RowFold.split(context) : null,
            child: faces,
          );

    Widget liveFace(Widget face) => BackForwardArea(
      onStep: (step) {
        _step(step == BackForwardStep.back ? -1 : 1);
        return true;
      },
      child: Semantics(
        container: true,
        label: _spokenDate(counts[shown] ?? 0),
        child: Focus(
          focusNode: _focus,
          onKeyEvent: (_, event) {
            if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
              return KeyEventResult.ignored;
            }
            if (event.logicalKey == LogicalKeyboardKey.escape && _open) {
              _close();
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
              _step(-1);
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
              _step(1);
              return KeyEventResult.handled;
            }
            if (event is KeyDownEvent &&
                [
                  LogicalKeyboardKey.arrowDown,
                  LogicalKeyboardKey.enter,
                  LogicalKeyboardKey.space,
                ].contains(event.logicalKey)) {
              _setOpen(true);
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (_monthButton case final button? when button.mounted) {
                  unawaited(_showMonth(button));
                }
              });
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: MouseRegion(
            onEnter: (_) => _enter(),
            onExit: (_) => _exit(),
            child: face,
          ),
        ),
      ),
    );

    Widget live(Widget face) => Builder(
      builder: (context) {
        _face = context;
        return liveFace(face);
      },
    );

    if (inline) {
      return Builder(
        builder: (context) {
          _hangs = context;
          return _HangsOn(
            width: _takes ? _restWidth : null,
            child: live(capsule),
          );
        },
      );
    }
    // Outermost, so a click on the open week left of the date's place
    // still lands.
    final overhang = _Overhang(
      leads: leads != null,
      children: [
        // Holds the date's place at rest, so the row never moves.
        ExcludeSemantics(
          child: ExcludeFocus(
            child: IgnorePointer(
              child: Opacity(
                opacity: 0,
                child: ChromeCapsule(child: restRow(live: false)),
              ),
            ),
          ),
        ),
        if (leads == null)
          Positioned(top: 0, right: 0, child: live(capsule))
        else
          Positioned(
            top: 0,
            left: 0,
            child: _ReachesBack(
              room: _open ? _leadRoom : null,
              child: live(capsule),
            ),
          ),
      ],
    );
    if (leads == null) return overhang;
    return Builder(
      builder: (context) {
        _spot = context;
        return overhang;
      },
    );
  }
}

/// The open navigator's forms, the first that fits its room taken, each
/// with the month: whole; without ‹ and ›, as the days either side step the
/// day too; the day alone between ‹ and ›; and the day alone, the month
/// still reaching every other.
enum _OpenForm {
  whole(arrows: true, around: true),
  days(arrows: false, around: true),
  day(arrows: true, around: false),
  dayAlone(arrows: false, around: false);

  const _OpenForm({required this.arrows, required this.around});

  /// With ‹ and ›.
  final bool arrows;

  /// With the days either side.
  final bool around;
}

/// [child], fading in over [GlassMotion.fade] when it comes with [fades].
class _FadesIn extends StatefulWidget {
  const _FadesIn({required this.fades, required this.child});

  final bool fades;
  final Widget child;

  @override
  State<_FadesIn> createState() => _FadesInState();
}

class _FadesInState extends State<_FadesIn>
    with SingleTickerProviderStateMixin {
  late double _shown = widget.fades ? 0 : 1;
  Ticker? _ticker;

  @override
  void initState() {
    super.initState();
    if (_shown < 1) {
      _ticker = createTicker((elapsed) {
        setState(
          () => _shown = math.min(
            1,
            elapsed.inMicroseconds / GlassMotion.fade.inMicroseconds,
          ),
        );
        if (_shown >= 1) _ticker?.stop();
      })..start();
    }
  }

  @override
  void dispose() {
    _ticker?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      GlassFade(opacity: Curves.easeOut.transform(_shown), child: widget.child);
}

/// "Nov ⌄", the navigator's way to the month, filled while it is open.
class _MonthButton extends StatefulWidget {
  const _MonthButton({
    required this.label,
    required this.spoken,
    required this.open,
    required this.onPressed,
  });

  final String label;
  final String spoken;
  final bool open;
  final VoidCallback onPressed;

  @override
  State<_MonthButton> createState() => _MonthButtonState();
}

class _MonthButtonState extends State<_MonthButton> {
  bool _lit = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      label: '${widget.spoken}, pick a day',
      excludeSemantics: true,
      onTap: widget.onPressed,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (lit) => setState(() => _lit = lit),
        onShowFocusHighlight: (lit) => setState(() => _lit = lit),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => widget.onPressed(),
          ),
        },
        child: Tooltip(
          message: 'Pick a day',
          child: GestureDetector(
            key: const ValueKey('day-strip-month'),
            behavior: HitTestBehavior.opaque,
            onTap: widget.onPressed,
            child: Container(
              height: ChromeCapsule.inner,
              padding: const EdgeInsets.only(left: 8, right: 6),
              decoration: ChromeCapsule.innerFill(
                context,
                selected: widget.open,
                hovered: _lit,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.label,
                    maxLines: 1,
                    style: _chrome(
                      13,
                      16,
                      FontWeight.w500,
                      palette.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 4),
                  KapyIcon(
                    KapyIcons.chevronDownRounded,
                    size: 14,
                    color: palette.textSecondary,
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

/// As wide as [width] when given, its child laid out at its own width from
/// its left edge and taking the pointer where it hangs on past the right:
/// the open navigator taking the actions' capsule, over what else it holds.
class _HangsOn extends SingleChildRenderObjectWidget {
  const _HangsOn({required this.width, super.child});

  final double? width;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderHangsOn(width);

  @override
  void updateRenderObject(BuildContext context, _RenderHangsOn renderObject) =>
      renderObject.width = width;
}

class _RenderHangsOn extends RenderProxyBox {
  _RenderHangsOn(this._width);

  double? _width;
  set width(double? value) {
    if (value == _width) return;
    _width = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(constraints, parentUsesSize: true);
    final width = _width;
    size = constraints.constrain(
      Size(
        width == null ? child.size.width : math.min(child.size.width, width),
        child.size.height,
      ),
    );
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!hitTestChildren(result, position: position)) return false;
    result.add(BoxHitTestEntry(this, position));
    return true;
  }
}

/// Its child at its left edge, or as far back leftwards as it must to end
/// within [right] of it: the navigator open at the row's start, short of
/// room before the row's right end, over the way to the list and New.
class _ReachesBack extends SingleChildRenderObjectWidget {
  const _ReachesBack({required this.room, super.child});

  /// How far it may reach left and right of its place; null where it stays.
  final ({double left, double right})? room;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderReachesBack(room);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderReachesBack renderObject,
  ) => renderObject.room = room;
}

class _RenderReachesBack extends RenderShiftedBox {
  _RenderReachesBack(this._room) : super(null);

  ({double left, double right})? _room;
  set room(({double left, double right})? value) {
    if (value == _room) return;
    _room = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.smallest;
      return;
    }
    child.layout(constraints.loosen(), parentUsesSize: true);
    size = constraints.constrain(child.size);
    final room = _room;
    (child.parentData! as BoxParentData).offset = Offset(
      room == null
          ? 0
          : math.max(-room.left, math.min(0.0, room.right - child.size.width)),
      0,
    );
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!hitTestChildren(result, position: position)) return false;
    result.add(BoxHitTestEntry(this, position));
    return true;
  }
}

/// A stack as big as its first child that also takes the pointer over
/// what its others hang out over: the navigator, grown leftwards past the
/// date's own place, or rightwards where it [leads] the row.
class _Overhang extends Stack {
  const _Overhang({required bool leads, required super.children})
    : super(
        clipBehavior: Clip.none,
        alignment: leads ? Alignment.centerLeft : Alignment.centerRight,
      );

  @override
  RenderStack createRenderObject(BuildContext context) => _RenderOverhang(
    alignment: alignment,
    textDirection: Directionality.maybeOf(context),
    fit: fit,
    clipBehavior: clipBehavior,
  );
}

class _RenderOverhang extends RenderStack {
  _RenderOverhang({
    super.alignment,
    super.textDirection,
    super.fit,
    super.clipBehavior,
  });

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!hitTestChildren(result, position: position)) return false;
    result.add(BoxHitTestEntry(this, position));
    return true;
  }
}
