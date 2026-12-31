import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/haptics.dart';
import '../core/platform.dart';
import '../core/theme.dart';
import 'large_text.dart';

/// The parts every settings pane is built from.
///
/// In a file of their own so that the panes living elsewhere — the account,
/// sharing and connected apps ones — are made of the same rows, groups and
/// headings as the rest.
///
/// One line per setting: a label at the left, its control at the right, and
/// what is worth explaining in a short footer under the card, as System
/// Settings draws it. A pointer gets 13/18 rows 38 tall; a thumb gets 17/22
/// rows 48 tall in 18 px cards, as iOS draws them.
class SettingsMetrics {
  const SettingsMetrics._();

  static bool get _touch => !AppPlatform.hasPointer;

  /// A row's side padding, and where a group's heading and footer start their
  /// words, so the three line up.
  static double get inset => _touch ? 16 : 12;

  /// A single line. A row with a second line is [describedRowHeight].
  static double get minRowHeight =>
      AppPlatform.isAndroid ? 58 : (_touch ? 48 : 38);
  static double get describedRowHeight =>
      AppPlatform.isAndroid ? 70 : (_touch ? 62 : 52);

  /// Between a row's words and its control.
  static double get gap => _touch ? 12 : 16;

  static double get titleSize => _touch
      ? 17
      : AppPlatform.isWindows
      ? 14
      : 13;
  static double get titleLine => _touch ? 22 : 18;
  static double get subtitleSize => _touch ? 14 : 12;
  static double get subtitleLine => _touch ? 19 : 16;
  static double get headingSize => _touch ? 13 : 12;
  static double get headingLine => _touch ? 18 : 16;
  static double get noteSize => _touch ? 13 : 12;
  static double get noteLine => _touch ? 18 : 16;
  static double get cardRadius => _touch ? AppRadii.phoneList : AppRadii.group;

  /// Between a heading and its card, and a card and its footer.
  static const double headingGap = 7;

  /// Above a notice box under a group, whether its card or its footer is
  /// above it: more than [headingGap], so the box doesn't touch the footer,
  /// and less than [groupGap], so it still reads as that group's.
  static double get noticeGap => _touch ? 16 : 12;

  /// Between one group and the next.
  static double get groupGap => _touch ? 26 : 22;

  /// The height of a control at the end of a row: a button, a pop-up.
  static double get controlHeight => _touch ? 32 : 24;
  static double get buttonLabelSize => _touch ? 15 : 13;
  static double get chevronSize => _touch ? 18 : 13;
}

/// The heading over a group, a short noun naming what the rows are about,
/// with [action] at its end where the group has one: New tag, Clear.
class SettingsLabel extends StatelessWidget {
  const SettingsLabel(this.text, {super.key, this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final action = this.action;
    final heading = Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: chromeStyle(
        size: SettingsMetrics.headingSize,
        line: SettingsMetrics.headingLine,
        weight: AppWeight.regular,
        color: palette.textTertiary,
      ),
    );
    return Padding(
      padding: EdgeInsets.only(
        left: SettingsMetrics.inset,
        right: action == null ? SettingsMetrics.inset : 0,
        bottom: SettingsMetrics.headingGap,
      ),
      child: action == null
          ? heading
          : Row(
              children: [
                Expanded(child: heading),
                const SizedBox(width: 8),
                action,
              ],
            ),
    );
  }
}

/// A heading's action as orange words: Share with someone…, Clear.
class SettingsLabelAction extends StatelessWidget {
  const SettingsLabelAction({
    super.key,
    required this.label,
    required this.onPressed,
  });

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      enabled: onPressed != null,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(AppRadii.small),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: SettingsMetrics.inset,
            vertical: 2,
          ),
          child: Text(
            label,
            style: chromeStyle(
              size: SettingsMetrics.headingSize,
              line: SettingsMetrics.headingLine,
              weight: AppWeight.regular,
              color: onPressed == null
                  ? palette.textTertiary
                  : palette.accentText,
            ),
          ),
        ),
      ),
    );
  }
}

/// A card of rows: the card fill, a hairline ring, radius 8 beside a pointer
/// and 18 on a phone. Hairlines between rows run inset from both edges.
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, required this.children});

  final List<Widget> children;

  /// Android draws each row as its own piece of the card, 2 apart, with the
  /// card's round corners only at its ends.
  Widget _android(BuildContext context) {
    final palette = context.palette;
    const outer = Radius.circular(20);
    const inner = Radius.circular(4);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < children.length; index++) ...[
          if (index > 0) const SizedBox(height: 2),
          Material(
            color: palette.cardBackground,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(
                top: index == 0 ? outer : inner,
                bottom: index == children.length - 1 ? outer : inner,
              ),
              side: palette.increasedContrast
                  ? BorderSide(color: palette.controlBorder)
                  : BorderSide.none,
            ),
            child: children[index],
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (AppPlatform.isAndroid) return _android(context);
    final palette = context.palette;
    final dark = palette.brightness == Brightness.dark;
    final radius = BorderRadius.circular(SettingsMetrics.cardRadius);
    final pointer = AppPlatform.hasPointer;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.cardBackground,
        borderRadius: radius,
        border: palette.increasedContrast
            ? Border.all(color: palette.controlBorder)
            : null,
        boxShadow: palette.increasedContrast
            ? null
            : [
                if (!dark)
                  const BoxShadow(
                    color: Color(0x0A000000),
                    offset: Offset(0, 1),
                    blurRadius: 2,
                  ),
                BoxShadow(
                  color: dark
                      ? const Color(0x12FFFFFF)
                      : const Color(0x12000000),
                  spreadRadius: 0.5,
                ),
              ],
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var index = 0; index < children.length; index++) ...[
              if (index > 0)
                Divider(
                  height: pointer ? 1 : 0.5,
                  thickness: pointer ? 1 : 0.5,
                  indent: SettingsMetrics.inset,
                  endIndent: pointer ? SettingsMetrics.inset : 0,
                  color: pointer ? palette.pageBorder : palette.separator,
                ),
              children[index],
            ],
          ],
        ),
      ),
    );
  }
}

