import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import 'control_surface.dart';

/// The parts every settings pane is built from.
///
/// In a file of their own so that the panes living elsewhere — the account
/// and sharing ones — are made of the same rows, groups and headings as the
/// rest. Built out of their own forms and paragraphs, they read as a
/// different app wedged into the middle of settings.
/// How big a settings row is allowed to be.
///
/// A pointer can hit an eight-pixel gap and read eleven-point type; a thumb
/// can do neither. This is the same split [AppControlMetrics] already makes
/// for icon buttons, applied to the rows those buttons sit beside.
class SettingsMetrics {
  const SettingsMetrics._();

  static bool get _touch => !AppPlatform.hasPointer;

  /// Where a row's icon sits, and where its words start when the card has an
  /// icon column. A sub-row with no icon of its own still starts its words
  /// there, so the titles in a card line up.
  static const double iconInset = 12;
  static const double titleInset = 37;
  static const double iconSize = 14;

  /// A row's side padding, and where a hairline between two rows starts: 14
  /// on a phone's card, as Refine D v2 draws it, 12 beside a pointer.
  static double get inset => _touch ? 14 : iconInset;

  static EdgeInsets get padding => _touch
      ? const EdgeInsets.fromLTRB(14, 12, 14, 12)
      : const EdgeInsets.fromLTRB(iconInset, 0, iconInset, 0);

  /// A single line. A row with a description is [describedRowHeight].
  static double get minRowHeight => _touch ? 48 : 40;
  static double get describedRowHeight => 56;
  static double get gap => 12;

  /// The scale is three steps: the pane's title, then what a row is (13
  /// beside a pointer, 14 on Windows), then the heading over a group
  /// ([groupHeadingStyle]) and every line that explains. A row's title stays
  /// regular on a computer and a phone; the steps read apart by size and by
  /// the grey each is set in.
  static double get titleSize => _touch
      ? 15
      : AppPlatform.isWindows
      ? 14
      : 13;
  static double get subtitleSize => _touch ? 13 : 12;
  static double get noteSize => AppPlatform.isWindows
      ? AppTypeScale.caption
      : _touch
      ? 11
      : 12;
  static double get buttonLabelSize => _touch ? 12 : 13;
  static double get chevronSize => _touch ? 21 : 13;

  /// Where a group's heading, and a note under a card, start their words:
  /// beside a pointer, in line with the words of the rows in the card.
  static double get labelInset => _touch ? inset : 10.5;
  static double get noteInset => _touch ? 3 : iconInset;

  /// The height of a control at the end of a row: a button, a menu, a well.
  static double get controlHeight => _touch ? 32 : 24;

  /// Between one group and the heading of the next.
  static const double groupGap = 22;
}

/// The heading over a group, naming what the rows in it are about. Sentence
/// case, in [groupHeadingStyle] on a computer and a phone.
class SettingsLabel extends StatelessWidget {
  const SettingsLabel(this.text, {super.key, this.detail, this.caption});

  /// In sentence case.
  final String text;

  /// A few words beside the heading, for a group whose rows share something
  /// the heading alone does not say.
  final String? detail;

  /// A line of its own under the heading, for a group whose heading needs a
  /// sentence rather than a few words.
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final detail = this.detail;
    final caption = this.caption;
    // The heading yields to the line beside it when the two cannot share
    // the width; at every width they can, it keeps its natural size.
    final heading = LayoutBuilder(
      builder: (context, box) => Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: math.max(0, box.maxWidth - (detail == null ? 0 : 96)),
            ),
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: groupHeadingStyle(palette).copyWith(
                color: AppPlatform.hasPointer
                    ? palette.textSecondary
                    : palette.textTertiary,
              ),
            ),
          ),
          if (detail != null) ...[
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  height: 16 / 12,
                  color: palette.textTertiary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
    return Padding(
      padding: EdgeInsets.only(left: SettingsMetrics.labelInset, bottom: 8),
      child: caption == null
          ? heading
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                heading,
                const SizedBox(height: 2),
                Text(
                  caption,
                  style: TextStyle(
                    fontSize: 12,
                    height: 16 / 12,
                    color: palette.textTertiary,
                  ),
                ),
              ],
            ),
    );
  }
}

