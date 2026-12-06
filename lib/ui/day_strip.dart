import 'back_forward.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart' show OverflowBoxFit;
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import '../data/note.dart';
import 'compact_icon_button.dart';
import 'context_menu.dart';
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

/// A day as a screen reader says it: "Today, Thursday, 19 November, 3 notes".
String _spoken(DateTime day, {required bool today, required int notes}) => [
  if (today) 'Today',
  SidebarTimestamp.fullDay(day),
  _noteCount(notes),
].join(', ');

/// Where the page's bar puts the days: [month] at its top left, and [week],
/// when there is one, centred on the page.
typedef PlaceDays = Widget Function(Widget month, Widget? week);

/// The page's days: the month in full at the bar's top left, and in the
/// middle, on one line, ‹, the week, ›. Seven days with today in the middle (Sun 16 to Sat 22 when today
/// is Wed 19), and five, three, or today alone on a narrower page. ‹ and ›
/// move a week at a time. A day has a dot for each of its notes, up to three.
///
/// A click on a day picks it, with the notes on it, and the list stays whole.
/// The month opens a calendar that picks a day the same way. On a narrow page one button for the day stands in the month's place
/// with no week.
class DayStrip extends StatefulWidget {
  const DayStrip({
    super.key,
    required this.place,
    required this.today,
    required this.picked,
    required this.onPick,
    required this.notes,
    required this.displayTime,
    required this.firstWeekday,
    this.ownDay,
    this.compact = false,
    this.phone = false,
    this.regular = false,
  }) : assert(!(phone && regular), 'a strip is a phone\'s or a regular one');

  /// The day the list shows as today.
  final DateTime today;

  /// The day last picked, which is filled; while none is, today is, only to
  /// mark it.
  final DateTime? picked;

  /// A day picked in the week or the calendar, with the notes on it, the
  /// earliest written first.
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

  /// Puts the month and the week where the bar has them.
  final PlaceDays place;

  /// One button for the picked day in place of the month, and no week.
  final bool compact;

  /// A phone note's week: always seven days, the calendar week from
  /// [firstWeekday] that holds the picked day, each day its weekday over its
  /// date across the whole width, and no month. A day picked goes to
  /// [onPick], which lists its notes in a sheet, or with none offers a page
  /// to write on it. A swipe on it turns the weeks under the finger, a
  /// fling carries on for as many as its speed would, and it comes to rest on
  /// a whole week. It has no arrows, which read as Back on a phone.
  final bool phone;

  /// A regular layout's note strip, on a touch screen wide enough for the
  /// list beside the note: ‹, then as many days as the width holds (seven,
  /// five or three), then ›, each day 44 across and 56 tall, weekday over
  /// date, and no month. The day picked, or today while none is, stays in the
  /// middle, filled. ‹ and › move the days by as many as are shown and leave
  /// the pick alone. A day tapped goes to [onPick] and comes to the middle,
  /// as does a day picked from outside.
  final bool regular;

  /// The room the whole week is given at [days] days: 68 a day, 2 between
  /// them, and an arrow with 2 clear at each end. With the Mac's 24 arrows,
  /// seven days need 540, five 400, three 260, and today alone 120; a touch
  /// screen's arrows keep their 48 to press. Each day hugs its label inside
  /// that room, 4 from the next, as Refine D v2 (2KEM-0) draws the week.
  static const double _dayRoom = 68;
  static const double _roomGap = 2;
  static const double _dayGap = 4;

  /// How many days a regular strip shows in [room], the width between its
  /// edges: seven from 396, five from 308 and otherwise three, each day
  /// 44 across between two 44 arrows.
  static int regularDaysIn(double room) => room >= 396
      ? 7
      : room >= 308
      ? 5
      : 3;

  /// How wide an arrow is: 24 under a pointer, and the 48 a finger needs.
  static double get _arrowWidth =>
      AppPlatform.hasPointer ? 24 : kMinInteractiveDimension;

  /// An arrow as the week draws it: its 14 glyph 4 clear of the days under a
  /// pointer, inside the room [_arrowWidth] gives it.
  static double get _arrowDrawn =>
      AppPlatform.hasPointer ? 22 : kMinInteractiveDimension;

  /// How many days [room] holds with arrows [arrow] wide, on the widths
  /// Sanjay fixed: 7 days from 980 of header, then 5 from 840, 3 from 700,
  /// and today alone below that.
  static int daysIn(double room, {double arrow = 24}) {
    double week(int days) =>
        days * _dayRoom + (days - 1) * _roomGap + 2 * (arrow + _roomGap);
    for (final days in const [7, 5, 3, 1]) {
      if (room >= week(days)) return days;
    }
    return 0;
  }

