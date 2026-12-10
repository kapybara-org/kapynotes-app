import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../sync/presence.dart';
import '../sync/spaces.dart';
import 'compact_icon_button.dart';
import 'context_menu.dart';
import 'member_avatars.dart';
import 'sidebar_timestamp.dart';

/// A note's header on a phone, as M07 and M09 draw it: ← Back, then the
/// note's day, Kapy AI and More. Under them, while the day has it open, the
/// note's week. The page under it draws the rest, the day's tasks line,
/// tabs and hairline, as a [PhoneNoteHeaderEnd], so they turn with the note.
///
/// On a regular layout, where the list stands beside the note, Home gives
/// way to a button that hides and shows the list, the week is always open
/// and the day button opens the calendar instead of turning the week.
class PhoneNoteHeader extends StatelessWidget {
  const PhoneNoteHeader({
    super.key,
    required this.onBack,
    required this.menu,
    required this.onMenu,
    this.onList,
    this.listShown = true,
    this.onPickDay,
    this.day,
    this.today,
    this.weekOpen = true,
    this.onWeekToggled,
    this.week,
    this.members = const [],
    this.present = const [],
    this.currentUserId = '',
    this.onMembers,
    this.calculations,
    this.assistant,
    this.typing = false,
  }) : assert(
         onPickDay == null || onList != null,
         'the calendar is the regular layout\'s, with its list button',
       );

  /// Back to the list the note was opened from, as the phone's own back
  /// goes.
  final VoidCallback onBack;

  /// Everything the note offers, in its groups, under More.
  final KapyMenu menu;
  final void Function(String value, MenuSpot at) onMenu;

  /// On a regular layout, in Back's place, the button that hides or shows the
  /// list beside the note, [listShown] saying which it is now.
  final VoidCallback? onList;
  final bool listShown;

  /// On a regular layout, what the day button does: open the calendar to pick
  /// another day. The week stays open under the header, [weekOpen] or not.
  final VoidCallback? onPickDay;

  /// The note's day, which the day button shows, and today. Null on a page
  /// with no days, such as Shared's, which has no week.
  final DateTime? day;
  final DateTime? today;

  /// Whether the week is open under the header. The day button turns it.
  final bool weekOpen;
  final VoidCallback? onWeekToggled;
  final Widget? week;

  /// Who else has the note, at the left of the day button.
  final List<SpaceMember> members;
  final List<Collaborator> present;
  final String currentUserId;
  final VoidCallback? onMembers;

  /// The note's calculations switch, before Kapy AI on a phone at least
  /// [calculationsRoom] wide; narrower, it is in the menu only (KAP-601).
  final Widget? calculations;

  /// Kapy AI's button, between the day and More. Null where it is off.
  final Widget? assistant;

  /// While a note with words in it is being typed in (M08) the row of
  /// buttons steps back, and the week and the tasks line stay as they are.
  final bool typing;

  /// The row of buttons, and the line that opens the tasks.
  static const double rowHeight = 52;

  /// The narrowest phone that takes the calculations switch beside Back, the
  /// day, Kapy AI and More with the avatars still in sight. An iPhone SE
  /// (375) has it; a 320 pt phone keeps it in the menu.
  static const double calculationsRoom = 360;
  static const double tasksHeight = 44;

  /// "2 tasks on Fri 21" for a day still to come, whose waiting tasks it
  /// counts, or "6 tasks today" for today and any day before it, which count
  /// today's list.
  static String tasksLine(int count, DateTime day, DateTime today) {
    final tasks = count == 1 ? '1 task' : '$count tasks';
    return day.isAfter(today)
        ? '$tasks on ${SidebarTimestamp.weekdayAndDay(day)}'
        : '$tasks today';
  }

