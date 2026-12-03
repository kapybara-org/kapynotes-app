import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../import/import_model.dart';
import '../../import/import_session.dart';
import '../editor/image_drop_target.dart';

/// Takes an export dropped anywhere on the window but an open note's page,
/// which keeps attaching files as it always has, and hands it to Import.
/// Files no importer recognises are left alone.
class ImportDropTarget extends StatefulWidget {
  const ImportDropTarget({
    super.key,
    required this.child,
    required this.onFiles,
  });

  final Widget child;
  final ValueChanged<List<ImportInput>> onFiles;

  /// Whether Import reads any of [inputs].
  static bool takes(List<ImportInput> inputs) {
    final sources = importFileSources();
    return inputs.any((input) => sources.any((s) => s.claims(input)));
  }

  @override
  State<ImportDropTarget> createState() => _ImportDropTargetState();
}

class _ImportDropTargetState extends State<ImportDropTarget> {
  bool _hovering = false;

  void _hover(Offset global) {
    final hovering = !ImageDropTarget.covers(global);
    if (hovering != _hovering) setState(() => _hovering = hovering);
  }

  @override
  Widget build(BuildContext context) {
    if (!AppPlatform.isDesktop) return widget.child;
    return DropTarget(
      onDragEntered: (details) => _hover(details.globalPosition),
      onDragUpdated: (details) => _hover(details.globalPosition),
      onDragExited: (_) => setState(() => _hovering = false),
      onDragDone: (details) {
        setState(() => _hovering = false);
        if (ImageDropTarget.covers(details.globalPosition)) return;
        final inputs = [
          for (final file in details.files) ImportInput(file.path),
        ];
        if (inputs.isNotEmpty && ImportDropTarget.takes(inputs)) {
          widget.onFiles(inputs);
        }
      },
      child: Stack(
        children: [
          widget.child,
          if (_hovering)
            const Positioned.fill(child: IgnorePointer(child: _DropHint())),
        ],
      ),
    );
  }
}

class _DropHint extends StatelessWidget {
  const _DropHint();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      margin: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppRadii.surface),
        border: Border.all(color: palette.selectedBorder, width: 1.5),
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
            child: Text(
              'Drop to import',
              style: chromeStyle(
                size: 13,
                line: 16,
                weight: AppWeight.regular,
                color: palette.textPrimary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