/// The footer under a group: one sentence on what it is for, and, where the
/// detail lives on the web, a quiet link on its own line.
class SettingsNote extends StatelessWidget {
  const SettingsNote(
    this.text, {
    super.key,
    this.link,
    this.onLink,
    this.linkKey,
    this.color,
  });

  final String text;
  final String? link;
  final VoidCallback? onLink;
  final Key? linkKey;

  /// Red, for an error said where the footer goes.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final style = chromeStyle(
      size: SettingsMetrics.noteSize,
      line: SettingsMetrics.noteLine,
      weight: AppWeight.regular,
      color:
          color ??
          (AppPlatform.isWindows
              ? palette.textSecondary
              : palette.textTertiary),
    );
    final link = this.link;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        SettingsMetrics.inset,
        SettingsMetrics.headingGap,
        SettingsMetrics.inset,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (text.isNotEmpty) Text(text, style: style),
          if (link != null) ...[
            if (text.isNotEmpty) const SizedBox(height: 6),
            SettingsLink(
              key: linkKey,
              label: link,
              style: style,
              onTap: onLink,
            ),
          ],
        ],
      ),
    );
  }
}

/// A notice box under a group: what this device can't do with the
/// settings above it, and the link that fixes it. Every one in Settings sits
/// [SettingsMetrics.noticeGap] below what is over it.
class SettingsNotice extends StatelessWidget {
  const SettingsNotice(this.child, {super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(top: SettingsMetrics.noticeGap),
    child: child,
  );
}

/// A few words that open a page in the browser, grey at rest, with the arrow
/// that says they leave the app.
class SettingsLink extends StatelessWidget {
  const SettingsLink({
    super.key,
    required this.label,
    required this.style,
    required this.onTap,
  });

  final String label;
  final TextStyle style;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    link: true,
    child: MouseRegion(
      cursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: Text(label, style: style)),
            const SizedBox(width: 4),
            KapyIcon(
              KapyIcons.openExternalRounded,
              size: (style.fontSize ?? 12) + 1,
              color: style.color ?? context.palette.textTertiary,
            ),
          ],
        ),
      ),
    ),
  );
}

/// A row's words: what it is, and — rarely — a line saying more.
class SettingsRowCopy extends StatelessWidget {
  const SettingsRowCopy({
    super.key,
    required this.title,
    this.subtitle,
    this.titleColor,
    this.subtitleColor,
    this.titleWeight = AppWeight.regular,
    this.maxSubtitleLines = 2,
    this.attention = false,
  });

  final String title;
  final String? subtitle;

  /// Null gives the line saying more as many lines as it takes.
  final int? maxSubtitleLines;
  final Color? titleColor;
  final Color? subtitleColor;

  /// Regular for a setting; medium for a suggestion, which leads its card.
  final double titleWeight;

  /// Marks the row as the one that needs the person, as its section's dot
  /// in the list says.
  final bool attention;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final subtitle = this.subtitle;
    // Larger text needs more lines; "…" would cut what the row says.
    final whole = textEnlarged(context);
    final nameStyle = chromeStyle(
      size: SettingsMetrics.titleSize,
      line: SettingsMetrics.titleLine,
      weight: titleWeight,
      color: titleColor ?? palette.textPrimary,
    );
    final name = whole
        ? WholeWordText(title, style: nameStyle)
        : Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: nameStyle,
          );
    final subtitleStyle = chromeStyle(
      size: SettingsMetrics.subtitleSize,
      line: SettingsMetrics.subtitleLine,
      weight: AppWeight.regular,
      color: subtitleColor ?? palette.textTertiary,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (attention)
          Row(
            children: [
              Flexible(child: name),
              const SizedBox(width: 7),
              const SettingsAttentionDot(),
            ],
          )
        else
          name,
        if (subtitle != null) ...[
          const SizedBox(height: 1),
          if (whole)
            WholeWordText(subtitle, style: subtitleStyle)
          else
            Text(
              subtitle,
              maxLines: maxSubtitleLines,
              overflow: maxSubtitleLines == null ? null : TextOverflow.ellipsis,
              style: subtitleStyle,
            ),
        ],
      ],
    );
  }
}

/// The dot for something that needs the person: beside a section in the
/// list, and beside the row in it that needs them. It goes once that's done.
class SettingsAttentionDot extends StatelessWidget {
  const SettingsAttentionDot({super.key});

  @override
  Widget build(BuildContext context) => DecoratedBox(
    key: const ValueKey('settings-attention-dot'),
    decoration: BoxDecoration(
      color: context.palette.accent,
      shape: BoxShape.circle,
    ),
    child: const SizedBox.square(dimension: 6),
  );
}

