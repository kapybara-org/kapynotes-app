import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import '../data/folders.dart';
import '../data/note.dart';
import 'notes_grouping.dart' show NoteGroup;
import 'notes_list.dart' show NotesGroupHeading;

/// A page about notebooks in the tab in front, on a computer (KAP-1008):
/// for now "Not in a notebook", the notes no notebook holds, by time.
class NotebookPage extends StatelessWidget {
  const NotebookPage.loose({
    super.key,
    required this.tree,
    required this.notes,
    required this.group,
    required this.noteTile,
  });

  final FolderTree tree;

  /// The notes notebooks may hold, as the notes list's filter narrows them.
  final List<Note> notes;

  /// [notes] under the notes list's headings, by day unless it is set
  /// otherwise.
  final List<NoteGroup> Function(BuildContext context, List<Note> notes) group;

  /// A note's row, giving only its time under a heading that names its day
  /// ([clockOnly]).
  final Widget Function(Note note, {bool clockOnly}) noteTile;

  /// The page's column, as wide as a note's.
  static const double width = 680;

  static TextStyle titleStyle(CalcPalette palette) => chromeStyle(
    size: 28,
    line: 36,
    weight: AppWeight.semibold,
    color: palette.textPrimary,
  );

  static TextStyle metaStyle(CalcPalette palette) => chromeStyle(
    size: 12,
    line: 16,
    weight: AppWeight.regular,
    color: palette.textTertiary,
    tabular: true,
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final own = tree.notesIn(notes, null);
    final groups = group(context, own);
    final count = own.length;
    final rows = <Widget>[
      Row(
        children: [
          SizedBox(
            width: 36,
            height: 46,
            child: Center(
              child: KapyIcon(
                KapyIcons.noteOutlined,
                size: 24,
                color: palette.textSecondary,
              ),
            ),
          ),
          const SizedBox(width: AppSpace.s16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    'Not in a notebook',
                    key: const ValueKey('notebook-page-title'),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: titleStyle(palette),
                  ),
                ),
                const SizedBox(height: AppSpace.s4),
                Text(
                  count == 1 ? '1 note' : '$count notes',
                  key: const ValueKey('notebook-page-meta'),
                  style: metaStyle(palette),
                ),
              ],
            ),
          ),
        ],
      ),
      const SizedBox(height: AppSpace.s16),
      for (final each in groups) ...[
        Padding(
          padding: const EdgeInsets.only(top: AppSpace.s16),
          child: NotesGroupHeading(
            key: ValueKey('notebook-group-${each.label}'),
            label: each.label,
            detail: each.detail,
          ),
        ),
        for (final note in each.notes)
          noteTile(note, clockOnly: each.day != null),
      ],
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final edge = AppPlatform.hasPointer ? AppSpace.s40 : AppSpace.s24;
        final column = (constraints.maxWidth - 2 * edge).clamp(0.0, width);
        final side = (constraints.maxWidth - column) / 2;
        return ListView(
          key: const ValueKey('notebook-page'),
          padding: EdgeInsets.fromLTRB(side, AppSpace.s48, side, 120),
          children: rows,
        );
      },
    );
  }
}