/// A card of rows: a fill, no outline, radius 10. Hairlines start at the
/// icon's left edge and run to the card's right edge, with none above the
/// first row or below the last.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return KapyControlSurface(
      color: palette.cardBackground,
      radius: AppRadii.group,
      borderColor: palette.increasedContrast
          ? palette.controlBorder
          : Colors.transparent,
      child: Column(
        children: [
          for (var index = 0; index < children.length; index++) ...[
            if (index > 0)
              Divider(
                height: AppPlatform.hasPointer ? 1 : 0.5,
                thickness: AppPlatform.hasPointer ? 1 : 0.5,
                indent: SettingsMetrics.inset,
                color: palette.pageBorder,
              ),
            children[index],
          ],
        ],
      ),
    );
  }
}

/// The small print under a group: what it is for, or what it costs.
///
/// Below the rows rather than above them, so a pane reads as its controls
/// first. An [icon] marks the one note on a pane worth stopping for.
class SettingsNote extends StatelessWidget {
  const SettingsNote(this.text, {super.key, this.icon});

  final String text;
  final KapyIconData? icon;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final style = TextStyle(
      fontSize: SettingsMetrics.noteSize,
      height: 1.4,
      color: AppPlatform.isWindows
          ? palette.textSecondary
          : palette.textTertiary,
    );
    final icon = this.icon;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        SettingsMetrics.noteInset,
        6,
        SettingsMetrics.noteInset,
        0,
      ),
      child: icon == null
          ? Text(text, style: style)
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1, right: 6),
                  child: KapyIcon(icon, size: 12, color: palette.textTertiary),
                ),
                Expanded(child: Text(text, style: style)),
              ],
            ),
    );
  }
}

/// The dot beside a setting that is no longer at its default.
class SettingsChangedDot extends StatelessWidget {
  const SettingsChangedDot({super.key});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    key: const ValueKey('settings-changed-dot'),
    decoration: BoxDecoration(
      color: context.palette.textTertiary,
      shape: BoxShape.circle,
    ),
    child: const SizedBox.square(dimension: 5),
  );
}

/// A row's words: what it is, and — optionally — a line saying more.
class SettingsRowCopy extends StatelessWidget {
  const SettingsRowCopy({
    super.key,
    required this.title,
    this.subtitle,
    this.titleColor,
    this.subtitleColor,
    this.changed = false,
    this.tag,
    this.maxSubtitleLines = 2,
  });

  final String title;
  final String? subtitle;

  /// How many lines the description may take before it is cut: two, and a
  /// third in the narrow, stacked dialog, which has less width to give it.
  final int maxSubtitleLines;
  final Color? titleColor;
  final Color? subtitleColor;

  /// Marks the setting as moved off its default.
  final bool changed;

  /// Where the setting applies, when that is narrower than everywhere:
  /// "Mac and Windows".
  final String? tag;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final pointer = AppPlatform.hasPointer;
    final subtitle = this.subtitle;
    final tag = this.tag;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: chromeStyle(
                  size: SettingsMetrics.titleSize,
                  line: pointer ? 18 : 20,
                  weight: AppWeight.regular,
                  color: titleColor ?? palette.textPrimary,
                ),
              ),
            ),
            if (changed) ...[
              const SizedBox(width: 7),
              const SettingsChangedDot(),
            ],
            if (tag != null) ...[
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  tag,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  softWrap: false,
                  style: TextStyle(
                    fontSize: pointer ? 12 : 11,
                    color: palette.textTertiary,
                  ),
                ),
              ),
            ],
          ],
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 2),
          Text(
            subtitle,
            maxLines: maxSubtitleLines,
            overflow: TextOverflow.ellipsis,
            style: chromeStyle(
              size: SettingsMetrics.subtitleSize,
              line: 16,
              weight: AppWeight.regular,
              color: subtitleColor ?? palette.textTertiary,
            ),
          ),
        ],
      ],
    );
  }
}

