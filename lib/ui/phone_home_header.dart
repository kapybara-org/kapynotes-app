import 'package:material_ui/material_ui.dart';

import '../billing/billing.dart';
import '../core/theme.dart';
import '../data/writing_streak.dart';
import '../sync/auth_api.dart';
import 'spaces_rail.dart' show AccountAvatar, StreakMark;

/// Which of a phone's headers is on screen: Notes' tab on its Notes or its
/// Folders heading, or Tasks' tab.
enum PhoneHeading { notes, folders, tasks }

/// The header of a phone's Notes and Tasks tabs: Notes' two headings, Notes
/// with its count and Folders, the one on screen bright, or Tasks' one title
/// with its count; then the writing streak and the avatar that opens
/// Settings.
///
/// Notes keeps its count beside it, dimmed with it, while Folders is on
/// screen, so the headings sit close and neither moves when you swipe
/// between them. Where the row has no room, the streak drops its word first,
/// then the notes count goes; the titles shrink only past both, at the
/// largest text on the narrowest phone.
class PhoneHomeHeader extends StatelessWidget {
  const PhoneHomeHeader({
    super.key,
    required this.heading,
    required this.notesCount,
    this.tasksCount = 0,
    required this.onNotes,
    this.onFolders,
    this.foldersDot = false,
    this.streak,
    this.user,
    this.billing,
    this.signedOut,
    required this.onSettings,
    this.single = false,
  });

  final PhoneHeading heading;

  /// How many notes Notes holds, and how many open tasks Tasks holds.
  final int notesCount;
  final int tasksCount;
  final VoidCallback onNotes;

  /// Null leaves Folders out, for the regular layout, whose rail holds it.
  final VoidCallback? onFolders;

  /// Whether something waits in Shared, which Folders holds: a clay dot
  /// after Folders while Notes is on screen. On Folders, Shared's tile
  /// carries it.
  final bool foldersDot;

  /// The writing streak, shown while it runs.
  final WritingStreak? streak;

  /// Who is signed in, for the avatar's initial. Null while nobody is.
  final AccountUser? user;

  /// The account's plan, for Pro's crown on the face.
  final Billing? billing;

  /// What the avatar says while nobody is signed in, or null.
  final String? signedOut;
  final VoidCallback onSettings;

  /// The regular layout's list header: only the title of the page on
  /// screen, since its rail holds the others, the streak and S.
  final bool single;

  static const double _titleGap = 16;

  /// Any colour, for words only measured.
  static const _measured = Color(0x00000000);
  static const double _countGap = 6;

  List<({String label, int? count, bool selected, VoidCallback? onPressed})>
  get _titles => switch (heading) {
    PhoneHeading.tasks => [
      (label: 'Tasks', count: tasksCount, selected: true, onPressed: null),
    ],
    _ => [
      if (!single || heading == PhoneHeading.notes)
        (
          label: 'Notes',
          count: notesCount,
          selected: heading == PhoneHeading.notes,
          onPressed: onNotes,
        ),
      if (onFolders != null && (!single || heading == PhoneHeading.folders))
        (
          label: 'Folders',
          count: null,
          selected: heading == PhoneHeading.folders,
          onPressed: onFolders,
        ),
    ],
  };

  /// How wide the row is with the counts or without, and the streak whole
  /// or [short], at [scaler].
  double _rowWidth(
    TextScaler scaler, {
    required bool counts,
    required bool short,
  }) {
    double measure(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    final titles = _titles;
    var width =
        PhoneTitleBar.inset +
        (PhoneTitleBar.inset - PhoneTitleBar._reach) +
        _titleGap * (titles.length - 1) +
        _titleGap +
        PhoneTitleBar.avatarTarget;
    for (final title in titles) {
      width += measure(title.label, _Title.labelStyle(_measured));
      final count = title.count;
      if (counts && count != null) {
        width += _countGap + measure('$count', _Title.countStyle(_measured));
      }
    }
    final streak = this.streak;
    if (streak != null && streak.days > 0) {
      width +=
          (12 - PhoneTitleBar._reach) +
          StreakMark.inlineIcon +
          StreakMark.inlineGap +
          measure(
            StreakMark.words(streak, short: short),
            StreakMark.inlineStyle(_measured),
          );
    }
    return width;
  }

  @override
  Widget build(BuildContext context) {
    final streak = this.streak;
    final hasStreak = !single && streak != null && streak.days > 0;
    return LayoutBuilder(
      builder: (context, constraints) {
        var short = false;
        var counts = true;
        if (!single && constraints.hasBoundedWidth) {
          final scaler = MediaQuery.textScalerOf(
            context,
          ).clamp(maxScaleFactor: PhoneTitleBar.maxTextScale);
          bool fits() =>
              _rowWidth(scaler, counts: counts, short: short) <=
              constraints.maxWidth;
          if (!fits()) {
            if (hasStreak) short = true;
            if (!fits()) counts = false;
          }
        }
        return PhoneTitleBar(
          // The titles shrink together only past the streak's word and the
          // count, at the largest text on the narrowest phone.
          title: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              spacing: _titleGap,
              // On one line however tall each is: a count beside Notes
              // makes its title taller at large text.
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                for (final title in _titles)
                  _Title(
                    key: ValueKey('home-title-${title.label.toLowerCase()}'),
                    label: title.label,
                    count: counts ? title.count : null,
                    selected: title.selected,
                    dot:
                        title.label == 'Folders' &&
                        foldersDot &&
                        !title.selected,
                    onPressed: title.onPressed,
                  ),
              ],
            ),
          ),
          trailing: [
            if (hasStreak)
              StreakMark(
                key: const ValueKey('phone-streak'),
                streak: streak,
                inline: true,
                short: short,
              ),
            if (!single)
              AccountAvatar(
                key: const ValueKey('phone-account'),
                label: 'Settings',
                target: PhoneTitleBar.avatarTarget,
                user: user,
                billing: billing,
                signedOut: signedOut,
                onPressed: onSettings,
              ),
          ],
        );
      },
    );
  }
}

