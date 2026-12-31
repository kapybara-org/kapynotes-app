import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// One control of what goes on at the top of the page, a meeting being
/// recorded or a call with Kapy: a mark and a word or a time.
class PageRowChip extends StatelessWidget {
  const PageRowChip({
    super.key,
    required this.phone,
    required this.label,
    required this.semantics,
    required this.lead,
    required this.onTap,
    this.color,
    this.fill,
    this.toggled,
    this.tooltip,
    this.tabular = false,
  });

  final bool phone;
  final String label;
  final String semantics;
  final Widget lead;

  /// Null while it can't be used.
  final VoidCallback? onTap;
  final Color? color;

  /// The chip's own colour, as End's red.
  final Color? fill;

  /// For a screen reader: on or off, as Mute.
  final bool? toggled;
  final String? tooltip;
  final bool tabular;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final chip = Semantics(
      button: true,
      enabled: onTap != null,
      toggled: toggled,
      onTap: onTap,
      label: semantics,
      excludeSemantics: true,
      child: Material(
        color: fill ?? palette.controlBackground,
        borderRadius: BorderRadius.circular(AppRadii.small),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            constraints: BoxConstraints(minHeight: phone ? 30 : 24),
            padding: EdgeInsets.symmetric(horizontal: phone ? 10 : 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: phone ? 7 : 6,
              children: [
                lead,
                Flexible(
                  child: Text(
                    label,
                    style: chromeStyle(
                      size: phone ? 13 : 12,
                      line: 16,
                      weight: AppWeight.medium,
                      color: color ?? palette.textPrimary,
                      tabular: tabular,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final tooltip = this.tooltip;
    return tooltip == null ? chip : Tooltip(message: tooltip, child: chip);
  }
}

/// The dot that leads a recording's time.
class PageRowDot extends StatelessWidget {
  const PageRowDot(this.color, {super.key});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 7,
    height: 7,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}
