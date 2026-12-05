import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../data/note.dart';
import 'notes_list.dart'
    show DrawingCardFace, NoteGlance, NoteListRowFace, listCardEdge;

/// A drawing the empty Drawings page offers, with when it was last drawn on.
typedef RecentDrawing = ({Note note, String date});

/// A note a day's own page lists, as the notes list's row draws it.
typedef DayNote = ({Note note, NoteGlance glance, String date});

/// Shown in the main pane when there is no note to edit.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required VoidCallback this.onCreate,
    this.hint = true,
  }) : day = null,
       drawings = false,
       recent = const [],
       notes = const [],
       onOpen = null,
       touch = false;

  /// A day's own page, with no tab in front: the day's name, the day's
  /// [notes], which [onOpen] opens, and New note under them to write on it.
  /// Enter makes the note too.
  const EmptyState.day({
    super.key,
    required String this.day,
    required VoidCallback this.onCreate,
    this.notes = const [],
    this.onOpen,
    this.touch = false,
  }) : hint = false,
       drawings = false,
       recent = const [];

  /// The page in Drawings with nothing open: New drawing in the middle, and
  /// under it the latest [recent] drawings, which [onOpen] opens. With no
  /// [onCreate] the page leaves New drawing to the list beside it.
  const EmptyState.drawings({
    super.key,
    this.onCreate,
    required this.recent,
    required ValueChanged<String> this.onOpen,
  }) : hint = false,
       day = null,
       notes = const [],
       touch = false,
       drawings = true;

  /// How many drawings the Drawings page offers at most.
  static const int recentDrawings = 4;

  static const double _cardWidth = 140;
  static const double _cardGap = 12;

  /// How wide a day's list of notes is at most.
  static const double _dayNotesWidth = 360;

  final VoidCallback? onCreate;
  final bool drawings;

  /// Whether to point at the list, which has notes to pick.
  final bool hint;

  /// The day's name, "Friday, 4 December", on a day's own page.
  final String? day;

  final List<RecentDrawing> recent;

  /// The notes on a day's own page, which never looks empty while it has any.
  final List<DayNote> notes;
  final ValueChanged<String>? onOpen;

  /// Whether [notes] are a phone's rows, as its list draws them.
  final bool touch;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final onOpen = this.onOpen;
    final onCreate = this.onCreate;
    // The paper runs to the window's edges; the words in it stay clear of the
    // home indicator, the same bargain the notes list makes.
    final page = Container(
      color: palette.paperColor,
      alignment: Alignment.center,
      padding: EdgeInsets.fromLTRB(
        32,
        32,
        32,
        32 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            day ?? (drawings ? 'No drawing open' : 'No note open'),
            style: TextStyle(
              fontSize: AppTypeScale.title,
              height: 20 / 15,
              fontWeight: AppWeight.font(AppWeight.medium),
              fontVariations: AppWeight.wght(AppWeight.medium),
              color: palette.textPrimary,
            ),
          ),
          if (onOpen != null && notes.isNotEmpty) ...[
            const SizedBox(height: 16),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: _dayNotesWidth),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: palette.cardBackground,
                  borderRadius: BorderRadius.circular(AppRadii.card),
                  boxShadow: listCardEdge(palette),
                ),
                child: Material(
                  type: MaterialType.transparency,
                  borderRadius: BorderRadius.circular(AppRadii.card),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final (index, entry) in notes.indexed) ...[
                        if (index > 0)
                          Padding(
                            padding: const EdgeInsets.only(
                              left: NoteListRowFace.textStart,
                            ),
                            child: Divider(
                              height: 0.5,
                              thickness: 0.5,
                              color: palette.pageBorder,
                            ),
                          ),
                        _DayNoteRow(entry: entry, onOpen: onOpen, touch: touch),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
          if (hint) ...[
            const SizedBox(height: 6),
            Text(
              'Pick a note on the left to open it.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: AppTypeScale.body,
                height: 18 / 13,
                color: palette.textSecondary,
              ),
            ),
          ],
          if (onCreate != null) ...[
            const SizedBox(height: 16),
            Material(
              color: palette.controlBackground,
              borderRadius: BorderRadius.circular(7),
              child: Semantics(
                button: true,
                child: InkWell(
                  key: ValueKey(
                    drawings ? 'empty-new-drawing' : 'empty-new-note',
                  ),
                  onTap: onCreate,
                  borderRadius: BorderRadius.circular(7),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      spacing: 6,
                      children: [
                        KapyIcon(
                          KapyIcons.addRounded,
                          size: 14,
                          color: palette.textPrimary,
                        ),
                        Text(
                          drawings ? 'New drawing' : 'New note',
                          style: TextStyle(
                            fontSize: AppTypeScale.control,
                            height: 18 / 13,
                            fontWeight: AppWeight.font(AppWeight.regular),
                            fontVariations: AppWeight.wght(AppWeight.regular),
                            color: palette.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
          if (onOpen != null && recent.isNotEmpty) ...[
            const SizedBox(height: 40),
            Text(
              'Recent',
              style: TextStyle(
                fontSize: AppTypeScale.small,
                height: 16 / 12,
                fontWeight: AppWeight.font(AppWeight.medium),
                fontVariations: AppWeight.wght(
                  AppWeight.medium,
                  size: AppTypeScale.small,
                ),
                color: palette.textTertiary,
              ),
            ),
            const SizedBox(height: 10),
            LayoutBuilder(
              builder: (context, box) {
                final fits =
                    ((box.maxWidth + _cardGap) ~/ (_cardWidth + _cardGap))
                        .clamp(1, recentDrawings);
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: _cardGap,
                  children: [
                    for (final drawing in recent.take(fits))
                      _RecentCard(drawing: drawing, onOpen: onOpen),
                  ],
                );
              },
            ),
          ],
        ],
      ),
    );
    if (day == null) return page;
    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (!node.hasPrimaryFocus ||
            event is! KeyDownEvent ||
            (event.logicalKey != LogicalKeyboardKey.enter &&
                event.logicalKey != LogicalKeyboardKey.numpadEnter)) {
          return KeyEventResult.ignored;
        }
        onCreate?.call();
        return KeyEventResult.handled;
      },
      child: notes.isEmpty
          ? page
          : LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: page,
                ),
              ),
            ),
    );
  }
}