  @override
  Widget build(BuildContext context) {
    final day = this.day;
    final today = this.today;
    final week = this.week;
    final regular = onList != null;
    final open = (weekOpen || regular) && week != null;
    final calculations = MediaQuery.sizeOf(context).width >= calculationsRoom
        ? this.calculations
        : null;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: KeyedSubtree(
        key: const ValueKey('phone-note-header'),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AnimatedOpacity(
              key: const ValueKey('phone-note-header-row'),
              opacity: typing ? 0.5 : 1,
              duration: const Duration(milliseconds: 150),
              child: SizedBox(
                height: rowHeight,
                child: Padding(
                  padding: regular
                      ? const EdgeInsets.symmetric(horizontal: 8)
                      : const EdgeInsets.only(left: 12, right: 6),
                  child: Row(
                    children: [
                      if (onList case final onList?)
                        _ListButton(shown: listShown, onPressed: onList)
                      else
                        _BackButton(onPressed: onBack),
                      const Spacer(),
                      if (members.any((m) => m.userId != currentUserId))
                        Flexible(
                          child: Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: MemberAvatars(
                              members: members,
                              present: present,
                              currentUserId: currentUserId,
                              onPressed: onMembers,
                            ),
                          ),
                        ),
                      if (day != null && today != null)
                        _DayButton(
                          day: day,
                          open: open,
                          opensCalendar: regular,
                          onPressed: onPickDay ?? onWeekToggled,
                        ),
                      ?calculations,
                      ?assistant,
                      Builder(
                        builder: (button) => CompactIconButton(
                          key: const ValueKey('page-more'),
                          tooltip: 'More',
                          extent: AppControlMetrics.iconButtonExtent,
                          radius: 10,
                          onPressed: menu.groups.every((group) => group.isEmpty)
                              ? null
                              : () => _showMenu(button),
                          icon: KapyIcon(
                            KapyIcons.moreVerticalRounded,
                            size: AppControlMetrics.iconAction,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (open) ...[week],
          ],
        ),
      ),
    );
  }

  /// Opens under More, its right edge on the button's, in M09's groups.
  void _showMenu(BuildContext button) {
    final box = button.findRenderObject() as RenderBox?;
    if (box == null) return;
    final at = box.localToGlobal(Offset(box.size.width, box.size.height + 4));
    var spot = spotAt(at);
    unawaited(
      showKapyContextMenu<String>(
        context: button,
        globalPosition: at,
        onClosed: (placed) => spot = placed,
        items: kapyMenuItems(
          menu,
          key: (value) => 'page-more-$value',
          height: 44,
        ),
      ).then((choice) {
        if (choice != null) onMenu(choice, spot);
      }),
    );
  }
}

/// The end of a [PhoneNoteHeader], drawn by the page under it so it turns
/// with the note: under an open week the day's
/// tasks line or some room, the day's notes as tabs, then the hairline.
class PhoneNoteHeaderEnd extends StatelessWidget {
  const PhoneNoteHeaderEnd({
    super.key,
    required this.weekOpen,
    this.tasksLine,
    this.onTasks,
    this.tabs,
  });

  /// Whether an open week is over it, under which comes the day's tasks
  /// line, [tasksLine], or where there is none and no [tabs], some room.
  final bool weekOpen;
  final String? tasksLine;
  final VoidCallback? onTasks;
  final Widget? tabs;

  @override
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(
    maxScaleFactor: 1.3,
    child: DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: context.palette.pageBorder)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (weekOpen)
            if ((tasksLine, onTasks) case (final label?, final onPressed?))
              _TasksLine(label: label, onPressed: onPressed)
            else if (tabs == null)
              const SizedBox(height: 8),
          ?tabs,
        ],
      ),
    ),
  );
}

/// ← Back: to the list the note was opened from. It names no place, so it
/// is true from any list, Hidden Notes' included.
class _BackButton extends StatelessWidget {
  const _BackButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      label: 'Back',
      excludeSemantics: true,
      onTap: onPressed,
      child: TextButton(
        key: const ValueKey('note-back'),
        onPressed: onPressed,
        style: TextButton.styleFrom(
          minimumSize: const Size(44, 44),
          padding: const EdgeInsets.only(left: 8, right: 10),
          foregroundColor: palette.textPrimary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            KapyIcon(
              KapyIcons.arrowBackRounded,
              size: AppControlMetrics.iconAction,
              color: palette.textSecondary,
            ),
            const SizedBox(width: 8),
            Text(
              'Back',
              maxLines: 1,
              style: chromeStyle(
                size: AppTypeScale.control,
                line: 20,
                weight: AppWeight.regular,
                color: palette.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Hides or shows the list beside the note, the sidebar icon in a 44 pt
/// target where the phone has Back.
class _ListButton extends StatelessWidget {
  const _ListButton({required this.shown, required this.onPressed});

  final bool shown;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final label = shown ? 'Hide list' : 'Show list';
    return CompactIconButton(
      key: const ValueKey('note-list'),
      tooltip: label,
      semanticLabel: label,
      extent: 44,
      radius: 10,
      onPressed: onPressed,
      icon: KapyIcon(
        KapyIcons.menuOpenRounded,
        size: AppControlMetrics.iconAction,
      ),
    );
  }
}

/// The note's date in a 30 chip on the control fill, its figure in the
/// text's colour on any day, as 2IW2-0 draws it, inside a 44 pt target: it
/// opens and closes the week, or with [opensCalendar] opens the calendar.
class _DayButton extends StatelessWidget {
  const _DayButton({
    required this.day,
    required this.open,
    required this.opensCalendar,
    required this.onPressed,
  });

  final DateTime day;
  final bool open;
  final bool opensCalendar;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      toggled: opensCalendar ? null : open,
      label: opensCalendar
          ? 'Pick a day'
          : open
          ? 'Hide the week'
          : 'Show the week',
      excludeSemantics: true,
      onTap: onPressed,
      child: InkResponse(
        key: const ValueKey('page-day'),
        onTap: onPressed,
        radius: 22,
        highlightShape: BoxShape.rectangle,
        child: SizedBox.square(
          dimension: 44,
          child: Center(
            child: Container(
              key: const ValueKey('page-day-chip'),
              constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              decoration: BoxDecoration(
                color: palette.controlBackground,
                borderRadius: BorderRadius.circular(7),
              ),
              child: Text(
                textAlign: TextAlign.center,
                '${day.day}',
                maxLines: 1,
                style: chromeStyle(
                  size: 14,
                  line: 18,
                  weight: AppWeight.regular,
                  color: palette.textPrimary,
                  tabular: true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "2 tasks on Fri 21 ›", which opens the tasks sheet.
class _TasksLine extends StatelessWidget {
  const _TasksLine({required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      key: const ValueKey('page-tasks-line'),
      onTap: onPressed,
      child: Container(
        height: PhoneNoteHeader.tasksHeight,
        padding: const EdgeInsets.only(left: 20, right: 18),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: chromeStyle(
                  size: AppTypeScale.control,
                  line: 20,
                  weight: AppWeight.regular,
                  color: palette.textSecondary,
                ),
              ),
            ),
            KapyIcon(
              KapyIcons.chevronRightRounded,
              size: 16,
              color: palette.textTertiary,
            ),
          ],
        ),
      ),
    );
  }
}
