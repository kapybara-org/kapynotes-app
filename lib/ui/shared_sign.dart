import 'package:material_ui/material_ui.dart';

import '../core/region_time.dart';
import '../core/theme.dart';
import '../data/note.dart';
import '../pages/note_pages.dart';
import '../sync/sharing.dart';
import '../sync/spaces.dart' show SpaceMember;
import 'sidebar_timestamp.dart';

/// What of a note is out: a page anyone with its link can open, and the
/// people it is shared with. One small sign says so, the same in the list
/// and at the top of the note, and pressing it opens Share.
@immutable
class SharedSign {
  const SharedSign({
    required this.page,
    required this.withPeople,
    this.people = 0,
  });

  /// Whether a page of the note is switched on.
  final bool page;

  /// Whether the note is in a space shared with other people.
  final bool withPeople;

  /// How many other people the note is shared with, once they are known.
  final int people;

  /// [note]'s sign, or null when nothing of it is out.
  static SharedSign? of(Note note, {Sharing? sharing, NotePages? pages}) {
    final page = pages?.pageOf(note.id) != null;
    final withPeople = sharing != null && note.isShared;
    if (!page && !withPeople) return null;
    final members = withPeople
        ? sharing.spaceById(note.spaceId)?.members ?? const <SpaceMember>[]
        : const <SpaceMember>[];
    final others = members.where((member) => member.userId != sharing?.userId);
    return SharedSign(
      page: page,
      withPeople: withPeople,
      people: others.length,
    );
  }

  /// Shared · a page, Shared · 2 people, Shared · a page and 2 people.
  String get label {
    final parts = [
      if (page) 'a page',
      if (people == 1) '1 person' else if (people > 1) '$people people',
    ];
    return parts.isEmpty ? 'Shared' : 'Shared · ${parts.join(' and ')}';
  }

  /// A page's sign is Share's; people alone keep theirs.
  KapyIconData get icon =>
      page ? KapyIcons.shareRounded : KapyIcons.groupOutlined;

  @override
  bool operator ==(Object other) =>
      other is SharedSign &&
      other.page == page &&
      other.withPeople == withPeople &&
      other.people == people;

  @override
  int get hashCode => Object.hash(page, withPeople, people);
}

/// When a page was last put, for a note that changed since, on the reader's
/// clock: As it was at 12:10, As it was yesterday, 12:10, or As it was on
/// Fri 8 Jan, 12:10.
String pageAsItWas(DateTime at, {required DateTime now}) {
  final day = DateTime(at.year, at.month, at.day);
  final today = DateTime(now.year, now.month, now.day);
  final clock = clockTime(at);
  return switch (DateTime.utc(
    today.year,
    today.month,
    today.day,
  ).difference(DateTime.utc(day.year, day.month, day.day)).inDays) {
    0 => 'As it was at $clock',
    1 => 'As it was yesterday, $clock',
    _ => 'As it was on ${SidebarTimestamp.shortDay(day, now: today)}, $clock',
  };
}

/// The sign at the top of a note, under its title: what is out, and
/// pressing it opens Share.
class SharedSignPill extends StatelessWidget {
  const SharedSignPill({super.key, required this.sign, this.onPressed});

  final SharedSign sign;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ink = palette.textSecondary;
    final pill = Container(
      key: const ValueKey('note-shared-sign'),
      constraints: const BoxConstraints(minHeight: 26),
      padding: const EdgeInsets.fromLTRB(8, 4, 10, 4),
      decoration: BoxDecoration(
        color: palette.tonalBackground,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          KapyIcon(sign.icon, size: 14, color: ink),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              sign.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextRole.secondary.style(palette, color: ink),
            ),
          ),
        ],
      ),
    );
    final pressed = onPressed;
    return Semantics(
      button: pressed != null,
      label: sign.label,
      onTap: pressed,
      excludeSemantics: true,
      child: pressed == null
          ? pill
          : MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(onTap: pressed, child: pill),
            ),
    );
  }
}