/// The one row every other row is a kind of: its words, and whatever sits
/// at the end.
class SettingsRow extends StatelessWidget {
  const SettingsRow({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.leading,
    this.wide = false,
    this.below,
    this.onTap,
    this.destructive = false,
    this.attention = false,
    this.onReset,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  /// What goes before the words: a device's mark, a suggestion's tile.
  final Widget? leading;

  /// Whether [trailing] is too wide to sit beside the words in a narrow
  /// window, where it goes under them instead.
  final bool wide;

  /// Anything the row shows under its words: a download's progress.
  final Widget? below;

  /// Null leaves the row as a statement rather than a control.
  final VoidCallback? onTap;

  /// Red words, for an action that deletes or can't be undone. It asks first.
  final bool destructive;

  /// Whether this is the row its section's dot in the list points to.
  final bool attention;

  /// Puts the setting back to its default. Non-null only while it's off its
  /// default, so its button also says the setting was changed.
  final VoidCallback? onReset;

  /// A [wide] control goes under the words in a row narrower than 420, and
  /// every control does at the accessibility text sizes. Other rows measure
  /// nothing, so a dialog can still ask them their size.
  @override
  Widget build(BuildContext context) {
    if (accessibilityTextSize(context)) return _row(context, under: true);
    if (!wide) return _row(context, under: false);
    return LayoutBuilder(
      builder: (context, constraints) =>
          _row(context, under: constraints.maxWidth < 420),
    );
  }

  Widget _row(BuildContext context, {required bool under}) {
    final palette = context.palette;
    final danger = palette.dangerText;
    // Android writes what a row is set to under its name, with no chevron.
    final value = trailing;
    final valueBelow =
        AppPlatform.isAndroid &&
        this.subtitle == null &&
        value is SettingsValue &&
        value.label.isNotEmpty;
    final subtitle = valueBelow ? value.label : this.subtitle;
    final end = valueBelow ? null : trailing;
    final onReset = this.onReset;
    final control = onReset == null
        ? end
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SettingsResetButton(onPressed: onReset),
              if (end != null) ...[const SizedBox(width: 4), end],
            ],
          );
    final below = this.below;
    final leading = this.leading;
    final stacked = below != null || (under && control != null);
    final copy = SettingsRowCopy(
      title: title,
      subtitle: subtitle,
      titleColor: destructive ? danger : null,
      attention: attention,
    );
    final row = Container(
      constraints: BoxConstraints(
        minHeight: subtitle != null
            ? SettingsMetrics.describedRowHeight
            : SettingsMetrics.minRowHeight,
      ),
      padding: EdgeInsets.symmetric(
        horizontal: SettingsMetrics.inset,
        vertical: stacked || subtitle != null ? 8 : 0,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!under && control != null && textEnlarged(context))
            _BesideOrUnder(
              gap: SettingsMetrics.gap,
              children: [
                Row(
                  children: [
                    if (leading != null) ...[
                      leading,
                      const SizedBox(width: 12),
                    ],
                    Expanded(child: copy),
                  ],
                ),
                control,
              ],
            )
          else
            Row(
              children: [
                if (leading != null) ...[leading, const SizedBox(width: 12)],
                Expanded(child: copy),
                if (!under && control != null) ...[
                  SizedBox(width: SettingsMetrics.gap),
                  control,
                ],
              ],
            ),
          if (under && control != null) ...[
            const SizedBox(height: 10),
            Align(alignment: Alignment.centerRight, child: control),
          ],
          if (below != null) ...[const SizedBox(height: 10), below],
        ],
      ),
    );
    final onTap = this.onTap;
    if (onTap == null) return row;
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        hoverColor: destructive ? Colors.transparent : palette.hoverWash,
        child: row,
      ),
    );
  }
}

/// A row's words and its control, side by side while no word of the words
/// has to break for the control's sake, and the control under the words,
/// at the end, once one would.
class _BesideOrUnder extends MultiChildRenderObjectWidget {
  const _BesideOrUnder({required this.gap, required super.children});

  final double gap;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderBesideOrUnder(gap: gap, direction: Directionality.of(context));

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderBesideOrUnder renderObject,
  ) => renderObject
    ..gap = gap
    ..direction = Directionality.of(context);
}

class _BesideOrUnderData extends ContainerBoxParentData<RenderBox> {}

class _RenderBesideOrUnder extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _BesideOrUnderData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _BesideOrUnderData> {
  _RenderBesideOrUnder({required double gap, required TextDirection direction})
    : _gap = gap,
      _direction = direction;

  /// Between the words and the control beside them.
  double get gap => _gap;
  double _gap;
  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  TextDirection get direction => _direction;
  TextDirection _direction;
  set direction(TextDirection value) {
    if (value == _direction) return;
    _direction = value;
    markNeedsLayout();
  }

