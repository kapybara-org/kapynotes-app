import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../recaps/recap_digest.dart';
import '../recaps/recap_period.dart';
import '../recaps/recap_timeline.dart';
import 'focus_ring.dart';
import 'recaps/recap_rail.dart';
import 'sidebar_timestamp.dart';

/// A day's date beside its card on a desktop's notes list (E3, p-H-0): the
/// weekday, or Today in bold, over the day's number, and the month's short
/// name under it for a day of this week from last month. The day whose notes
/// are the page's tabs is [open], outlined in [CalcPalette.dayOutline]. A
/// click picks the day, which opens its notes with the newest in front.
///
/// Over its card, on a list too narrow for the card beside it, the date is
/// one [line]: the weekday, the number and the month after one another.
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

  /// How tall a date is, with or without its month under the number.
  static double heightOf(BuildContext context, {required bool withMonth}) {
    final scale = MediaQuery.textScalerOf(context);
    return 2 * _pad + scale.scale(16) * (withMonth ? 2 : 1) + scale.scale(24);
  }

  static const double _pad = 8;
  static const double _radius = AppRadii.group;

  /// How far the keyboard's ring stands off the date, and how wide it is.
  static const double _ringGap = 2;
  static const double _ringWidth = 2;

  @override
  State<SidebarDateBlock> createState() => _SidebarDateBlockState();
}

class _SidebarDateBlockState extends State<SidebarDateBlock> {
  bool _hovered = false;
  bool _focused = false;

  /// The date draws its own ring, in the outline's orange, so the app's grey
  /// one leaves it alone.
  final _focus = NoRingFocusNode(debugLabel: 'sidebar date');

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final day = widget.day;
    final onTap = widget.onTap;
    TextStyle small(double weight, Color color) => chromeStyle(
      size: AppTypeScale.small,
      line: 16,
      weight: weight,
      color: color,
    );
    final words = [
      Text(
        widget.today ? 'Today' : SidebarTimestamp.shortWeekday(day),
        maxLines: 1,
        softWrap: false,
        style: widget.today
            ? small(AppWeight.semibold, palette.textPrimary)
            : small(AppWeight.regular, palette.textTertiary),
      ),
      Text(
        '${day.day}',
        maxLines: 1,
        style: chromeStyle(
          size: 20,
          line: 24,
          weight: AppWeight.semibold,
          color: palette.textPrimary,
          tabular: true,
        ),
      ),
      if (widget.withMonth)
        Text(
          SidebarTimestamp.shortMonth(day),
          maxLines: 1,
          style: small(AppWeight.regular, palette.textTertiary),
        ),
    ];
    final face = Container(
      width: widget.line ? null : SidebarDateBlock.widthOf(context),
      padding: widget.line
          ? const EdgeInsets.symmetric(
              horizontal: SidebarDateBlock._pad,
              vertical: 2,
            )
          : const EdgeInsets.symmetric(vertical: SidebarDateBlock._pad),
      decoration: BoxDecoration(
        color: _hovered && onTap != null ? palette.dayHover : null,
        borderRadius: BorderRadius.circular(SidebarDateBlock._radius),
        border: widget.open
            ? Border.all(
                color: palette.dayOutline,
                width: palette.increasedContrast ? 1.5 : 1,
              )
            : null,
      ),
      child: widget.line
          ? Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              spacing: 6,
              children: words,
            )
          : Column(mainAxisSize: MainAxisSize.min, children: words),
    );
    final notes = widget.notes;
    return Semantics(
      container: true,
      button: onTap != null,
      selected: widget.open,
      label: [
        if (widget.today) 'Today',
        SidebarTimestamp.fullDay(day),
        if (widget.open) 'selected day',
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
            child: CustomPaint(
              foregroundPainter: _focused
                  ? _RingPainter(palette.dayOutline)
                  : null,
              child: face,
            ),
          ),
        ),
      ),
    );
  }
}

/// The keyboard's ring round a date, [SidebarDateBlock._ringGap] off its
/// edge, so an outlined date shows its outline, the gap, then the ring.
class _RingPainter extends CustomPainter {
  _RingPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const out = SidebarDateBlock._ringGap + SidebarDateBlock._ringWidth / 2;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        (Offset.zero & size).inflate(out),
        const Radius.circular(SidebarDateBlock._radius + out),
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = SidebarDateBlock._ringWidth
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.color != color;
}

/// The words over a run of a desktop's days or folded cards: "Earlier in
/// December", "Earlier this week", "Earlier in 2026" or "Earlier years",
/// then a hairline to the period's recap icon, if it has one.
class SidebarSectionLabel extends StatelessWidget {
  const SidebarSectionLabel({super.key, required this.row, this.icon});