/// The one row every other row is a kind of: its words, and whatever sits
/// at the end.
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.title,
    this.subtitle,
    this.tag,
    this.trailing,
    this.wide = false,
    this.below,
    this.changed = false,
    this.onReset,
    this.onTap,
    this.destructive = false,
    this.flush = false,
    this.icon,
    this.iconSlot = false,
  });

  final String title;
  final String? subtitle;
  final String? tag;
  final Widget? trailing;

  /// Whether [trailing] is too wide to sit beside the words on a phone or in
  /// a narrow window, where it goes under them instead.
  final bool wide;

  /// Anything the row shows under its words: a download's progress.
  final Widget? below;

  /// Whether the setting is off its default, which puts a dot by its name and
  /// — given [onReset] — the button that puts it back.
  final bool changed;
  final VoidCallback? onReset;

  /// Null leaves the row as a statement rather than a control.
  final VoidCallback? onTap;

  /// Red, for the one or two rows that cannot be taken back.
  final bool destructive;

  /// Straight on the pane rather than in a card: no padding and no least
  /// height, so its words line up with the headings around it.
  final bool flush;

  /// A 14 px mark at the row's left. Null leaves the slot empty when
  /// [iconSlot] is set, so a sub-row's title still lines up with the rest.
  final KapyIconData? icon;
  final bool iconSlot;

  @override
  Widget build(BuildContext context) {
    if (!wide || !AppPlatform.hasPointer) return _row(context, under: wide);
    return LayoutBuilder(
      builder: (context, constraints) =>
          _row(context, under: constraints.maxWidth < 560),
    );
  }

  Widget _row(BuildContext context, {required bool under}) {
    final danger = Theme.of(context).colorScheme.error;
    final onReset = changed ? this.onReset : null;
    final control = this.trailing;
    final trailing = onReset == null
        ? control
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SettingsResetButton(onPressed: onReset),
              if (control != null && !under) ...[
                const SizedBox(width: 4),
                control,
              ],
            ],
          );
    final below = this.below;
    final slot = icon != null || iconSlot;
    final described = subtitle != null;
    // Something set under the words makes the row taller than its least
    // height, so beside a pointer it takes the same air above and below that
    // a described row has.
    final stacked = below != null || (under && control != null);
    final row = Container(
      constraints: BoxConstraints(
        minHeight: flush
            ? 0
            : described
            ? SettingsMetrics.describedRowHeight
            : SettingsMetrics.minRowHeight,
      ),
      padding: flush
          ? EdgeInsets.zero
          : stacked && AppPlatform.hasPointer
          ? const EdgeInsets.symmetric(
              horizontal: SettingsMetrics.iconInset,
              vertical: 10,
            )
          : SettingsMetrics.padding,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (slot)
                SizedBox(
                  width: SettingsMetrics.titleInset - SettingsMetrics.iconInset,
                  child: icon == null
                      ? null
                      : Align(
                          alignment: Alignment.centerLeft,
                          child: KapyIcon(
                            icon!,
                            size: SettingsMetrics.iconSize,
                            color: context.palette.textSecondary,
                          ),
                        ),
                ),
              Expanded(
                child: SettingsRowCopy(
                  title: title,
                  subtitle: subtitle,
                  tag: tag,
                  changed: changed,
                  titleColor: destructive ? danger : null,
                  maxSubtitleLines:
                      AppPlatform.hasPointer &&
                          MediaQuery.sizeOf(context).width < 600
                      ? 3
                      : 2,
                ),
              ),
              if (under && onReset != null) ...[
                SizedBox(width: SettingsMetrics.gap),
                SettingsResetButton(onPressed: onReset),
              ] else if (!under && trailing != null) ...[
                SizedBox(width: SettingsMetrics.gap),
                trailing,
              ],
            ],
          ),
          if (under && control != null) ...[
            const SizedBox(height: 10),
            // Under the words, a control starts where the words do.
            Padding(
              padding: EdgeInsets.only(
                left: slot
                    ? SettingsMetrics.titleInset - SettingsMetrics.iconInset
                    : 0,
              ),
              child: Align(alignment: Alignment.centerLeft, child: control),
            ),
          ],
          if (below != null) ...[
            SizedBox(height: flush ? SettingsMetrics.groupGap : 10),
            below,
          ],
        ],
      ),
    );
    final onTap = this.onTap;
    if (onTap == null) return row;
    return Semantics(
      button: true,
      child: InkWell(onTap: onTap, child: row),
    );
  }
}

