import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import '../../core/theme.dart';

/// Lets files be dropped straight onto the page: pictures and videos as
/// media, anything else as an attached file.
///
/// Only built where there is a pointer to drop with. On a phone this is the
/// identity widget, which keeps the plugin's channel out of the mobile app
/// entirely rather than registering a listener that can never fire.
///
/// The overlay it shows while a drag is over the page is deliberately not a
/// full-bleed curtain: the writing stays legible underneath, so you can see
/// where the picture is about to land.
class ImageDropTarget extends StatefulWidget {
  const ImageDropTarget({
    super.key,
    required this.child,
    required this.onFiles,
    this.enabled = true,
  });

  final Widget child;
  final ValueChanged<List<XFile>> onFiles;
  final bool enabled;

  static final Set<_ImageDropTargetState> _shown = {};

  /// Whether a note's page takes a drop at [global], which then attaches to
  /// the note rather than doing anything else. A page under a dialog or
  /// sheet takes nothing.
  static bool covers(Offset global) {
    for (final state in _shown) {
      if (!state.widget.enabled || !state._onTop) continue;
      final box = state.context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) continue;
      if (box.paintBounds.contains(box.globalToLocal(global))) return true;
    }
    return false;
  }

  @override
  State<ImageDropTarget> createState() => _ImageDropTargetState();
}

class _ImageDropTargetState extends State<ImageDropTarget> {
  bool _hovering = false;

  bool get _onTop => mounted && (ModalRoute.isCurrentOf(context) ?? true);

  @override
  void initState() {
    super.initState();
    ImageDropTarget._shown.add(this);
  }

  @override
  void dispose() {
    ImageDropTarget._shown.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || !AppPlatform.isDesktop) return widget.child;

    return DropTarget(
      onDragEntered: (_) => setState(() => _hovering = _onTop),
      onDragExited: (_) => setState(() => _hovering = false),
      onDragDone: (details) {
        setState(() => _hovering = false);
        if (!_onTop) return;
        // Everything is passed on, folders included: pictures and videos
        // become media, anything else is attached as a file, and a folder is
        // refused by name with a hint to zip it rather than vanishing.
        final files = <XFile>[...details.files];
        if (files.isNotEmpty) widget.onFiles(files);
      },
      child: Stack(
        children: [
          widget.child,
          if (_hovering)
            Positioned.fill(
              child: IgnorePointer(child: _DropHint(palette: context.palette)),
            ),
        ],
      ),
    );
  }
}

class _DropHint extends StatelessWidget {
  const _DropHint({required this.palette});

  final CalcPalette palette;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Container(
      margin: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(AppRadii.surface),
        border: Border.all(color: context.palette.selectedBorder, width: 1.5),
      ),
      child: Center(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: palette.surfaceBackground,
            borderRadius: BorderRadius.circular(AppRadii.control),
            border: Border.all(color: palette.separator),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                KapyIcon(KapyIcons.attachFileRounded, size: 18, color: accent),
                const SizedBox(width: 8),
                Text(
                  'Drop files to add to this note',
                  style: TextStyle(
                    fontSize: AppTypeScale.control,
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
    );
  }
}
