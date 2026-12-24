import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../recaps/recap_digest.dart';
import '../recaps/recap_period.dart';
import '../recaps/recap_timeline.dart';
import 'focus_ring.dart';
import 'hugged_text.dart';
import 'recaps/recap_rail.dart';
import 'sidebar_timestamp.dart';

/// A day's date beside its card on a desktop's notes list (E3, refined on
/// p-K-0): the weekday, or Today in bold, over the day's number, and the
/// month's short name under it for a day of this week from last month. The
/// day whose notes are the page's tabs is [open]: its number sits in a
/// filled circle of [CalcPalette.accentFill]. The pointer fills the circle
/// in [CalcPalette.dayHover], and the keyboard rings it in
/// [CalcPalette.dayOutline]. A click anywhere on the date picks the day,
/// which opens its notes with the newest in front.
///
/// Over its card, on a list too narrow for the card beside it, the date is
/// one [line], a quiet label in the list's heading size on the rows' text
/// edge: the weekday, the number and the month after one another, Today and
/// its number in the accent's ink as the Calendar marks today, and the open
/// day's number in a small filled circle. The pointer and the keyboard light
/// the whole label.
class SidebarDateBlock extends StatefulWidget {
  const SidebarDateBlock({
    super.key,
    required this.day,
    required this.today,
    required this.withMonth,
    required this.open,
    required this.notes,
    this.line = false,
    this.onTap,
  });

  final DateTime day;
  final bool today;
  final bool withMonth;
  final bool open;
  final bool line;

  /// How many of the day's notes the list shows, which a screen reader says.
  final int notes;
  final VoidCallback? onTap;

  /// The narrowest a day's card is beside its date. A list with less room
  /// puts each date over its card.
  static const double minCardBeside = 240;

  /// The column the dates take: 44, and 58 at 130% text.
  static double widthOf(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(44).ceilToDouble();

  /// How far a card stands off the dates beside it.
  static const double gap = 8;

  /// How tall a date beside its card is, with or without its month under
  /// the number: from the card's top, so the weekday sits level with the
  /// first title, to the circle's foot, which is a one-row card's foot.
  static double heightOf(BuildContext context, {required bool withMonth}) {
    final scale = MediaQuery.textScalerOf(context);
    return top +
        (scale.scale(16) + _between) * (withMonth ? 2 : 1) +
        scale.scale(_circle);
  }

  /// The weekday's top below the card's: the card's inset and its first
  /// row's padding.
  static const double top = 14;

  /// The circle round the number beside a card.
  static const double _circle = 30;
  static const double _between = 2;

  /// The line's height, every day's alike, which the open day's circle
  /// fills, and the room between its words.
  static const double _lineHeight = 20;
  static const double _lineGap = 5;

  /// How far the keyboard's ring stands off the circle, and how wide it is.
  static const double _ringGap = 2;
  static const double _ringWidth = 2;

  @override
  State<SidebarDateBlock> createState() => _SidebarDateBlockState();
}

class _SidebarDateBlockState extends State<SidebarDateBlock> {
  bool _hovered = false;
  bool _focused = false;

  /// The date draws its own ring round its circle, so the app's grey one
  /// leaves it alone.
  final _focus = NoRingFocusNode(debugLabel: 'sidebar date');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final onTap = widget.onTap;
    final open = widget.open;
    final face = widget.line
        ? _lineFace(
            context,
            MediaQuery.textScalerOf(
              context,
            ).scale(SidebarDateBlock._lineHeight),
          )
        : _columnFace(context);
    final notes = widget.notes;
    return Semantics(
      container: true,
      button: onTap != null,
      selected: open,
      label: [
        if (widget.today) 'Today',
        SidebarTimestamp.fullDay(widget.day),
        if (open) 'selected day',
        '$notes ${notes == 1 ? 'note' : 'notes'}',
      ].join(', '),
      hint: onTap == null ? null : "Shows this day's notes.",
      onTap: onTap,
      excludeSemantics: true,
      child: FocusableActionDetector(
        focusNode: _focus,
        enabled: onTap != null,
        mouseCursor: onTap == null
            ? MouseCursor.defer
            : SystemMouseCursors.click,
        onShowFocusHighlight: (on) => setState(() => _focused = on),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              onTap?.call();
              return null;
            },
          ),
        },
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: face,
          ),
        ),
      ),
    );
  }
}