  /// Between the words and the control under them.
  static const _under = 10.0;

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _BesideOrUnderData) {
      child.parentData = _BesideOrUnderData();
    }
  }

  RenderBox get _words => firstChild!;
  RenderBox get _control => lastChild!;

  /// The control's width at the end of a row, where nothing bounds it, as
  /// a [Row] gives it: laid out, since a control built with a
  /// [LayoutBuilder] can't be asked its intrinsic size.
  double _controlWidth({required bool dry}) => dry
      ? _control.getMaxIntrinsicWidth(double.infinity)
      : (_control..layout(const BoxConstraints(), parentUsesSize: true))
            .size
            .width;

  bool _beside(double width, {required bool dry}) =>
      _words.getMinIntrinsicWidth(double.infinity) +
          gap +
          _controlWidth(dry: dry) <=
      width;

  @override
  double computeMinIntrinsicWidth(double height) => math.max(
    _words.getMinIntrinsicWidth(height),
    _control.getMinIntrinsicWidth(height),
  );

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _words.getMaxIntrinsicWidth(height) +
      gap +
      _control.getMaxIntrinsicWidth(height);

  @override
  double computeMinIntrinsicHeight(double width) =>
      _layout(BoxConstraints(maxWidth: width), dry: true).height;

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  @override
  Size computeDryLayout(BoxConstraints constraints) =>
      _layout(constraints, dry: true);

  @override
  void performLayout() => size = _layout(constraints, dry: false);

  Size _layout(BoxConstraints constraints, {required bool dry}) {
    final width = constraints.maxWidth;
    Size measure(RenderBox child, BoxConstraints c) => dry
        ? child.getDryLayout(c)
        : (child..layout(c, parentUsesSize: true)).size;
    void place(RenderBox child, Offset at) {
      if (!dry) (child.parentData! as _BesideOrUnderData).offset = at;
    }

    final rtl = direction == TextDirection.rtl;
    if (_beside(width, dry: dry)) {
      final control = dry
          ? _control.getDryLayout(const BoxConstraints())
          : _control.size;
      final wordsWidth = math.max(0.0, width - gap - control.width);
      final words = measure(_words, BoxConstraints.tightFor(width: wordsWidth));
      final height = math.max(words.height, control.height);
      place(
        _words,
        Offset(rtl ? width - wordsWidth : 0, (height - words.height) / 2),
      );
      place(
        _control,
        Offset(rtl ? 0 : width - control.width, (height - control.height) / 2),
      );
      return constraints.constrain(Size(width, height));
    }
    final words = measure(_words, BoxConstraints.tightFor(width: width));
    final control = measure(_control, BoxConstraints(maxWidth: width));
    place(_words, Offset.zero);
    place(
      _control,
      Offset(rtl ? 0 : width - control.width, words.height + _under),
    );
    return constraints.constrain(
      Size(width, words.height + _under + control.height),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) =>
      defaultPaint(context, offset);

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);
}

/// A shortcut as quiet words at the end of its own row: ⌘S.
class SettingsKeys extends StatelessWidget {
  const SettingsKeys(this.keys, {super.key});

  final String keys;

  @override
  Widget build(BuildContext context) => Text(
    keys,
    maxLines: 1,
    style: TextRole.meta.style(context.palette, touch: false),
  );
}

/// A row that is a switch, and flips from anywhere on it. [keys] is the
/// shortcut that does the same, said quietly before the switch.
class SettingsToggleRow extends StatelessWidget {
  const SettingsToggleRow({
    super.key,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
    this.keys,
    this.trailing,
    this.leading,
    this.onReset,
  });

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? keys;

  /// What goes before the switch besides keys: a state such as "Found".
  final Widget? trailing;

  /// What goes before the words: an app's icon.
  final Widget? leading;

  /// Flips the switch back to its default; see [SettingsRow.onReset].
  final VoidCallback? onReset;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    final keys = this.keys;
    final extra = trailing;
    final row = SettingsRow(
      title: title,
      subtitle: subtitle,
      leading: leading,
      onReset: onReset,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (keys != null && keys.isNotEmpty) ...[
            SettingsKeys(keys),
            const SizedBox(width: 14),
          ],
          if (extra != null) ...[extra, const SizedBox(width: 14)],
          ExcludeSemantics(
            child: SettingsSwitch(value: value, enabled: onChanged != null),
          ),
        ],
      ),
    );
    return Semantics(
      toggled: value,
      button: true,
      enabled: onChanged != null,
      label: title,
      child: onChanged == null
          ? row
          : InkWell(
              onTap: () {
                onChanged(!value);
                Haptics.switched();
              },
              hoverColor: context.palette.hoverWash,
              child: row,
            ),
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
    this.padded = false,
  });

  final String label;
  final VoidCallback? onPressed;

  /// Orange, for the one action a row is there to offer: Get Pro, Update and
  /// restart, Accept.
  final bool prominent;

  /// Red words, for an action that can't be taken back.
  final bool destructive;

  /// Whether the button answers a finger across a whole touch target around
  /// it, in a row tall enough to hold one without growing.
  final bool padded;

  /// The fill and words of a button with nothing to do, whatever its kind:
  /// quieter than every live one, here and on a confirm's main button.
  static (Color, Color) disabledColors(CalcPalette palette) =>
      (palette.controlBackground.withValues(alpha: 0.55), palette.textTertiary);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final touch = !AppPlatform.hasPointer;
    final enabled = onPressed != null;
    final (background, foreground) = !enabled
        ? disabledColors(palette)
        : prominent
        ? (palette.accentFill, palette.onAccent)
        : (
            palette.controlBackground,
            destructive ? palette.dangerText : palette.textPrimary,
          );
    final android = AppPlatform.isAndroid;
    final labelStyle = chromeStyle(
      size: SettingsMetrics.buttonLabelSize,
      line: touch ? 20 : 16,
      weight: prominent || touch ? AppWeight.medium : AppWeight.regular,
      color: foreground,
    );
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: Size(0, android ? 40 : SettingsMetrics.controlHeight),
        padding: EdgeInsets.symmetric(
          horizontal: android ? 18 : (touch ? 14 : 10),
        ),
        tapTargetSize: padded
            ? MaterialTapTargetSize.padded
            : MaterialTapTargetSize.shrinkWrap,
        backgroundColor: background,
        foregroundColor: foreground,
        overlayColor: destructive ? Theme.of(context).colorScheme.error : null,
        disabledBackgroundColor: background,
        disabledForegroundColor: foreground,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(touch ? AppRadii.pill : 6),
        ),
      ),
      child: textEnlarged(context)
          ? WholeWordText(label, style: labelStyle)
          : Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: labelStyle,
            ),
    );
  }
}