  final RecapSectionRow row;
  final Widget? icon;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final icon = this.icon;
    return ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: MediaQuery.textScalerOf(context).scale(28),
      ),
      child: _Ruled(
        lead: Semantics(
          header: true,
          child: Text(
            row.thisWeek ? 'Earlier this week' : recapSectionLabel(row.period),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: chromeStyle(
              size: AppTypeScale.small,
              line: 16,
              weight: AppWeight.regular,
              color: palette.textTertiary,
            ),
          ),
        ),
        trailing: [
          if (icon != null) ...[const SizedBox(width: 12), icon],
        ],
        keep: icon == null ? 0 : 36,
      ),
    );
  }
}

/// An earlier month or year on a desktop's list: folded, a card with its
/// counts, its recap icon and a chevron; open, its name as a header over
/// its days or months, with a year's count, a hairline, the icon and a
/// chevron that folds it. A folded card holding the open day takes the
/// day's outline.
class SidebarPeriodRow extends StatelessWidget {
  const SidebarPeriodRow({
    super.key,
    required this.period,
    required this.counts,
    required this.open,
    required this.holdsOpenDay,
    required this.thisYear,
    required this.onToggle,
    this.icon,
  });

  final RecapPeriod period;
  final RecapCounts counts;
  final bool open;
  final bool holdsOpenDay;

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
    final scale = MediaQuery.textScalerOf(context);
    final title = Text(
      _title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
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
    return Semantics(
      container: true,
      button: true,
      label: [
        _title,
        recapSpokenCounts(counts),
        if (holdsOpenDay) 'has the open day',
        open ? 'open' : 'folded',
      ].join(', '),
      hint: open ? 'Folds it.' : 'Opens it.',
      onTap: onToggle,
      child: _Hover(
        builder: (hovered) => GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onToggle,
          child: open
              ? ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: scale.scale(headerHeight),
                  ),
                  child: _Ruled(
                    lead: ExcludeSemantics(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(child: title),
                          if (period.kind == RecapKind.year) ...[
                            const SizedBox(width: 8),
                            Text(
                              counts.line.split(' · ').first,
                              maxLines: 1,
                              style: countsStyle,
                            ),
                          ],
                        ],
                      ),
                    ),
                    trailing: [
                      if (icon != null) ...[const SizedBox(width: 12), icon],
                      const SizedBox(width: 6),
                      ExcludeSemantics(child: chevron),
                      const SizedBox(width: 6),
                    ],
                    keep: (icon == null ? 0 : 36) + 26,
                    // An open month is its name alone, so it reads as held
                    // inside its year, whose header carries the rule.
                    rule: period.kind == RecapKind.year,
                  ),
                )
              : Container(
                  constraints: BoxConstraints(minHeight: scale.scale(44)),
                  padding: const EdgeInsets.only(left: 14, right: 10),
                  decoration: BoxDecoration(
                    color: hovered
                        ? palette.cardRowHover
                        : palette.cardBackground,
                    borderRadius: BorderRadius.circular(AppRadii.card),
                    border: holdsOpenDay
                        ? Border.all(
                            color: palette.dayOutline,
                            width: palette.increasedContrast ? 1.5 : 1,
                          )
                        : null,
                  ),
                  child: Row(
                    children: [
                      // The name and counts as wide as they need, the
                      // name keeping the larger share when both are cut.
                      Expanded(
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          heightFactor: 1,
                          child: ExcludeSemantics(
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(flex: 3, child: title),
                                const SizedBox(width: 8),
                                Flexible(
                                  flex: 2,
                                  child: Text(
                                    counts.line,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: countsStyle,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (icon != null) ...[const SizedBox(width: 8), icon],
                      const SizedBox(width: 4),
                      ExcludeSemantics(child: chevron),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

/// [lead] as wide as it needs, short of [keep] for [trailing] and a little
/// of the hairline, which takes the rest of the row up to [trailing]; with
/// no [rule], the room is left empty.
class _Ruled extends StatelessWidget {
  const _Ruled({
    required this.lead,
    required this.trailing,
    required this.keep,
    this.rule = true,
  });

  final Widget lead;
  final List<Widget> trailing;
  final double keep;
  final bool rule;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => Row(
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: math.max(0, constraints.maxWidth - keep - 12 - 16),
          ),
          child: lead,
        ),
        const SizedBox(width: 12),
        Expanded(child: rule ? const _Rule() : const SizedBox()),
        ...trailing,
      ],
    ),
  );
}

/// A section's hairline, in the list's divider ink.
class _Rule extends StatelessWidget {
  const _Rule();

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.palette.controlBorder,
    child: SizedBox(height: AppHairline.of(context)),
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