extension on _SidebarDateBlockState {
  /// The date beside its card: the weekday over the number in its circle.
  Widget _columnFace(BuildContext context) {
    final palette = context.palette;
    final day = widget.day;
    final onTap = widget.onTap;
    final open = widget.open;
    TextStyle small(double weight, Color color) => chromeStyle(
      size: AppTypeScale.small,
      line: 16,
      weight: weight,
      color: color,
    );
    final circle = MediaQuery.textScalerOf(
      context,
    ).scale(SidebarDateBlock._circle);
    final number = CustomPaint(
      foregroundPainter: _focused ? _RingPainter(palette.dayOutline) : null,
      child: Container(
        key: const ValueKey('day-date-circle'),
        constraints: BoxConstraints(minWidth: circle),
        height: circle,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        decoration: ShapeDecoration(
          color: open
              ? palette.accentFill
              : _hovered && onTap != null
              ? palette.dayHover
              : null,
          shape: const StadiumBorder(),
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Text(
            '${day.day}',
            maxLines: 1,
            style: chromeStyle(
              size: 20,
              line: 24,
              weight: AppWeight.semibold,
              color: open ? palette.onAccent : palette.textPrimary,
              tabular: true,
            ),
          ),
        ),
      ),
    );
    final weekday = Text(
      widget.today ? 'Today' : SidebarTimestamp.shortWeekday(day),
      maxLines: 1,
      softWrap: false,
      style: widget.today
          ? small(AppWeight.semibold, palette.textPrimary)
          : small(AppWeight.regular, palette.textTertiary),
    );
    final month = widget.withMonth
        ? Text(
            SidebarTimestamp.shortMonth(day),
            maxLines: 1,
            style: small(AppWeight.regular, palette.textTertiary),
          )
        : null;
    return Container(
      width: SidebarDateBlock.widthOf(context),
      padding: const EdgeInsets.only(top: SidebarDateBlock.top),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: SidebarDateBlock._between,
        children: [weekday, number, ?month],
      ),
    );
  }

  /// The date on one line over its card.
  Widget _lineFace(BuildContext context, double height) {
    final palette = context.palette;
    final day = widget.day;
    final open = widget.open;
    final ink = widget.today ? palette.accentText : palette.textPrimary;
    TextStyle label(double weight, Color color) => chromeStyle(
      size: AppTypeScale.body,
      line: 16,
      weight: weight,
      color: color,
      tabular: true,
    );
    return CustomPaint(
      painter: _LabelPainter(
        fill: _hovered && widget.onTap != null ? palette.dayHover : null,
        ring: _focused ? palette.dayOutline : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: SidebarDateBlock._lineGap,
        children: [
          Text(
            widget.today ? 'Today' : SidebarTimestamp.shortWeekday(day),
            maxLines: 1,
            softWrap: false,
            style: label(AppWeight.semibold, ink),
          ),
          Container(
            key: const ValueKey('day-date-circle'),
            constraints: BoxConstraints(minWidth: open ? height : 0),
            height: height,
            padding: EdgeInsets.symmetric(horizontal: open ? 4 : 0),
            decoration: open
                ? ShapeDecoration(
                    color: palette.accentFill,
                    shape: const StadiumBorder(),
                  )
                : null,
            child: Center(
              widthFactor: 1,
              child: Text(
                '${day.day}',
                maxLines: 1,
                style: label(AppWeight.semibold, open ? palette.onAccent : ink),
              ),
            ),
          ),
          if (widget.withMonth)
            Text(
              SidebarTimestamp.shortMonth(day),
              maxLines: 1,
              style: label(AppWeight.regular, palette.textTertiary),
            ),
        ],
      ),
    );
  }
}

/// The pointer's fill behind a date on one line, and the keyboard's ring
/// round it, each reaching a little past the words so they never touch its
/// edge.
class _LabelPainter extends CustomPainter {
  _LabelPainter({this.fill, this.ring});

