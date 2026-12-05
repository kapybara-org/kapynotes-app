import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import '../data/note.dart';
import 'keycap.dart';
import 'notes_list.dart' show DrawingCardFace;
import 'tasks/task_marks.dart' show metaStyle, uiStyle;

/// A drawing the empty Drawings page offers, with when it was last drawn on.
typedef RecentDrawing = ({Note note, String date});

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
    this.below,
    this.enterActs = false,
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
  }) : showList = null,
       below = null,
       enterActs = false,
       inList = true;

  /// A day's own page, with no tab in front: the day's name, and New note in
  /// the middle to write on it. Enter makes the note too.
  EmptyState.day({
    super.key,
    required String day,
    required VoidCallback onCreate,
  }) : title = day,
       detail = null,
       action = EmptyAction(
         key: const ValueKey('empty-new-note'),
         label: 'New note',
         onPressed: onCreate,
       ),
       showList = null,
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

  /// More to start from under the buttons, such as the latest drawings.
  final Widget? below;

  /// Whether Return does the main [action].
  final bool enterActs;

  /// Whether it stands in a list rather than on the page's paper.
  final bool inList;

  /// Sets an empty list's own line in the handwritten accent: never a
  /// search's miss or a filter's.
  final bool hand;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final action = this.action;
    final showList = this.showList;
    final detail = this.detail;
    final below = this.below;
    if (inList) {
      return Center(
        child: Padding(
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
    if (!enterActs || action == null) return page;
    return Focus(
      autofocus: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent ||
            (event.logicalKey != LogicalKeyboardKey.enter &&
                event.logicalKey != LogicalKeyboardKey.numpadEnter)) {
          return KeyEventResult.ignored;
        }
        action.onPressed();
        return KeyEventResult.handled;
      },
      child: page,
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
