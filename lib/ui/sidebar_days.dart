import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import '../recaps/recap_digest.dart';
import '../recaps/recap_period.dart';
import 'notes_list.dart' show NoteListRowFace;
import 'recaps/recap_rail.dart';
import 'sidebar_timestamp.dart';

/// An earlier week, month or year on a desktop's notes list (KAP-1008),
/// folded into one row as the boards draw it: the arrow in the mark's
/// place, its name, its recap mark and how many notes it holds. Open, the
/// same row heads its days or months, with the arrow turned down; the list
/// holds it at its top while they scroll under it. A folded row holding the
/// day the page shows says that day's number in a grey pill after its name.
/// Its counts ("14 notes · 9 tasks done") are in its tooltip and what a
/// screen reader hears.
class PeriodFoldRow extends StatefulWidget {
  const PeriodFoldRow({
    super.key,
    required this.period,
    required this.counts,
    required this.open,
    required this.thisYear,
    required this.onToggle,
    this.title,
    this.openDay,
    this.icon,
  });

  final RecapPeriod period;
  final RecapCounts counts;
  final bool open;

  /// The year still going, whose months go by their names alone.
  final int thisYear;
  final VoidCallback onToggle;

  /// The row's name, where the period's own label isn't it: a folded week
  /// names the days it holds, "Mon 4 – Wed 6".
  final String? title;

  /// The day the page shows, while this row is folded over it.
  final DateTime? openDay;

  /// The period's recap mark.
  final Widget? icon;

  String get _title =>
      title ??
      (period.kind == RecapKind.month && period.first.year != thisYear
          ? '${SidebarTimestamp.monthName(period.first)} ${period.first.year}'
          : period.label);

  @override
  State<PeriodFoldRow> createState() => _PeriodFoldRowState();
}

class _PeriodFoldRowState extends State<PeriodFoldRow> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final widget = this.widget;
    final openDay = widget.openDay;
    final icon = widget.icon;
    final scale = MediaQuery.textScalerOf(context);
    final row = Row(
      spacing: NoteListRowFace.gap,
      children: [
        ExcludeSemantics(
          child: SizedBox.square(
            dimension: NoteListRowFace.markSlot,
            child: Center(
              child: KapyIcon(
                widget.open
                    ? KapyIcons.chevronDownRounded
                    : KapyIcons.chevronRightRounded,
                size: AppPlatform.hasPointer ? 14 : 16,
                color: palette.textTertiary,
              ),
            ),
          ),
        ),
        Expanded(
          child: ExcludeSemantics(
            child: Row(
              spacing: NoteListRowFace.gap,
              children: [
                Flexible(
                  child: Text(
                    widget._title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: NoteListRowFace.nameStyle(palette.textPrimary),
                  ),
                ),
                if (openDay != null)
                  Container(
                    key: const ValueKey('period-open-day'),
                    constraints: BoxConstraints(minWidth: scale.scale(18)),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpace.s4,
                    ),
                    decoration: ShapeDecoration(
                      color: palette.desk.selected,
                      shape: const StadiumBorder(),
                    ),
                    child: Text(
                      '${openDay.day}',
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      style: NoteListRowFace.timeStyle(
                        palette.textSecondary,
                        medium: true,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        ?icon,
        ExcludeSemantics(
          child: Text(
            '${widget.counts.notes}',
            key: const ValueKey('period-count'),
            maxLines: 1,
            style: NoteListRowFace.timeStyle(palette.textTertiary),
          ),
        ),
      ],
    );
    return Semantics(
      container: true,
      button: true,
      label: [
        widget._title,
        recapSpokenCounts(widget.counts),
        if (openDay != null) 'has the open day',
        widget.open ? 'open' : 'folded',
      ].join(', '),
      hint: widget.open ? 'Folds it.' : 'Opens it.',
      onTap: widget.onToggle,
      child: Tooltip(
        message: widget.counts.line,
        excludeFromSemantics: true,
        waitDuration: const Duration(milliseconds: 700),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovering = true),
          onExit: (_) => setState(() => _hovering = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: widget.onToggle,
            child: Container(
              constraints: BoxConstraints(
                minHeight: scale.scale(NoteListRowFace.rowHeight),
              ),
              padding: EdgeInsets.symmetric(
                horizontal: NoteListRowFace.padding,
              ),
              decoration: BoxDecoration(
                color: _hovering && !widget.open ? palette.desk.hover : null,
                borderRadius: BorderRadius.circular(AppRadii.control),
              ),
              child: row,
            ),
          ),
        ),
      ),
    );
  }
}