/// A pop-up button: the current choice and the up-and-down mark that says a
/// list is behind it. On a Mac it fills only under the pointer; on Windows and
/// Linux it keeps its fill at rest, as their own pop-ups do.
class SettingsMenuButton extends StatefulWidget {
  const SettingsMenuButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.leading,
    this.hint,
    this.chevron = true,
  });

  final String label;
  final VoidCallback? onPressed;

  /// What goes before the label: a theme's mark.
  final Widget? leading;

  /// What the choice comes to, said quietly before it: "12,34,567".
  final String? hint;

  /// Whether a list is behind it. Off for an hour, which reads as a field.
  final bool chevron;

  @override
  State<SettingsMenuButton> createState() => _SettingsMenuButtonState();
}

class _SettingsMenuButtonState extends State<SettingsMenuButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final touch = !AppPlatform.hasPointer;
    final filled = _hovered || !AppPlatform.isMacOS || touch;
    final label = chromeStyle(
      size: SettingsMetrics.buttonLabelSize,
      line: SettingsMetrics.buttonLabelSize + 3,
      weight: AppWeight.regular,
      color: widget.onPressed == null
          ? palette.textTertiary
          : palette.textPrimary,
      tabular: !widget.chevron,
    );
    final hint = widget.hint;
    // Larger text: the choice wraps, and the button grows to hold it.
    final whole = textEnlarged(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 300),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: Material(
          color: filled ? palette.controlBackground : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          child: InkWell(
            onTap: widget.onPressed,
            borderRadius: BorderRadius.circular(6),
            hoverColor: Colors.transparent,
            child: Container(
              height: whole ? null : SettingsMetrics.controlHeight,
              constraints: whole
                  ? BoxConstraints(minHeight: SettingsMetrics.controlHeight)
                  : null,
              padding: EdgeInsets.only(left: 8, right: widget.chevron ? 4 : 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (hint != null)
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: Text(
                        hint,
                        maxLines: 1,
                        style: label.copyWith(
                          color: palette.textTertiary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  if (widget.leading case final leading?) ...[
                    leading,
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: whole
                        ? WholeWordText(widget.label, style: label)
                        : Text(
                            widget.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: label,
                          ),
                  ),
                  if (widget.chevron) ...[
                    const SizedBox(width: 4),
                    KapyIcon(
                      KapyIcons.unfoldRounded,
                      size: 13,
                      color: palette.textSecondary,
                    ),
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

/// What a row is set to, said quietly at its end, with the chevron that says
/// the row opens a page one level in.
class SettingsValue extends StatelessWidget {
  const SettingsValue(this.label, {super.key, this.chevron = true});

  final String label;
  final bool chevron;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final enlarged = textEnlarged(context);
    final words = Text(
      label,
      textAlign: TextAlign.end,
      maxLines: enlarged ? null : 1,
      overflow: enlarged ? null : TextOverflow.ellipsis,
      style: chromeStyle(
        size: SettingsMetrics.titleSize,
        line: SettingsMetrics.titleLine,
        weight: AppWeight.regular,
        color: palette.textTertiary,
        tabular: true,
      ),
    );
    final mark = KapyIcon(
      KapyIcons.chevronRightRounded,
      size: SettingsMetrics.chevronSize,
      color: palette.textTertiary,
    );
    // A row measures this with no width. Under the words, at the largest
    // text, it has the row's width: a 240-wide value plus the chevron is
    // wider than an old iPhone, so the words give way instead.
    return LayoutBuilder(
      builder: (context, constraints) {
        final bounded = constraints.maxWidth.isFinite;
        return Row(
          mainAxisSize: bounded ? MainAxisSize.max : MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (label.isNotEmpty)
              bounded
                  ? Flexible(child: words)
                  : ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 240),
                      child: words,
                    ),
            if (chevron) ...[
              if (label.isNotEmpty) const SizedBox(width: 10),
              mark,
            ],
          ],
        );
      },
    );
  }
}

/// Puts one setting back to its default.
class SettingsResetButton extends StatelessWidget {
  const SettingsResetButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    // A fingertip's whole target on a phone, around the same 14 px icon.
    final extent = AppPlatform.hasPointer
        ? 24.0
        : AppPlatform.isAndroid
        ? 48.0
        : 44.0;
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

/// A choice between a few options a word can name — Online or On this Mac —
/// set side by side in a sunken track, the chosen one raised.
class SettingsSegmented<T> extends StatelessWidget {
  const SettingsSegmented({
    super.key,
    required this.options,
    required this.selected,
    required this.labelFor,
    required this.keyFor,
    required this.onSelected,
    this.enabledFor,
    this.styleFor,
  });

  final List<T> options;
  final T selected;
  final String Function(T option) labelFor;

  /// Each option gets a key of its own, so a test can pick one by name.
  final Key Function(T option) keyFor;
  final ValueChanged<T> onSelected;

  /// Whether an option can be chosen. One that cannot is still shown, dimmed,
  /// so the choice reads the same everywhere.
  final bool Function(T option)? enabledFor;

  /// What an option's label is drawn in besides the usual: Text size's three
  /// "Aa", each at its own size.
  final TextStyle Function(T option)? styleFor;

  /// Android's segmented buttons: one outlined pill, a hairline between the
  /// options, and the chosen one tinted with a check before its name.
  Widget _android(BuildContext context) {
    final palette = context.palette;
    final grows = textEnlarged(context);
    final outline = palette.textTertiary.withValues(alpha: 0.7);
    final tint = Color.alphaBlend(
      palette.accent.withValues(alpha: 0.22),
      palette.cardBackground,
    );
    Widget segment(T option, BorderRadius radius) {
      final chosen = option == selected;
      final enabled = enabledFor?.call(option) ?? true;
      final base = chromeStyle(
        size: 14,
        line: 20,
        weight: AppWeight.medium,
        color: enabled
            ? palette.textPrimary
            : palette.textTertiary.withValues(alpha: 0.6),
      );
      final style = switch (styleFor) {
        final styleFor? => base.merge(styleFor(option)),
        null => base,
      };
      return Semantics(
        button: true,
        selected: chosen,
        enabled: enabled,
        inMutuallyExclusiveGroup: true,
        child: Material(
          color: chosen ? tint : Colors.transparent,
          borderRadius: radius,
          child: InkWell(
            key: keyFor(option),
            onTap: enabled && !chosen ? () => onSelected(option) : null,
            borderRadius: radius,
            child: Container(
              height: grows ? null : 40,
              constraints: grows ? const BoxConstraints(minHeight: 40) : null,
              alignment: Alignment.center,
              padding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: grows ? 4 : 0,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (chosen) ...[
                    KapyIcon(
                      KapyIcons.checkRounded,
                      size: 16,
                      color: palette.textPrimary,
                    ),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: grows
                        ? WholeWordText(
                            labelFor(option),
                            style: style,
                            textAlign: TextAlign.center,
                          )
                        : Text(
                            labelFor(option),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: style,
                          ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final fill = constraints.hasBoundedWidth;
        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: outline),
          ),
          child: Row(
            mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
            children: [
              for (var index = 0; index < options.length; index++) ...[
                if (index > 0)
                  SizedBox(
                    height: 40,
                    child: VerticalDivider(width: 1, color: outline),
                  ),
                if (fill)
                  Expanded(
                    child: segment(options[index], _segmentRadius(index)),
                  )
                else
                  segment(options[index], _segmentRadius(index)),
              ],
            ],
          ),
        );
      },
    );
  }

  BorderRadius _segmentRadius(int index) => BorderRadius.horizontal(
    left: Radius.circular(index == 0 ? 19 : 0),
    right: Radius.circular(index == options.length - 1 ? 19 : 0),
  );

  @override
  Widget build(BuildContext context) {
    if (AppPlatform.isAndroid) return _android(context);
    final palette = context.palette;
    final pointer = AppPlatform.hasPointer;
    // Larger text: each choice as tall as its words, which wrap.
    final grows = textEnlarged(context);
    final light = palette.brightness == Brightness.light;
    final raised = light
        ? palette.cardBackground
        : Color.alphaBlend(
            palette.textPrimary.withValues(alpha: 0.09),
            palette.controlBackground,
          );
    Widget segment(T option) {
      final chosen = option == selected;
      final enabled = enabledFor?.call(option) ?? true;
      final base = TextRole.secondary.inColor(
        chosen
            ? palette.textPrimary
            : enabled
            ? palette.textSecondary
            : palette.textTertiary.withValues(alpha: 0.6),
        weight: chosen ? AppWeight.medium : AppWeight.regular,
      );
      final style = switch (styleFor) {
        final styleFor? => base.merge(styleFor(option)),
        null => base,
      };
      return Semantics(
        button: true,
        selected: chosen,
        enabled: enabled,
        inMutuallyExclusiveGroup: true,
        child: InkWell(
          key: keyFor(option),
          onTap: enabled && !chosen ? () => onSelected(option) : null,
          borderRadius: BorderRadius.circular(pointer ? 5 : 7),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            height: grows ? null : (pointer ? 20 : 28),
            constraints: grows
                ? BoxConstraints(minHeight: pointer ? 20 : 28)
                : null,
            alignment: Alignment.center,
            padding: EdgeInsets.symmetric(
              horizontal: 10,
              vertical: grows ? 3 : 0,
            ),
            decoration: BoxDecoration(
              color: chosen ? raised : null,
              borderRadius: BorderRadius.circular(pointer ? 5 : 7),
              border: chosen && palette.increasedContrast
                  ? Border.all(color: palette.selectedBorder)
                  : null,
              boxShadow: chosen && light
                  ? const [
                      BoxShadow(
                        color: Color(0x1A000000),
                        offset: Offset(0, 1),
                        blurRadius: 2,
                      ),
                      BoxShadow(color: Color(0x0F000000), spreadRadius: 0.5),
                    ]
                  : null,
            ),
            child: grows
                ? WholeWordText(
                    labelFor(option),
                    style: style,
                    textAlign: TextAlign.center,
                  )
                : Text(
                    labelFor(option),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: palette.controlBackground,
        borderRadius: BorderRadius.circular(pointer ? 7 : 9),
        border: palette.increasedContrast
            ? Border.all(color: palette.controlBorder)
            : null,
      ),
      // A touch control fills the width it is given, and at the end of a
      // row, where nothing bounds it, takes the width of its words.
      child: InkLayer(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final fill = !pointer && constraints.hasBoundedWidth;
            final row = Row(
              mainAxisSize: fill ? MainAxisSize.max : MainAxisSize.min,
              crossAxisAlignment: grows
                  ? CrossAxisAlignment.stretch
                  : CrossAxisAlignment.center,
              children: [
                for (final option in options) ...[
                  if (option != options.first) const SizedBox(width: 2),
                  if (fill)
                    Expanded(child: segment(option))
                  else
                    Flexible(child: segment(option)),
                ],
              ],
            );
            return grows ? IntrinsicHeight(child: row) : row;
          },
        ),
      ),
    );
  }
}

/// A value stepped down or up a notch at a time: − 100% +.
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
    final pointer = AppPlatform.hasPointer;
    final height = SettingsMetrics.controlHeight;
    Widget step(
      KapyIconData glyph,
      String tooltip,
      Key key,
      VoidCallback? onTap,
    ) => Tooltip(
      message: tooltip,
      child: InkWell(
        key: key,
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: SizedBox(
          width: pointer ? 26 : 46,
          height: height,
          child: Center(
            child: KapyIcon(
              glyph,
              size: pointer ? 13 : 16,
              color: onTap == null
                  ? palette.textTertiary.withValues(alpha: 0.5)
                  : palette.textSecondary,
            ),
          ),
        ),
      ),
    );
    final text = Text(
      label,
      textAlign: TextAlign.center,
      maxLines: 1,
      style: chromeStyle(
        size: pointer ? TextRole.meta.size : SettingsMetrics.titleSize,
        line: pointer ? TextRole.meta.line : SettingsMetrics.titleLine,
        weight: AppWeight.regular,
        color: pointer ? palette.textPrimary : palette.textTertiary,
        tabular: true,
      ),
    );
    final minus = step(
      KapyIcons.removeRounded,
      'Smaller',
      const ValueKey('stepper-down'),
      onDecrease,
    );
    final plus = step(
      KapyIcons.addRounded,
      'Larger',
      const ValueKey('stepper-up'),
      onIncrease,
    );
    if (!pointer) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          text,
          const SizedBox(width: 10),
          Material(
            color: palette.controlBackground,
            borderRadius: BorderRadius.circular(AppRadii.pill),
            clipBehavior: Clip.antiAlias,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                minus,
                Container(width: 1, height: 16, color: palette.separator),
                plus,
              ],
            ),
          ),
        ],
      );
    }
    return Material(
      color: palette.controlBackground,
      borderRadius: BorderRadius.circular(6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          minus,
          SizedBox(width: 42, child: text),
          plus,
        ],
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

/// The switch at the end of a toggle row: a capsule 32 × 18 with a round
/// white knob, orange when on and the fill with a quiet ring when off. The
/// row around it is the control; this shows which way it is set, and rings
/// itself in the focus colour, outside a gap, when it is focused.
class SettingsSwitch extends StatelessWidget {
  const SettingsSwitch({super.key, required this.value, this.enabled = true});

  final bool value;
  final bool enabled;

  static double get width =>
      AppPlatform.isAndroid ? 52 : (AppPlatform.hasPointer ? 32 : 51);
  static double get height =>
      AppPlatform.isAndroid ? 32 : (AppPlatform.hasPointer ? 18 : 31);

  /// Android's own: an outlined track with a small grey thumb when off, and a
  /// filled one whose larger thumb carries a check when on.
  Widget _android(BuildContext context) {
    final palette = context.palette;
    final outline = palette.textTertiary;
    return Semantics(
      toggled: value,
      enabled: enabled,
      child: Opacity(
        opacity: enabled ? 1 : 0.45,
        child: AnimatedContainer(
          key: const ValueKey('compact-switch-indicator'),
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          width: width,
          height: height,
          decoration: BoxDecoration(
            color: value ? palette.accentFill : palette.controlBackground,
            borderRadius: BorderRadius.circular(height / 2),
            border: Border.all(
              color: value ? palette.accentFill : outline,
              width: 2,
            ),
          ),
          child: AnimatedAlign(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOutCubic,
              margin: EdgeInsets.symmetric(horizontal: value ? 2 : 6),
              width: value ? 24 : 16,
              height: value ? 24 : 16,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: value ? palette.onAccent : outline,
                shape: BoxShape.circle,
              ),
              child: value
                  ? KapyIcon(
                      KapyIcons.checkRounded,
                      size: 16,
                      color: palette.accentFill,
                    )
                  : null,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (AppPlatform.isAndroid) return _android(context);
    final palette = context.palette;
    final dark = palette.brightness == Brightness.dark;
    final width = SettingsSwitch.width;
    final height = SettingsSwitch.height;
    final knob = height - 4;
    final ring = Color.alphaBlend(
      palette.textTertiary.withValues(alpha: dark ? 0.7 : 0.75),
      palette.controlBackground,
    );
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
              builder: (context, _) => Opacity(
                opacity: enabled ? 1 : 0.45,
                child: AnimatedContainer(
                  key: const ValueKey('compact-switch-indicator'),
                  duration: const Duration(milliseconds: 140),
                  curve: Curves.easeOutCubic,
                  width: width,
                  height: height,
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: value
                        ? palette.accentFill
                        : palette.controlBackground,
                    borderRadius: BorderRadius.circular(height / 2),
                    border: value
                        ? null
                        : Border.all(
                            color: ring,
                            strokeAlign: BorderSide.strokeAlignInside,
                          ),
                    boxShadow: node.hasFocus
                        ? [
                            BoxShadow(
                              color: palette.cardBackground,
                              spreadRadius: 2,
                            ),
                            BoxShadow(color: palette.accent, spreadRadius: 4),
                          ]
                        : null,
                  ),
                  child: AnimatedAlign(
                    duration: const Duration(milliseconds: 140),
                    curve: Curves.easeOutCubic,
                    alignment: value
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: Container(
                      width: value ? knob : knob - 2,
                      height: value ? knob : knob - 2,
                      decoration: BoxDecoration(
                        color: palette.switchThumb,
                        shape: BoxShape.circle,
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x4D000000),
                            offset: Offset(0, 1),
                            blurRadius: 2,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Asks before an action that deletes or can't be undone. Beside a pointer
/// it drops from the top of Settings as a sheet; on a phone the same words
/// open as an alert. The body says what goes and what stays, and the button
/// repeats the action's name. Esc or Cancel says no.
///
/// [field], when given, is what must be filled before the action can be
/// taken, such as the email Delete account asks for, or an option to the
/// action; [ready] says whether it has been. [bodyFollows], when given,
/// keeps the body in step with the field, starting from [body].
Future<bool> showSettingsConfirm(
  BuildContext context, {
  required String title,
  required String body,
  ValueListenable<String>? bodyFollows,
  required String action,
  String cancel = 'Cancel',
  bool destructive = true,
  Key? actionKey,
  Widget? field,
  ValueListenable<bool>? ready,
}) async {
  final sheet = _SettingsConfirm(
    title: title,
    body: body,
    bodyFollows: bodyFollows,
    action: action,
    cancel: cancel,
    destructive: destructive,
    actionKey: actionKey,
    field: field,
    ready: ready,
  );
  final result = AppPlatform.hasPointer
      ? await showGeneralDialog<bool>(
          context: context,
          barrierDismissible: true,
          barrierLabel: cancel,
          barrierColor: const Color(0x33000000),
          transitionDuration: const Duration(milliseconds: 160),
          pageBuilder: (context, _, _) => SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.only(top: 64),
                child: sheet,
              ),
            ),
          ),
          transitionBuilder: (context, animation, _, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
            );
            return FadeTransition(
              opacity: curved,
              child: SlideTransition(
                position: Tween(
                  begin: const Offset(0, -0.04),
                  end: Offset.zero,
                ).animate(curved),
                child: child,
              ),
            );
          },
        )
      : await showDialog<bool>(
          context: context,
          builder: (context) => AnimatedPadding(
            duration: const Duration(milliseconds: 100),
            curve: Curves.decelerate,
            padding: MediaQuery.viewInsetsOf(context),
            child: Center(child: SingleChildScrollView(child: sheet)),
          ),
        );
  return result ?? false;
}

class _SettingsConfirm extends StatelessWidget {
  const _SettingsConfirm({
    required this.title,
    required this.body,
    required this.bodyFollows,
    required this.action,
    required this.cancel,
    required this.destructive,
    required this.actionKey,
    required this.field,
    required this.ready,
  });

  final String title;
  final String body;
  final ValueListenable<String>? bodyFollows;
  final String action;
  final String cancel;
  final bool destructive;
  final Key? actionKey;
  final Widget? field;
  final ValueListenable<bool>? ready;

  static const _red = Color(0xFFC93B36);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final dark = palette.brightness == Brightness.dark;
    final touch = !AppPlatform.hasPointer;
    final fill = destructive ? _red : palette.accentFill;
    Widget button(String label, {required bool main, Key? key}) {
      final enabled = ready ?? const AlwaysStoppedAnimation<bool>(true);
      return ValueListenableBuilder<bool>(
        valueListenable: main ? enabled : const AlwaysStoppedAnimation(true),
        builder: (context, on, _) {
          final (background, foreground) = !on
              ? SettingsRowButton.disabledColors(palette)
              : main
              ? (fill, Colors.white)
              : (palette.controlBackground, palette.textPrimary);
          return TextButton(
            key: key,
            onPressed: on ? () => Navigator.of(context).pop(main) : null,
            style: TextButton.styleFrom(
              minimumSize: Size(0, touch ? 36 : 24),
              padding: EdgeInsets.symmetric(horizontal: touch ? 16 : 10),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              backgroundColor: background,
              disabledBackgroundColor: background,
              foregroundColor: foreground,
              disabledForegroundColor: foreground,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(touch ? AppRadii.pill : 6),
              ),
            ),
            child: Text(
              label,
              maxLines: 1,
              style: TextRole.control.inColor(
                foreground,
                weight: main ? AppWeight.medium : AppWeight.regular,
              ),
            ),
          );
        },
      );
    }

    final field = this.field;
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
      },
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          key: const ValueKey('settings-confirm'),
          width: touch ? 320 : 420,
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          decoration: BoxDecoration(
            color: touch ? palette.cardBackground : palette.sidebarBackground,
            borderRadius: BorderRadius.circular(touch ? 18 : AppRadii.surface),
            boxShadow: touch
                ? [
                    BoxShadow(
                      color: dark
                          ? const Color(0x8C000000)
                          : const Color(0x29000000),
                      offset: const Offset(0, 12),
                      blurRadius: 32,
                    ),
                    BoxShadow(
                      color: dark
                          ? const Color(0x1FFFFFFF)
                          : const Color(0x1F000000),
                      spreadRadius: 0.5,
                    ),
                  ]
                : palette.desk.floating,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: TextRole.title.style(palette)),
              const SizedBox(height: 12),
              ValueListenableBuilder<String>(
                valueListenable:
                    bodyFollows ?? AlwaysStoppedAnimation<String>(body),
                builder: (context, body, _) => Text(
                  body,
                  key: const ValueKey('settings-confirm-body'),
                  style: TextRole.body.inColor(palette.textSecondary),
                ),
              ),
              if (field != null) ...[const SizedBox(height: 12), field],
              const SizedBox(height: 18),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  button(
                    cancel,
                    main: false,
                    key: const ValueKey('settings-confirm-cancel'),
                  ),
                  button(
                    action,
                    main: true,
                    key: actionKey ?? const ValueKey('settings-confirm-action'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