/// A row that is a switch, and flips from anywhere on it.
class SettingsToggleRow extends StatelessWidget {
  const SettingsToggleRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
    this.tag,
    this.changed = false,
    this.onReset,
    this.icon,
    this.iconSlot = false,
  });

  final String title;
  final String subtitle;
  final String? tag;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool changed;
  final VoidCallback? onReset;
  final KapyIconData? icon;
  final bool iconSlot;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    final row = SettingsRow(
      title: title,
      subtitle: subtitle,
      tag: tag,
      changed: changed,
      onReset: onReset,
      icon: icon,
      iconSlot: iconSlot,
      trailing: ExcludeSemantics(
        child: SettingsSwitch(value: value, enabled: onChanged != null),
      ),
    );
    return Semantics(
      toggled: value,
      button: true,
      enabled: onChanged != null,
      child: onChanged == null
          ? row
          : InkWell(onTap: () => onChanged(!value), child: row),
    );
  }
}

/// The small button at the end of a row.
class SettingsRowButton extends StatelessWidget {
  const SettingsRowButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.prominent = false,
    this.destructive = false,
  });

  final String label;
  final VoidCallback? onPressed;

  /// The sage tint, for the one action a row is there to offer: Get Pro.
  final bool prominent;

  /// Red, for an action that cannot be taken back.
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final danger = Theme.of(context).colorScheme.error;
    final pointer = AppPlatform.hasPointer;
    final (background, foreground, border) = prominent
        ? (palette.tonalBackground, palette.tonalForeground, null)
        : destructive
        ? (
            danger.withValues(alpha: 0.1),
            danger,
            danger.withValues(alpha: 0.25),
          )
        : (palette.controlBackground, palette.textPrimary, null);
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: Size(0, SettingsMetrics.controlHeight),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        backgroundColor: background,
        foregroundColor: foreground,
        disabledForegroundColor: palette.textTertiary,
        side: border == null
            ? null
            : BorderSide(
                color: border,
                width: pointer ? 1 : AppHairline.of(context),
              ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.control),
        ),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: SettingsMetrics.buttonLabelSize,
          fontWeight: AppWeight.font(AppWeight.regular),
          fontVariations: AppWeight.wght(AppWeight.regular),
          height: pointer ? 16 / 12.5 : null,
        ),
      ),
    );
  }
}

