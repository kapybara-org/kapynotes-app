import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import '../data/folders.dart' show NotebookLook;
import '../data/note.dart';
import 'keycap.dart';
import 'notes_list.dart'
    show DrawingCardFace, NoteGlance, NoteListRowFace, listCardEdge;
import 'tasks/task_marks.dart' show metaStyle, uiStyle;

/// What the button that brings the notes list back says. On a computer it is
/// the list, since Hidden Notes is a place of its own (KAP-1049).
String get showListWords => AppPlatform.isDesktop ? 'Show list' : 'Show notes';

/// What the button that puts the notes list away says, as [showListWords].
String get hideListWords => AppPlatform.isDesktop ? 'Hide list' : 'Hide notes';

/// A drawing the empty Drawings page offers, with when it was last drawn on.
typedef RecentDrawing = ({Note note, String date});

/// A note a day's own page lists, as the notes list's row draws it.
typedef DayNote = ({
  Note note,
  NoteGlance glance,
  String date,
  NotebookLook? cover,
});

/// One thing an empty place offers to do next: its words, what it does, and
/// the key that does it too, where one does.
class EmptyAction {
  const EmptyAction({
    required this.key,
    required this.label,
    required this.onPressed,
    this.icon = KapyIcons.addRounded,
    this.shortcut,
  });

  /// The button's own key.
  final Key key;
  final String label;
  final VoidCallback onPressed;
  final KapyIconData icon;

  /// The key that does the same, as a keycap says it: "⌘N". Null on a phone.
  final String? shortcut;
}

/// What a page with nothing on it says, in the calm style of an empty day:
/// one line naming what's missing, a quieter line saying what belongs here,
/// and the one or two things to do next. The main [action] comes first, with
/// its key. While the list beside the page is hidden, [showList] brings it
/// back, so the page is never a dead end.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.title,
    this.detail,
    this.action,
    this.showList,
    this.between,
    this.below,
    this.enterActs = false,
    this.paper,
  }) : inList = false,
       hand = false;

  /// An empty list, in the middle of it: what is missing, set in the
  /// handwritten accent when [hand], a quieter line under it, and its one
  /// way to start or way back.
  const EmptyState.list({
    super.key,
    required this.title,
    this.detail,
    this.action,
    this.hand = false,
  }) : paper = null,
       showList = null,
       between = null,
       below = null,
       enterActs = false,
       inList = true;

  /// A day's own page, with no tab in front: the day's name, one line on
  /// what the day holds, the day's [notes], which [onOpen] opens, and New
  /// note under them to write on it, with its [shortcut]. Enter makes the
  /// note too. [onShowList] brings back a hidden list.
  EmptyState.day({
    super.key,
    required String day,
    required VoidCallback onCreate,
    List<DayNote> notes = const [],
    ValueChanged<String>? onOpen,
    bool touch = false,
    String? shortcut,
    VoidCallback? onShowList,
    this.paper,
  }) : title = day,
       detail = notes.isEmpty
           ? 'Notes you write on this day show up here.'
           : 'Open one of this day’s notes, or start another.',
       action = EmptyAction(
         key: const ValueKey('empty-new-note'),
         label: 'New note',
         shortcut: shortcut,
         onPressed: onCreate,
       ),
       showList = onShowList == null
           ? null
           : EmptyAction(
               key: const ValueKey('empty-show-list'),
               icon: KapyIcons.menuOpenRounded,
               label: showListWords,
               onPressed: onShowList,
             ),
       between = onOpen == null || notes.isEmpty
           ? null
           : _DayNotes(notes: notes, onOpen: onOpen, touch: touch),
       below = null,
       enterActs = true,
       inList = false,
       hand = false;

  final String title;

  /// What belongs here, in one plain line.
  final String? detail;

  final EmptyAction? action;

  /// Shows the hidden list, as "Show notes" or "Show drawings". Null while
  /// the list is on screen.
  final EmptyAction? showList;

  /// What the page lists between its line and its buttons, such as a day's
  /// notes. The page scrolls while it holds one, so a long list stays
  /// reachable.
  final Widget? between;

  /// More to start from under the buttons, such as the latest drawings.
  final Widget? below;

  /// Whether Return does the main [action].
  final bool enterActs;

  /// Whether it stands in a list rather than on the page's paper.
  final bool inList;

  /// The page's colour where the pages around it have their own, as a
  /// phone's do; the palette's paper otherwise.
  final Color? paper;

  /// Sets an empty list's own line in the handwritten accent: never a
  /// search's miss or a filter's.
  final bool hand;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final action = this.action;
    final showList = this.showList;
    final detail = this.detail;
    final between = this.between;
    final below = this.below;
    if (inList) {
      // Over a short list, under the phone's ask bar at large text, it
      // scrolls rather than run past its room.
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                textAlign: TextAlign.center,
                style: hand
                    ? handAccent(palette)
                    : uiStyle(
                        AppTypeScale.body,
                        AppTypeScale.body * 1.4,
                        FontWeight.w400,
                        palette.textSecondary,
                      ),
              ),
              if (detail != null) ...[
                const SizedBox(height: 4),
                Text(
                  detail,
                  textAlign: TextAlign.center,
                  style: metaStyle(
                    AppTypeScale.small,
                    AppTypeScale.small * 1.4,
                    palette.textTertiary,
                  ),
                ),
              ],
              if (action != null) ...[
                const SizedBox(height: 12),
                EmptyActionChip(action: action),
              ],
            ],
          ),
        ),
      );
    }
    // The paper runs to the window's edges; the words in it stay clear of the
    // home indicator, the same bargain the notes list makes.
    final page = Container(
      color: paper ?? palette.paperColor,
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
            title,
            style: TextStyle(
              fontSize: AppTypeScale.title,
              height: 20 / 15,
              fontWeight: AppWeight.font(AppWeight.medium),
              fontVariations: AppWeight.wght(AppWeight.medium),
              color: palette.textPrimary,
            ),
          ),
          if (detail != null) ...[
            const SizedBox(height: 6),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 300),
              child: Text(
                detail,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: AppTypeScale.body,
                  height: 18 / 13,
                  color: palette.textSecondary,
                ),
              ),
            ),
          ],
          if (between != null) ...[const SizedBox(height: 16), between],
          if (action != null || showList != null) ...[
            const SizedBox(height: 16),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                if (action != null) EmptyActionChip(action: action),
                if (showList != null)
                  EmptyActionChip(action: showList, quiet: true),
              ],
            ),
          ],
          ?below,
        ],
      ),
    );
    final body = between == null
        ? page
        : LayoutBuilder(
            builder: (context, box) => SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: box.maxHeight),
                child: page,
              ),
            ),
          );
    if (!enterActs || action == null) return body;
    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (!node.hasPrimaryFocus ||
            event is! KeyDownEvent ||
            (event.logicalKey != LogicalKeyboardKey.enter &&
                event.logicalKey != LogicalKeyboardKey.numpadEnter)) {
          return KeyEventResult.ignored;
        }
        action.onPressed();
        return KeyEventResult.handled;
      },
      child: body,
    );
  }
}

