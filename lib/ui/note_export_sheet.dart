import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import '../core/toast.dart';
import '../export/note_export.dart';
import 'sharing_sheet.dart';

/// What was picked in the export chooser: a format, and on a phone whether
/// to send the file to another app rather than save it.
class NoteExportChoice {
  const NoteExportChoice(this.format, {this.share = false});

  final NoteExportFormat format;
  final bool share;
}

/// Asks which format to export a note in. A Mac or a PC lists the four, and
/// a click goes on to the Save window. A phone's sheet picks one of the four
/// and then saves it or shares it. Null when it's closed.
Future<NoteExportChoice?> showNoteExportChooser(BuildContext context) =>
    showSharingSheet<NoteExportChoice>(
      context,
      (asSheet) => asSheet
          ? const SharingSheetFrame(child: _PhoneChooser())
          : Dialog(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 300),
                child: const _DesktopChooser(),
              ),
            ),
    );

/// Exports [request] as [choice] says, and says how it went: nothing for a
/// cancel or a share, one short line once a file is saved, and one plain
/// sentence when it couldn't be.
Future<void> runNoteExport(
  BuildContext context,
  NoteExportChoice choice,
  NoteExportRequest request, {
  NoteExporter? exporter,
}) async {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  final using = exporter ?? NoteExporter();
  ToastProgress? progress;
  void building() {
    if (context.mounted) progress = Toast.showProgress(context, 'Exporting…');
  }

  final result = AppPlatform.isDesktop
      ? await using.saveToChosenPlace(
          choice.format,
          request,
          onBuilding: building,
        )
      : await using.handOver(
          choice.format,
          request,
          share: choice.share,
          onBuilding: building,
          onBuilt: () => progress?.dismiss(),
        );
  final shown = progress;
  switch (result.outcome) {
    case NoteExportOutcome.cancelled || NoteExportOutcome.shared:
      shown?.dismiss();
    case NoteExportOutcome.failed:
      const message = "This note couldn't be exported.";
      if (shown != null && AppPlatform.isDesktop) {
        shown.error(message);
      } else {
        Toast.showOn(overlay, message, isError: true);
      }
    case NoteExportOutcome.saved:
      final message = result.keptAs == null
          ? 'Note exported'
          : 'Exported to ${result.keptAs}';
      if (shown != null && AppPlatform.isDesktop) {
        shown.success(message);
      } else {
        Toast.showOn(overlay, message, icon: KapyIcons.checkRounded);
      }
  }
}

TextStyle _titleStyle(CalcPalette palette) => TextStyle(
  fontSize: 17,
  height: 22 / 17,
  fontWeight: AppWeight.font(AppWeight.semibold),
  fontVariations: AppWeight.wght(AppWeight.semibold),
  color: palette.textPrimary,
);

class _DesktopChooser extends StatelessWidget {
  const _DesktopChooser();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      key: const ValueKey('note-export-chooser'),
      padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Text('Export note', style: _titleStyle(palette)),
          ),
          for (final (index, format) in NoteExportFormat.values.indexed)
            _FormatRow(
              format: format,
              autofocus: index == 0,
              onTap: () => Navigator.of(context).pop(NoteExportChoice(format)),
            ),
        ],
      ),
    );
  }
}

class _PhoneChooser extends StatefulWidget {
  const _PhoneChooser();

  @override
  State<_PhoneChooser> createState() => _PhoneChooserState();
}

class _PhoneChooserState extends State<_PhoneChooser> {
  var _format = NoteExportFormat.pdf;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.control),
    );
    TextStyle label(Color color) => chromeStyle(
      size: 15,
      line: 20,
      weight: AppWeight.regular,
      color: color,
    );
    void pick({required bool share}) =>
        Navigator.of(context).pop(NoteExportChoice(_format, share: share));
    return SingleChildScrollView(
      key: const ValueKey('note-export-chooser'),
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Export note', style: _titleStyle(palette)),
          const SizedBox(height: 8),
          for (final format in NoteExportFormat.values)
            _FormatRow(
              format: format,
              selected: format == _format,
              onTap: () => setState(() => _format = format),
            ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: TextButton(
                  key: const ValueKey('note-export-save'),
                  onPressed: () => pick(share: false),
                  style: TextButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                    foregroundColor: palette.textPrimary,
                    textStyle: label(palette.textPrimary),
                    shape: shape.copyWith(
                      side: BorderSide(
                        color: palette.separator,
                        width: AppHairline.of(context),
                      ),
                    ),
                  ),
                  child: Text(
                    AppPlatform.isIOS ? 'Save to Files' : 'Save to device',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextButton(
                  key: const ValueKey('note-export-share'),
                  onPressed: () => pick(share: true),
                  style: TextButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                    backgroundColor: palette.tonalBackground,
                    foregroundColor: palette.tonalForeground,
                    textStyle: label(palette.tonalForeground),
                    shape: shape,
                  ),
                  child: const Text('Share'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One format by name. On a phone it's a choice with a tick; on a Mac or a
/// PC it's the action itself.
class _FormatRow extends StatelessWidget {
  const _FormatRow({
    required this.format,
    required this.onTap,
    this.selected,
    this.autofocus = false,
  });

  final NoteExportFormat format;
  final VoidCallback onTap;
  final bool? selected;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final phone = selected != null;
    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        key: ValueKey('note-export-${format.name}'),
        autofocus: autofocus,
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.control),
        hoverColor: palette.hover,
        child: Container(
          constraints: BoxConstraints(minHeight: phone ? 44 : 34),
          padding: EdgeInsets.symmetric(horizontal: phone ? 0 : 12),
          alignment: Alignment.centerLeft,
          child: Row(
            children: [
              Expanded(
                child: Text(
                  format.label,
                  style: TextStyle(
                    fontSize: phone ? 15 : 13,
                    height: phone ? 20 / 15 : 18 / 13,
                    color: palette.textPrimary,
                  ),
                ),
              ),
              if (selected ?? false)
                KapyIcon(
                  KapyIcons.checkRounded,
                  size: 18,
                  color: palette.accentText,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