/// A row's current choice where the choice opens a list: "Last opened note",
/// with the chevron that says a list is behind it.
class SettingsMenuButton extends StatelessWidget {
  const SettingsMenuButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.leading,
    this.chevron = true,
  });

  final String label;
  final VoidCallback onPressed;

  /// What goes before the label: a theme's accent.
  final Widget? leading;

  /// Whether a list is behind it. A time is chosen from one too, but reads
  /// as a field.
  final bool chevron;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 280),
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          minimumSize: Size(0, SettingsMetrics.controlHeight),
          padding: EdgeInsets.only(
            left: leading != null
                ? 8
                : chevron
                ? 10
                : 9,
            right: chevron ? 8 : 9,
          ),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          backgroundColor: palette.controlBackground,
          foregroundColor: palette.textPrimary,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.control),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leading case final leading?) ...[
              leading,
              const SizedBox(width: 5),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: chromeStyle(
                  size: SettingsMetrics.buttonLabelSize,
                  line: SettingsMetrics.buttonLabelSize + 2,
                  weight: AppWeight.regular,
                  color: palette.textPrimary,
                  tabular: !chevron,
                ),
              ),
            ),
            if (chevron) ...[
              const SizedBox(width: 6),
              KapyIcon(
                KapyIcons.chevronDownRounded,
                size: 13,
                color: palette.textTertiary,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// What a row is set to, said quietly at its end, with a chevron where the
/// row opens somewhere.
class SettingsValue extends StatelessWidget {
  const SettingsValue(this.label, {super.key, this.chevron = true});

  final String label;
  final bool chevron;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 200),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: SettingsMetrics.buttonLabelSize,
              color: palette.textDescription,
            ),
          ),
        ),
        if (chevron) ...[
          const SizedBox(width: 6),
          KapyIcon(
            KapyIcons.chevronRightRounded,
            size: SettingsMetrics.chevronSize,
            color: palette.textTertiary,
          ),
        ],
      ],
    );
  }
}

/// Puts one setting back to its default.
class SettingsResetButton extends StatelessWidget {
  const SettingsResetButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final extent = AppPlatform.hasPointer ? 24.0 : 34.0;
    return IconButton(
      key: const ValueKey('settings-reset'),
      onPressed: onPressed,
      tooltip: 'Back to default',
      icon: const KapyIcon(KapyIcons.undoRounded, size: 14),
      color: context.palette.textTertiary,
      padding: EdgeInsets.zero,
      constraints: BoxConstraints.tightFor(width: extent, height: extent),
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.control),
        ),
      ),
    );
  }
}

/// A choice between a few options a word can name — Light or Dark, Plain or
/// Ruled — set side by side in a sunken track.
class SettingsSegmented<T> extends StatelessWidget {
  const SettingsSegmented({
    super.key,
    required this.options,
    required this.selected,
    required this.labelFor,
    required this.keyFor,
    required this.onSelected,
    this.styleFor,
    this.enabledFor,
    this.width,
    this.slim = false,
  });

  final List<T> options;
  final T selected;
  final String Function(T option) labelFor;

  /// Each option gets a key of its own, so a test can pick one by name.
  final Key Function(T option) keyFor;
  final ValueChanged<T> onSelected;

  /// A label set in what it names, as each writing font is.
  final TextStyle Function(T option)? styleFor;

  /// Whether an option can be chosen. One that cannot is still shown, dimmed,
  /// so the choice reads the same everywhere.
  final bool Function(T option)? enabledFor;

  /// How wide the track is beside a pointer, its options sharing it equally,
  /// as Appearance's mode is drawn. Null fits the track to its labels.
  final double? width;