  final Color? fill;
  final Color? ring;

  static const double _reach = 6;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTRB(-_reach, 0, size.width + _reach, size.height);
    if (fill case final fill?) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2)),
        Paint()..color = fill,
      );
    }
    if (ring case final ring?) {
      const out = SidebarDateBlock._ringGap + SidebarDateBlock._ringWidth / 2;
      final around = rect.inflate(out);
      canvas.drawRRect(
        RRect.fromRectAndRadius(around, Radius.circular(around.height / 2)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = SidebarDateBlock._ringWidth
          ..color = ring,
      );
    }
  }

  @override
  bool shouldRepaint(_LabelPainter old) => old.fill != fill || old.ring != ring;
}

/// The keyboard's ring round a date's circle, [SidebarDateBlock._ringGap]
/// off its edge, so the open day shows its circle, the gap, then the ring.
class _RingPainter extends CustomPainter {
  _RingPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const out = SidebarDateBlock._ringGap + SidebarDateBlock._ringWidth / 2;
    final rect = (Offset.zero & size).inflate(out);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(rect.height / 2)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = SidebarDateBlock._ringWidth
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.color != color;
}

/// The words over a run of a desktop's days or folded cards: "December
/// 2026", "Earlier this week", "Earlier this year" or "Earlier years",
/// then the period's recap icon at the row's end, if it has one, with its
/// mark's edge on the times in the cards under it.
class SidebarSectionLabel extends StatelessWidget {
  const SidebarSectionLabel({
    super.key,
    required this.row,
    this.start = 4,
    this.icon,
  });

  final RecapSectionRow row;

  /// Where its words start: on the dates beside the cards, or on the rows'
  /// text edge where each date sits over its card.
  final double start;
  final Widget? icon;

  /// How tall a label is, before the reader's text size.
  static const double height = 24;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final icon = this.icon;
    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: MediaQuery.textScalerOf(context).scale(height),
      ),
      child: Padding(
        padding: EdgeInsetsDirectional.only(start: start, end: 12),
        child: Row(
          spacing: 12,
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: HuggedText(
                  row.thisWeek
                      ? 'Earlier this week'
                      : recapSectionLabel(row.period),
                  style: chromeStyle(
                    size: AppTypeScale.small,
                    line: 16,
                    weight: AppWeight.medium,
                    color: palette.textTertiary,
                  ),
                ),
              ),
            ),
            ?icon,
          ],
        ),
      ),
    );
  }
}

/// An earlier month or year on a desktop's list: folded, a card with its
/// counts, its recap icon and a chevron; open, its name as a header over
/// its days or months, with a year's count, the icon and a chevron that
/// folds it, each where the folded card has it. A folded card holding the
/// open day shows that day's number in the open day's circle after its
/// name.
class SidebarPeriodRow extends StatelessWidget {
  const SidebarPeriodRow({
    super.key,
    required this.period,
    required this.counts,
    required this.open,
    required this.thisYear,
    required this.onToggle,
    this.openDay,
    this.icon,
  });

  final RecapPeriod period;
  final RecapCounts counts;
  final bool open;

  /// The open day, while this card is folded over it.
  final DateTime? openDay;

  /// The year still going, whose months go by their names alone.
  final int thisYear;
  final VoidCallback onToggle;
  final Widget? icon;

  /// How tall an open month's or year's header is, before the reader's text
  /// size, which is how far a held header covers the list's top.
  static const double headerHeight = 32;

