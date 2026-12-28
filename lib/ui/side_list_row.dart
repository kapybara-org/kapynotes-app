import 'package:material_ui/material_ui.dart';

import '../core/haptics.dart';
import '../core/platform.dart';
import '../core/theme.dart';
import 'notes_list.dart' show NoteListRowFace;

/// One line of a list beside the page that isn't a note (KAP-1008): a Tasks
/// filter, a calendar, a day to plan. It has the notes list's row metrics:
/// a mark in its slot, the name, and a count or time at the end in the
/// tertiary grey, the secondary while open. The row fills with
/// [DeskRoles.selected] while open and [DeskRoles.hover] under the pointer.
class SideListRow extends StatefulWidget {
  const SideListRow({
    super.key,
    required this.mark,
    required this.label,
    required this.onPressed,
    this.meta,
    this.selected = false,
    this.onMenu,
  });

  /// What goes in the mark's slot: an icon or a swatch.
  final Widget mark;
  final String label;

  /// The quiet words at the row's end: a count or a time.
  final String? meta;
  final bool selected;
  final VoidCallback? onPressed;

  /// The row's own menu, from a right-click or a long press, at the point
  /// it opens from.
  final void Function(BuildContext context, Offset at)? onMenu;

  /// The ink for a mark in [selected] or resting rows, as a note's row
  /// draws its own.
  static Color markInk(CalcPalette palette, {required bool selected}) =>
      selected ? palette.textPrimary : palette.textSecondary;

  /// A mark icon's size: 16 beside a pointer, 18 under a finger.
  static double get markSize => AppPlatform.hasPointer ? 16 : 18;

  @override
  State<SideListRow> createState() => _SideListRowState();
}

class _SideListRowState extends State<SideListRow> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final widget = this.widget;
    final selected = widget.selected;
    final onMenu = widget.onMenu;
    final meta = widget.meta;
    final radius = BorderRadius.circular(AppRadii.control);
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        onTap: widget.onPressed,
        enableFeedback: false,
        onHover: (value) => setState(() => _hovering = value),
        onSecondaryTapUp: onMenu == null
            ? null
            : (details) => onMenu(context, details.globalPosition),
        onLongPress: onMenu == null
            ? null
            : () {
                Haptics.held();
                final box = context.findRenderObject() as RenderBox?;
                onMenu(
                  context,
                  box == null
                      ? Offset.zero
                      : box.localToGlobal(box.size.centerLeft(Offset.zero)),
                );
              },
        borderRadius: radius,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        splashFactory: NoSplash.splashFactory,
        child: Container(
          constraints: BoxConstraints(
            minHeight: MediaQuery.textScalerOf(
              context,
            ).scale(NoteListRowFace.rowHeight),
          ),
          padding: EdgeInsets.symmetric(horizontal: NoteListRowFace.padding),
          decoration: BoxDecoration(
            color: selected
                ? palette.desk.selected
                : _hovering
                ? palette.desk.hover
                : null,
            borderRadius: radius,
          ),
          child: Row(
            spacing: NoteListRowFace.gap,
            children: [
              SizedBox.square(
                dimension: NoteListRowFace.markSlot,
                child: Center(child: widget.mark),
              ),
              Expanded(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: NoteListRowFace.nameStyle(
                    palette.textPrimary,
                    open: selected,
                  ),
                ),
              ),
              if (meta != null)
                Text(
                  meta,
                  maxLines: 1,
                  style: NoteListRowFace.timeStyle(
                    selected ? palette.textSecondary : palette.textTertiary,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