/// An empty place's button: a quiet chip with its icon, its words and, a
/// shade lighter, its key. A [quiet] one has no fill until it is hovered,
/// so the main action leads. On a touch screen it is 44 tall, to tap.
class EmptyActionChip extends StatelessWidget {
  const EmptyActionChip({super.key, required this.action, this.quiet = false});

  final EmptyAction action;
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final shortcut = action.shortcut;
    final ink = quiet ? palette.textSecondary : palette.textPrimary;
    TextStyle style(Color color) => TextStyle(
      fontSize: AppTypeScale.control,
      height: 18 / 13,
      fontWeight: AppWeight.font(AppWeight.regular),
      fontVariations: AppWeight.wght(AppWeight.regular),
      color: color,
    );
    return Material(
      color: quiet ? Colors.transparent : palette.controlBackground,
      borderRadius: BorderRadius.circular(7),
      child: Semantics(
        button: true,
        label: action.label,
        excludeSemantics: true,
        onTap: action.onPressed,
        child: InkWell(
          key: action.key,
          onTap: action.onPressed,
          borderRadius: BorderRadius.circular(7),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: AppPlatform.hasPointer ? 0 : 44,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 6,
                children: [
                  KapyIcon(action.icon, size: 14, color: ink),
                  Text(action.label, style: style(ink)),
                  if (shortcut != null) ...[
                    const SizedBox(width: 2),
                    Keycap(shortcut, plain: true),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The latest drawings, under the buttons of Drawings' empty page while the
/// list is hidden, as the list's grid draws them. A click opens one.
class RecentDrawings extends StatelessWidget {
  const RecentDrawings({super.key, required this.recent, required this.onOpen});

  /// How many it shows at most.
  static const int most = 4;

  static const double _cardWidth = 140;
  static const double _cardGap = 12;

  final List<RecentDrawing> recent;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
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
            final fits = ((box.maxWidth + _cardGap) ~/ (_cardWidth + _cardGap))
                .clamp(1, most);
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
            width: RecentDrawings._cardWidth,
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

/// A day's notes on its own page, in one card as the notes list draws them.
class _DayNotes extends StatelessWidget {
  const _DayNotes({
    required this.notes,
    required this.onOpen,
    required this.touch,
  });

  /// How wide a day's list of notes is at most.
  static const double _width = 360;

  final List<DayNote> notes;
  final ValueChanged<String> onOpen;

  /// Whether [notes] are a phone's rows, as its list draws them.
  final bool touch;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: _width),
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
    final (:note, :glance, :date, :cover) = widget.entry;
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
        cover: widget.touch ? null : cover,
      ),
    );
  }
}