  /// A phone's track at 32 tall rather than 36, as Mode's is drawn.
  final bool slim;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final pointer = AppPlatform.hasPointer;
    final fitted = pointer && width == null;
    final labelSize = pointer ? 12.5 : 13.0;
    final light = palette.brightness == Brightness.light;
    TextStyle labelStyle(T option) =>
        (styleFor?.call(option) ?? const TextStyle()).copyWith(
          fontSize: labelSize,
          height: (pointer ? 15 : 16) / labelSize,
          letterSpacing: AppTracking.of(labelSize),
        );
    Widget segment(T option) {
      final chosen = option == selected;
      final enabled = enabledFor?.call(option) ?? true;
      final label = Text(
        labelFor(option),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: labelStyle(option).copyWith(
          color: chosen
              ? palette.textPrimary
              : enabled
              ? palette.textDescription
              : palette.textTertiary.withValues(alpha: 0.6),
          fontWeight: chosen && !pointer ? FontWeight.w500 : null,
        ),
      );
      return Semantics(
        button: true,
        selected: chosen,
        enabled: enabled,
        inMutuallyExclusiveGroup: true,
        child: InkWell(
          key: keyFor(option),
          onTap: enabled && !chosen ? () => onSelected(option) : null,
          borderRadius: BorderRadius.circular(pointer ? 6 : 7),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            height: pointer
                ? 22
                : slim
                ? 28
                : 32,
            alignment: Alignment.center,
            padding: EdgeInsets.symmetric(horizontal: pointer ? 9 : 8),
            decoration: BoxDecoration(
              color: chosen ? palette.segmentSelected : null,
              borderRadius: BorderRadius.circular(pointer ? 6 : 7),
              border: chosen && palette.increasedContrast
                  ? Border.all(color: palette.accent)
                  : chosen && light
                  ? Border.all(color: palette.separator, width: 0.5)
                  : null,
            ),
            // A phone's label shrinks a little rather than losing letters.
            child: pointer
                ? label
                : FittedBox(fit: BoxFit.scaleDown, child: label),
          ),
        ),
      );
    }

    return Container(
      width: pointer ? width : null,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: palette.wellBackground,
        borderRadius: BorderRadius.circular(pointer ? 7 : 9),
        border: palette.increasedContrast
            ? Border.all(color: palette.controlBorder)
            : null,
      ),
      child: InkLayer(
        child: fitted
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final option in options) ...[
                    if (option != options.first) const SizedBox(width: 2),
                    Flexible(child: segment(option)),
                  ],
                ],
              )
            : LayoutBuilder(
                builder: (context, constraints) {
                  // Options share the track equally, unless a phone's share is
                  // too narrow for a label: then each is as wide as its label.
                  final scaler = MediaQuery.textScalerOf(context);
                  final base = DefaultTextStyle.of(context).style;
                  int measure(T option) {
                    final painter = TextPainter(
                      text: TextSpan(
                        text: labelFor(option),
                        style: base.merge(labelStyle(option)),
                      ),
                      textDirection: TextDirection.ltr,
                      textScaler: scaler,
                      maxLines: 1,
                    )..layout();
                    final width = painter.width.ceil() + 16;
                    painter.dispose();
                    return width;
                  }

                  final widths = [
                    for (final option in options) pointer ? 1 : measure(option),
                  ];
                  final share =
                      (constraints.maxWidth - 2 * (options.length - 1)) /
                      options.length;
                  final even =
                      pointer || widths.every((width) => width <= share);
                  return Row(
                    children: [
                      for (final (index, option) in options.indexed) ...[
                        if (index > 0) const SizedBox(width: 2),
                        Expanded(
                          flex: even ? 1 : widths[index],
                          child: segment(option),
                        ),
                      ],
                    ],
                  );
                },
              ),
      ),
    );
  }
}

/// A value stepped down or up a notch at a time: note text size.
class SettingsStepper extends StatelessWidget {
  const SettingsStepper({
    super.key,
    required this.label,
    required this.onDecrease,
    required this.onIncrease,
  });

  final String label;

  /// Null at the end of the range.
  final VoidCallback? onDecrease;
  final VoidCallback? onIncrease;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final height = AppPlatform.hasPointer ? 30.0 : 34.0;
    Widget step(
      KapyIconData icon,
      String tooltip,
      Key key,
      VoidCallback? onTap,
    ) => Tooltip(
      message: tooltip,
      child: InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.control),
        child: SizedBox(
          width: 30,
          height: height - 2,
          child: Center(
            child: KapyIcon(
              icon,
              size: 14,
              color: onTap == null
                  ? palette.textTertiary.withValues(alpha: 0.5)
                  : palette.textSecondary,
            ),
          ),
        ),
      ),
    );
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: palette.wellBackground,
        borderRadius: BorderRadius.circular(AppRadii.control),
        border: Border.all(color: palette.controlBorder),
      ),
      child: InkLayer(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            step(
              KapyIcons.removeRounded,
              'Smaller',
              const ValueKey('stepper-down'),
              onDecrease,
            ),
            Container(
              constraints: const BoxConstraints(minWidth: 44),
              height: height - 2,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: BoxDecoration(
                border: Border.symmetric(
                  vertical: BorderSide(color: palette.controlBorder),
                ),
              ),
              child: Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontFamily: AppFonts.ui,
                  fontFamilyFallback: AppFonts.uiFallback,
                  fontSize: 12,
                  fontWeight: AppWeight.font(AppWeight.regular),
                  fontVariations: AppWeight.wght(AppWeight.regular),
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: palette.textPrimary,
                ),
              ),
            ),
            step(
              KapyIcons.addRounded,
              'Larger',
              const ValueKey('stepper-up'),
              onIncrease,
            ),
          ],
        ),
      ),
    );
  }
}