/// The frame every phone tab's header is drawn in, Home's and the lists'
/// alike (KAP-462): 48 tall under the status bar, text scaled no further than
/// 1.3×, the title from the 20 pt inset on Home's line, and what ends the row,
/// S last, ending at it. Switching between Notes, Tasks and Kapy AI changes
/// the words in it and moves nothing.
class PhoneTitleBar extends StatelessWidget {
  const PhoneTitleBar({
    super.key,
    this.leading,
    required this.title,
    this.trailing = const [],
  });

  /// Before the title, such as a page's back arrow, from a 6 pt inset.
  final Widget? leading;
  final Widget title;
  final List<Widget> trailing;

  /// How far S's 44 pt target reaches past its 32 pt circle on each side,
  /// into the room around it, so the circle keeps its place.
  static const double _reach = 6;

  static const double height = 48;

  /// Where the title starts, and where the row ends with nothing after it.
  static const double inset = 20;

  /// How far the row's text scales, at most.
  static const double maxTextScale = 1.3;

  /// S's tap target, the same on every tab.
  static const double avatarTarget = 32 + 2 * _reach;

  @override
  Widget build(BuildContext context) {
    final leading = this.leading;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: maxTextScale,
      child: Container(
        height: height,
        padding: EdgeInsets.only(
          left: leading == null ? inset : 6,
          right: trailing.isEmpty ? inset : inset - _reach,
        ),
        child: Row(
          children: [
            ?leading,
            Expanded(child: title),
            if (trailing.isNotEmpty) ...[
              const SizedBox(width: 16),
              Row(spacing: 12 - _reach, children: trailing),
            ],
          ],
        ),
      ),
    );
  }
}

/// One of the header's titles. The one on screen is bright; the other waits
/// a grey quieter. Notes' count follows it as quiet plain figures (2MND-0),
/// dimmed with it while Folders is on screen, and Folders carries Shared's
/// dot while Notes is.
class _Title extends StatelessWidget {
  const _Title({
    super.key,
    required this.label,
    required this.count,
    required this.selected,
    required this.onPressed,
    this.dot = false,
  });

  final String label;
  final int? count;
  final bool selected;
  final bool dot;

  /// Null where the title is the only one, with nothing to turn to.
  final VoidCallback? onPressed;

  static TextStyle labelStyle(Color color) =>
      handTitle(size: 30, line: 36, color: color);

  static TextStyle countStyle(Color color) => chromeStyle(
    size: 13,
    line: 16,
    weight: AppWeight.regular,
    color: color,
    tabular: true,
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final count = this.count;
    final onPressed = this.onPressed;
    final words = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      spacing: PhoneHomeHeader._countGap,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: labelStyle(
                selected ? palette.textHeading : palette.textQuiet,
              ),
            ),
            if (dot)
              Positioned(
                top: 6,
                right: -10,
                child: Container(
                  key: const ValueKey('home-title-folders-dot'),
                  width: 7,
                  height: 7,
                  decoration: const BoxDecoration(
                    color: waitingMarker,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
        if (count != null)
          Opacity(
            opacity: selected ? 1 : 0.55,
            child: Text(
              '$count',
              key: ValueKey('phone-title-count-$label'),
              maxLines: 1,
              softWrap: false,
              style: countStyle(palette.textQuiet),
            ),
          ),
      ],
    );
    final spoken = [
      label,
      if (count != null) '$count',
      if (dot) 'new in Shared',
    ].join(', ');
    // 44 tall to tap, the words a quarter of the way down the room that
    // leaves them, where 2MF7-0 sets them.
    final title = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Align(
        alignment: const Alignment(-1, -0.5),
        widthFactor: 1,
        heightFactor: 1,
        child: words,
      ),
    );
    return Semantics(
      header: onPressed == null,
      button: onPressed != null,
      selected: selected,
      label: spoken,
      excludeSemantics: true,
      onTap: onPressed,
      child: onPressed == null
          ? title
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onPressed,
              child: title,
            ),
    );
  }
}