  String get _title =>
      period.kind == RecapKind.month && period.first.year != thisYear
      ? '${SidebarTimestamp.monthName(period.first)} ${period.first.year}'
      : period.label;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final icon = this.icon;
    final openDay = this.openDay;
    final scale = MediaQuery.textScalerOf(context);
    final title = HuggedText(
      _title,
      style: chromeStyle(
        size: 13,
        line: 16,
        weight: AppWeight.semibold,
        color: palette.textPrimary,
        tabular: true,
      ),
    );
    final countsStyle = chromeStyle(
      size: 13,
      line: 16,
      weight: AppWeight.regular,
      color: palette.textTertiary,
      tabular: true,
    );
    final chevron = KapyIcon(
      open ? KapyIcons.chevronDownRounded : KapyIcons.chevronRightRounded,
      size: 14,
      color: palette.textTertiary,
    );
    // An open year keeps its count; an open month is its name alone, so it
    // reads as held inside its year.
    final clauses = open
        ? [if (period.kind == RecapKind.year) counts.line.split(' · ').first]
        : counts.line.split(' · ');
    final lead = LayoutBuilder(
      builder: (context, box) => Row(
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: box.maxWidth * 0.6),
            child: title,
          ),
          if (openDay != null) ...[
            const SizedBox(width: 8),
            Container(
              key: const ValueKey('period-open-day'),
              constraints: BoxConstraints(minWidth: scale.scale(20)),
              height: scale.scale(20),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              decoration: ShapeDecoration(
                color: palette.accentFill,
                shape: const StadiumBorder(),
              ),
              child: Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Text(
                  '${openDay.day}',
                  maxLines: 1,
                  style: chromeStyle(
                    size: 11,
                    line: 12,
                    weight: AppWeight.semibold,
                    color: palette.onAccent,
                    tabular: true,
                  ),
                ),
              ),
            ),
          ],
          if (clauses.isNotEmpty) ...[
            const SizedBox(width: 8),
            Expanded(
              child: _Clauses(clauses: clauses, style: countsStyle),
            ),
          ],
        ],
      ),
    );
    final row = Row(
      children: [
        Expanded(child: ExcludeSemantics(child: lead)),
        if (icon != null) ...[const SizedBox(width: 8), icon],
        const SizedBox(width: 4),
        ExcludeSemantics(child: chevron),
      ],
    );
    return Semantics(
      container: true,
      button: true,
      label: [
        _title,
        recapSpokenCounts(counts),
        if (openDay != null) 'has the open day',
        open ? 'open' : 'folded',
      ].join(', '),
      hint: open ? 'Folds it.' : 'Opens it.',
      onTap: onToggle,
      child: _Hover(
        builder: (hovered) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onToggle,
          // Open or folded, the name, the icon and the chevron stay put; the
          // card's fill comes and goes round them.
          child: Container(
            constraints: BoxConstraints(
              minHeight: scale.scale(open ? headerHeight : 44),
            ),
            padding: const EdgeInsets.only(left: 16, right: 10),
            decoration: open
                ? null
                : BoxDecoration(
                    color: hovered
                        ? palette.cardRowHover
                        : palette.cardBackground,
                    borderRadius: BorderRadius.circular(AppRadii.card),
                  ),
            child: row,
          ),
        ),
      ),
    );
  }
}

/// A period's counts, "14 notes · 9 tasks done", as many whole clauses as
/// fit, so a word is never cut in half; the first is cut short only when it
/// alone does not fit.
class _Clauses extends StatelessWidget {
  const _Clauses({required this.clauses, required this.style});

  final List<String> clauses;
  final TextStyle style;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scaler = MediaQuery.textScalerOf(context);
      bool fits(String words) {
        final painter = TextPainter(
          text: TextSpan(text: words, style: style),
          textDirection: Directionality.of(context),
          textScaler: scaler,
          maxLines: 1,
        )..layout();
        final width = painter.width;
        painter.dispose();
        return width <= box.maxWidth;
      }

      var shown = clauses.first;
      for (var count = clauses.length; count > 1; count--) {
        final words = clauses.take(count).join(' · ');
        if (fits(words)) {
          shown = words;
          break;
        }
      }
      return HuggedText(shown, style: style);
    },
  );
}

class _Hover extends StatefulWidget {
  const _Hover({required this.builder});

  final Widget Function(bool hovered) builder;

  @override
  State<_Hover> createState() => _HoverState();
}

class _HoverState extends State<_Hover> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.click,
    onEnter: (_) => setState(() => _hovered = true),
    onExit: (_) => setState(() => _hovered = false),
    child: widget.builder(_hovered),
  );
}