/// How much of an allowance is gone, as a 14 px clock face filling in: the
/// smallest mark that still reads as a proportion.
class SettingsPie extends StatelessWidget {
  const SettingsPie({super.key, required this.fraction, this.fill, this.track});

  /// Null while it is not known yet, which draws the empty face.
  final double? fraction;

  /// The wedge and the ring, for a face drawn where the theme's own would not
  /// show, such as over a video's picture.
  final Color? fill;
  final Color? track;

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: const Size.square(14),
    painter: _PiePainter(
      fraction: (fraction ?? 0).clamp(0.0, 1.0),
      fill:
          fill ??
          ((fraction ?? 0) >= 1
              ? Theme.of(context).colorScheme.error
              : Theme.of(context).colorScheme.primary),
      track: track ?? context.palette.textTertiary,
    ),
  );
}

class _PiePainter extends CustomPainter {
  const _PiePainter({
    required this.fraction,
    required this.fill,
    required this.track,
  });

  final double fraction;
  final Color fill;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2;
    canvas.drawCircle(
      center,
      radius - 0.75,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = track,
    );
    if (fraction <= 0) return;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius - 3),
      -math.pi / 2,
      2 * math.pi * fraction,
      true,
      Paint()..color = fill,
    );
  }

  @override
  bool shouldRepaint(_PiePainter old) =>
      old.fraction != fraction || old.fill != fill || old.track != track;
}

/// The switch at the end of a toggle row. A capsule 36 × 16, accent when on
/// and the off track when off, with a white knob. The row around it is the
/// control; this shows which way it is set, and rings itself in the accent
/// when it is focused.
class SettingsSwitch extends StatelessWidget {
  const SettingsSwitch({super.key, required this.value, this.enabled = true});

  final bool value;
  final bool enabled;

  static const double width = 36;
  static const double height = 16;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      toggled: value,
      enabled: enabled,
      child: Focus(
        canRequestFocus: enabled,
        child: Builder(
          builder: (context) {
            final node = Focus.of(context);
            return ListenableBuilder(
              listenable: node,
              builder: (context, _) {
                final focused = node.hasFocus;
                return Opacity(
                  opacity: enabled ? 1 : 0.45,
                  child: AnimatedContainer(
                    key: const ValueKey('compact-switch-indicator'),
                    duration: const Duration(milliseconds: 140),
                    curve: Curves.easeOutCubic,
                    width: width,
                    height: height,
                    padding: const EdgeInsets.all(1.75),
                    foregroundDecoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(height / 2),
                      border: Border.all(
                        color: focused ? palette.accent : Colors.transparent,
                        width: 1.5,
                        strokeAlign: BorderSide.strokeAlignOutside,
                      ),
                    ),
                    decoration: BoxDecoration(
                      color: value
                          ? palette.accentFill
                          : palette.switchTrackOff,
                      borderRadius: BorderRadius.circular(height / 2),
                    ),
                    child: AnimatedAlign(
                      duration: const Duration(milliseconds: 140),
                      curve: Curves.easeOutCubic,
                      alignment: value
                          ? Alignment.centerRight
                          : Alignment.centerLeft,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: palette.switchThumb,
                          borderRadius: BorderRadius.circular(6.25),
                        ),
                        child: const SizedBox(width: 20.5, height: 12.5),
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}