/// One of a day's notes on its own page, as the notes list's row draws it,
/// which opens on a click.
class _DayNoteRow extends StatefulWidget {
  const _DayNoteRow({
    required this.entry,
    required this.onOpen,
    required this.touch,
  });

  final DayNote entry;
  final ValueChanged<String> onOpen;
  final bool touch;

  @override
  State<_DayNoteRow> createState() => _DayNoteRowState();
}

class _DayNoteRowState extends State<_DayNoteRow> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final (:note, :glance, :date) = widget.entry;
    return InkWell(
      key: ValueKey('day-page-note-${note.id}'),
      onTap: () => widget.onOpen(note.id),
      onHover: (hovering) => setState(() => _hovering = hovering),
      onFocusChange: (focused) => setState(() => _hovering = focused),
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.transparent,
      hoverColor: Colors.transparent,
      focusColor: Colors.transparent,
      child: NoteListRowFace(
        note: note,
        glance: glance,
        date: date,
        selected: false,
        hovering: _hovering,
        touch: widget.touch,
      ),
    );
  }
}

/// One of the Drawings page's recent drawings, as the list's grid shows it,
/// which opens on a click.
class _RecentCard extends StatefulWidget {
  const _RecentCard({required this.drawing, required this.onOpen});

  final RecentDrawing drawing;
  final ValueChanged<String> onOpen;

  @override
  State<_RecentCard> createState() => _RecentCardState();
}

class _RecentCardState extends State<_RecentCard> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final (:note, :date) = widget.drawing;
    return Semantics(
      button: true,
      label: note.title,
      excludeSemantics: true,
      onTap: () => widget.onOpen(note.id),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovering = true),
        onExit: (_) => setState(() => _hovering = false),
        child: GestureDetector(
          key: ValueKey('recent-drawing-${note.id}'),
          onTap: () => widget.onOpen(note.id),
          child: SizedBox(
            width: EmptyState._cardWidth,
            height: DrawingCardFace.height,
            child: DrawingCardFace(
              note: note,
              date: date,
              selected: false,
              hovering: _hovering,
            ),
          ),
        ),
      ),
    );
  }
}