  @override
  State<DayStrip> createState() => _DayStripState();
}

class _DayStripState extends State<DayStrip>
    with SingleTickerProviderStateMixin {
  /// How many days the strip last had the room for.
  int days = 0;

  /// How many days the week is paged away from today's, in days: the day in
  /// its middle, which is the day picked once it is picked.
  int _shift = 0;

  /// The slide from [_slideFrom], the week's [_shift] before, to the one it
  /// has now, as a day picked comes to the middle.
  late final AnimationController _slide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 250),
    value: 1,
  );
  int _slideFrom = 0;

  /// The day a regular strip is turned to, in the middle, while that is not
  /// the day picked or today: a day tapped, or the arrows' turn.
  DateTime? _centre;

  /// Whether the calendar is open, which turns its button tonal.
  bool _choosing = false;

  /// A phone's weeks, one a page, from the week that holds 1 January 1900.
  PageController? _weeks;

  /// The page [_turn] is turning the weeks to, until they are there.
  int? _turning;

  /// The days on show, oldest first, with today in the middle and the whole
  /// window moved [_shift] days.
  List<DateTime> get _shown => _week(days);

  /// The [count] days in view, today in the middle until paged away.
  List<DateTime> _week(int count) {
    final today = widget.today;
    final centre = (count - 1) ~/ 2;
    return [
      for (var index = 0; index < count; index++)
        DateTime(today.year, today.month, today.day - centre + _shift + index),
    ];
  }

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

  /// How many days [day] is from today.
  int _fromToday(DateTime day) {
    final today = widget.today;
    return DateTime.utc(
      day.year,
      day.month,
      day.day,
    ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
  }

  @override
  void initState() {
    super.initState();
    if (!widget.phone) {
      _shift = _fromToday(widget.picked ?? widget.today);
      return;
    }
    days = 7;
    _weeks = PageController(
      initialPage: _pageOf(widget.picked ?? widget.today),
      keepPage: false,
    );
  }

  @override
  void dispose() {
    _slide.dispose();
    _weeks?.dispose();
    super.dispose();
  }

  /// A day picked brings its week into view, or on a desktop's week, to its
  /// middle.
  @override
  void didUpdateWidget(DayStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.regular) {
      if (widget.picked != oldWidget.picked) _centre = null;
      return;
    }
    // A new day keeps the day picked, or today, in the middle.
    if (widget.today != oldWidget.today) {
      _shift = _fromToday(widget.picked ?? widget.today);
      _slideFrom = _shift;
    }
    if (widget.picked case final picked? when picked != oldWidget.picked) {
      _bringIntoView(picked);
    }
  }

  /// Pages a phone's weeks to the one that holds [day], sliding there from
  /// the week beside it, as a page turned to the next day does. A desktop's
  /// week slides [day] to its middle, with days either side of it, unless
  /// animations are off or it is further than the week shows, when it is
  /// there at once.
  void _bringIntoView(DateTime day) {
    if (_weeks case final weeks?) {
      final page = _pageOf(day);
      if (weeks.hasClients && weeks.page?.round() != page) {
        final by = page - weeks.page!.round();
        by.abs() == 1 ? _turn(by) : weeks.jumpToPage(page);
      }
      return;
    }
    final to = _fromToday(day);
    if (to == _shift) return;
    _slideFrom = _shift;
    _shift = to;
    if (days == 0 ||
        (to - _slideFrom).abs() >= days ||
        MediaQuery.disableAnimationsOf(context)) {
      _slide.value = 1;
    } else {
      unawaited(_slide.forward(from: 0));
    }
  }

  /// The week's [days], drawn by [dayOf]: while it slides, every day from
  /// where it was to where it goes on one line, moved and clipped to show
  /// the days in view at each moment. The days keep their place in one row
  /// throughout, so a day with the keyboard on it keeps it.
  Widget _slidingWeek(BuildContext context, Widget Function(DateTime) dayOf) =>
      AnimatedBuilder(
        animation: _slide,
        builder: (context, _) {
          final from = _slide.isAnimating ? _slideFrom : _shift;
          final today = widget.today;
          final centre = (days - 1) ~/ 2;
          final first = math.min(from, _shift) - centre;
          final all = [
            for (
              var at = first;
              at < math.max(from, _shift) - centre + days;
              at++
            )
              DateTime(today.year, today.month, today.day + at),
          ];
          double? width;
          var left = 0.0;
          if (from != _shift) {
            final widths = [for (final _ in all) _dayWidth(context)];
            final starts = <double>[];
            var x = 0.0;
            for (final width in widths) {
              starts.add(x);
              x += width + DayStrip._dayGap;
            }
            double start(int shift) => starts[shift - centre - first];
            double span(int shift) {
              final last = shift - centre - first + days - 1;
              return starts[last] + widths[last] - start(shift);
            }

            final t = Curves.easeOutCubic.transform(_slide.value);
            double between(double a, double b) => a + (b - a) * t;
            width = between(span(from), span(_shift));
            left = between(start(from), start(_shift));
          }
          return ClipRect(
            child: SizedBox(
              width: width,
              child: OverflowBox(
                alignment: Alignment.centerLeft,
                maxWidth: double.infinity,
                fit: OverflowBoxFit.deferToChild,
                child: Transform.translate(
                  offset: Offset(-left, 0),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (index, day) in all.indexed) ...[
                        if (index > 0)
                          SizedBox(
                            key: ValueKey('day-strip-gap-${_date(day)}'),
                            width: DayStrip._dayGap,
                          ),
                        dayOf(day),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      );

  /// How many of the notes fall on each day that has any.
  Map<DateTime, int> _countsByDay() {
    final counts = <DateTime, int>{};
    for (final note in widget.notes) {
      final day = noteDay(
        note,
        widget.displayTime,
        ownDay: widget.ownDay?.call(note),
      );
      counts[day] = (counts[day] ?? 0) + 1;
    }
    return counts;
  }

  /// How many of the notes fall on each of [days].
  Map<DateTime, int> _counts(Iterable<DateTime> days) {
    final counts = _countsByDay();
    return {for (final day in days) day: counts[day] ?? 0};
  }

  /// A click on [day] in the week or the calendar picks it.
  void _choose(DateTime day) => widget.onPick(day, _notesOn(day));

  /// The notes on [day], the earliest written first, so editing one never
  /// moves it.
  List<Note> _notesOn(DateTime day) =>
      [
        for (final note in widget.notes)
          if (noteDay(
                note,
                widget.displayTime,
                ownDay: widget.ownDay?.call(note),
              ) ==
              day)
            note,
      ]..sort(
        (a, b) => switch (a.createdAt.compareTo(b.createdAt)) {
          0 => a.id.compareTo(b.id),
          final order => order,
        },
      );

  /// Opens the calendar 4 under [button], on the month of the picked day or
  /// of the latest day in view, and does with the day picked there what a
  /// click on it in the week would.
  Future<void> _showMonth(BuildContext button) async {
    final box = button.findRenderObject() as RenderBox?;
    if (box == null) return;
    final today = widget.today;
    final picked = widget.picked;
    final shown = picked ?? _shown.lastOrNull ?? today;
    setState(() => _choosing = true);
    final day = await showKapyPopover<DateTime>(
      context: context,
      barrierLabel: 'Close the calendar',
      pageBuilder: (context, _, _) => CustomSingleChildLayout(
        delegate: PopoverAtPoint(
          box.localToGlobal(Offset(0, box.size.height + 4)),
        ),
        child: DayPicker(
          month: DateTime(shown.year, shown.month),
          today: today,
          filled: picked ?? today,
          counts: _counts,
          firstWeekday: widget.firstWeekday,
          onPicked: (day) => Navigator.of(context).pop(day),
        ),
      ),
    );
    if (!mounted) return;
    setState(() => _choosing = false);
    if (day != null) _choose(day);
  }

  /// The month over the week, or the two its days span, in three letters
  /// each: "Nov", "Nov–Dec" (Sanjay, 26 Nov). With [full], spelled out for a
  /// screen reader: "November", "November to December".
  String _monthOver(List<DateTime> shown, {bool full = false}) {
    final name = full
        ? SidebarTimestamp.monthName
        : SidebarTimestamp.shortMonth;
    if (shown.isEmpty) return name(widget.today);
    final first = shown.first;
    final last = shown.last;
    return first.month == last.month
        ? name(last)
        : [name(first), name(last)].join(full ? ' to ' : '–');
  }

  /// How wide [label] is set at 13, with tabular [figures] as a day's.
  static double _labelWidth(
    BuildContext context,
    String label, {
    bool figures = false,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: _chrome(
          13,
          16,
          FontWeight.w400,
          context.palette.textPrimary,
        ).copyWith(fontFeatures: figures ? _figures : null),
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  /// How wide every day on the page's bar is: the widest weekday and
  /// two-figure date with 10 either side, so the week keeps its width and
  /// place on every day it is turned to, as "Wed 2" gives way to "Mon 30".
  static double _dayWidth(BuildContext context) =>
      [
        for (var weekday = 0; weekday < 7; weekday++)
          _labelWidth(
            context,
            SidebarTimestamp.weekdayAndDay(DateTime(2026, 11, 23 + weekday)),
            figures: true,
          ),
      ].reduce(math.max) +
      20;

  /// How wide the week is drawn at [count] days: each day [_dayWidth], 4
  /// between them, and an arrow at each end. Larger text can make that more
  /// than the room [DayStrip.daysIn] gives it.
  double _drawnWidth(BuildContext context, int count) =>
      count * _dayWidth(context) +
      (count - 1) * DayStrip._dayGap +
      2 * DayStrip._arrowDrawn;

  /// The room the month's button needs (8, the month, 4, a 12 chevron and
  /// 8), or with compact the one button's: 12, the calendar 16, 4, [label],
  /// 4, a 12 chevron and 12.
  static double _buttonWidth(
    BuildContext context,
    String label, {
    required bool compact,
  }) => (compact ? 60 : 32) + _labelWidth(context, label);

  @override
  Widget build(BuildContext context) {
    if (widget.phone) {
      return widget.place(const SizedBox.shrink(), _phoneWeek());
    }
    if (widget.regular) {
      return widget.place(const SizedBox.shrink(), _regularWeek());
    }
    final palette = context.palette;
    final compact = widget.compact;
    final picked = widget.picked;
    if (compact) days = 0;
    final label = !compact
        ? _monthOver(_shown)
        : picked == null || picked == widget.today
        ? 'Today'
        : switch (SidebarTimestamp.dayHeading(picked, today: widget.today)) {
            (_, final date?) => date,
            (final heading, _) => heading,
          };
    return widget.place(
      LayoutBuilder(
        builder: (context, constraints) =>
            _buttonWidth(context, label, compact: compact) <=
                constraints.maxWidth
            ? _calendarButton(
                label,
                palette,
                compact: compact,
                spoken: compact ? null : _monthOver(_shown, full: true),
              )
            : const SizedBox.shrink(),
      ),
      compact
          ? null
          : LayoutBuilder(
              builder: (context, constraints) {
                var fits = DayStrip.daysIn(
                  constraints.maxWidth,
                  arrow: DayStrip._arrowWidth,
                );
                while (fits > 0 &&
                    _drawnWidth(context, fits) > constraints.maxWidth) {
                  fits = const {7: 5, 5: 3, 3: 1, 1: 0}[fits]!;
                }
                if (fits != days) {
                  days = fits;
                  // The month over the week names the days that fit.
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) setState(() {});
                  });
                }
                if (days == 0) return const SizedBox.shrink();
                final today = widget.today;
                final counts = _countsByDay();
                final filled = picked ?? today;
                return BackForwardArea(
                  onStep: (step) {
                    setState(
                      () => _shift += step == BackForwardStep.back ? -7 : 7,
                    );
                    return true;
                  },
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CompactIconButton(
                        key: const ValueKey('day-strip-back'),
                        tooltip: 'The week before',
                        extent: 32,
                        width: DayStrip._arrowDrawn,
                        radius: 8,
                        onPressed: () => setState(() => _shift -= 7),
                        icon: const KapyIcon(
                          KapyIcons.chevronLeftRounded,
                          size: 14,
                        ),
                      ),
                      BackForwardSlide(
                        child: _slidingWeek(
                          context,
                          (day) => _Day(
                            key: ValueKey('day-strip-${_date(day)}'),
                            width: _dayWidth(context),
                            day: day,
                            today: day == today,
                            picked: day == picked,
                            filled: day == filled,
                            count: counts[day] ?? 0,
                            onTap: () => _choose(day),
                          ),
                        ),
                      ),
                      CompactIconButton(
                        key: const ValueKey('day-strip-forward'),
                        tooltip: 'The week after',
                        extent: 32,
                        width: DayStrip._arrowDrawn,
                        radius: 8,
                        onPressed: () => setState(() => _shift += 7),
                        icon: const KapyIcon(
                          KapyIcons.chevronRightRounded,
                          size: 14,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }

  /// A phone's week across the whole width, its seven days sharing it. The
  /// days are pages of weeks, which a swipe turns. With no arrows to press, a
  /// screen reader turns them with Previous week and Next week.
  Widget _phoneWeek() {
    final weeks = _weeks!;
    final today = widget.today;
    final counts = _countsByDay();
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
    final counts = _countsByDay();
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

  /// What opens the calendar, tonal while it is open: the month over the
  /// week, or the one button for the day in its place, raised and led by a
  /// calendar.
  Widget _calendarButton(
    String label,
    CalcPalette palette, {
    required bool compact,
    String? spoken,
  }) {
    final icons = _choosing ? palette.tonalForeground : palette.textSecondary;
    return Builder(
      builder: (button) => Tooltip(
        message: 'Pick a day',
        child: TextButton(
          key: ValueKey(compact ? 'day-strip-date' : 'day-strip-month'),
          onPressed: () => unawaited(_showMonth(button)),
          style: TextButton.styleFrom(
            minimumSize: const Size(0, 32),
            fixedSize: const Size.fromHeight(32),
            padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 8),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            visualDensity: VisualDensity.compact,
            backgroundColor: _choosing
                ? palette.tonalBackground
                : compact
                ? palette.controlBackground
                : null,
            foregroundColor: _choosing
                ? palette.tonalForeground
                : palette.textPrimary,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: compact && !_choosing
                  ? BorderSide(color: palette.controlBorder)
                  : BorderSide.none,
            ),
            textStyle: _chrome(13, 15, FontWeight.w400, palette.textPrimary),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (compact) ...[
                KapyIcon(KapyIcons.calendarOutlined, size: 16, color: icons),
                const SizedBox(width: 4),
              ],
              Text(label, semanticsLabel: spoken),
              const SizedBox(width: 4),
              KapyIcon(KapyIcons.chevronDownRounded, size: 12, color: icons),
            ],
          ),
        ),
      ),
    );
  }
}

/// One day in the week, on one line: its weekday and date in a fill, and a
/// dot under it for each of its notes up to three. Hovered or focused, the
/// fill rises. A day still to come is as writable as any other.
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
    this.width,
  });

  /// How wide a day on the page's bar is, its label in the middle.
  final double? width;

  /// How tall a day is on the page's bar: its label in the middle and its
  /// dots 2 above the foot.
  static const double height = 26;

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
                color: filled ? palette.textSecondary : palette.textDivider,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ],
      ),
    );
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
                Text(
                  '${day.day}',
                  maxLines: 1,
                  style: _chrome(
                    16,
                    22,
                    FontWeight.w500,
                    palette.textPrimary,
                  ).copyWith(fontFeatures: _figures),
                ),
                const SizedBox(height: 3),
                dotRow,
              ],
            ),
          )
        : Container(
            height: _Day.height,
            width: widget.width,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: filled
                  ? palette.tonalBackground
                  : _hovered
                  ? palette.controlBackground
                  : null,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Text(
                  SidebarTimestamp.weekdayAndDay(day),
                  maxLines: 1,
                  style: _chrome(
                    13,
                    15,
                    FontWeight.w400,
                    filled ? palette.tonalForeground : palette.textSecondary,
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
        shape: const RoundedRectangleBorder(),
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
    required this.counts,
    required this.firstWeekday,
    required this.onPicked,
    this.sheet = false,
  });

  /// The month it opens on, as its first day.
  final DateTime month;
  final DateTime today;
  final DateTime filled;
  final Map<DateTime, int> Function(Iterable<DateTime> days) counts;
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
    final sage = Theme.of(context).colorScheme.primary;
    final weekdays = MaterialLocalizations.of(context).narrowWeekdays;
    final month = _month;
    final today = widget.today;
    final length = DateTime(month.year, month.month + 1, 0).day;
    final days = [
      for (var date = 1; date <= length; date++)
        DateTime(month.year, month.month, date),
    ];
    final counts = widget.counts(days);
    final cells = <DateTime?>[
      ...List.filled((month.weekday - widget.firstWeekday) % 7, null),
      ...days,
    ];

    Widget cell(DateTime? day) {
      if (day == null) return SizedBox(width: extent, height: extent);
      final filled = day == widget.filled;
      final notes = counts[day] ?? 0;
      final (weight, color) = filled
          ? (FontWeight.w500, palette.tonalForeground)
          : day == today
          ? (FontWeight.w500, sage)
          : notes > 0
          ? (FontWeight.w400, palette.textPrimary)
          : (FontWeight.w400, palette.textTertiary);
      return TextButton(
        key: ValueKey('day-month-${_date(day)}'),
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
          label: _spoken(day, today: day == today, notes: notes),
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
      child: Material(
        color: palette.surfaceBackground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.control),
          side: BorderSide(
            color: palette.controlBorder,
            width: AppHairline.of(context),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: SizedBox(
            width: 7 * 32 + 6 * 4,
            child: BackForwardSlide(child: grid),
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
}) {
  Widget picker(BuildContext context) => DayPicker(
    month: DateTime(filled.year, filled.month),
    today: today,
    filled: filled,
    counts: (_) => const {},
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
