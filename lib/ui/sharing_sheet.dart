import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import '../core/toast.dart';
import 'safety_dialogs.dart';
import 'touch_sheet.dart';
import 'tonal_button.dart';

/// Opens [build] as a sheet on a touch screen, and as a centred dialog on a
/// Mac or a PC. Every sharing surface opens through here, so a phone gets one
/// kind of sheet for all of them.
Future<T?> showSharingSheet<T>(
  BuildContext context,
  Widget Function(bool asSheet) build,
) => showSheetOrDialog<T>(context, builder: build);

/// A phone sheet's surface: rounded top corners, a hairline along the top,
/// the grabber, and room at the foot for a notice and the home indicator.
/// It sizes to [child] and rides up over the keyboard. In a card it is only
/// the surface and the room at the foot, as the card has its own corners.
class SharingSheetFrame extends StatelessWidget {
  const SharingSheetFrame({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final media = MediaQuery.of(context);
    final card = inTouchCard(context);
    return SheetOverKeyboard(
      color: palette.cardBackground,
      child: Container(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.92),
        decoration: BoxDecoration(
          color: palette.cardBackground,
          borderRadius: card
              ? null
              : const BorderRadius.vertical(
                  top: Radius.circular(AppRadii.surface),
                ),
          border: card
              ? null
              : Border(
                  top: BorderSide(
                    color: palette.textPrimary.withValues(alpha: 0.08),
                    width: AppHairline.of(context),
                  ),
                ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!card)
              Padding(
                padding: const EdgeInsets.only(top: 6, bottom: 3),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: palette.textPrimary.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(3),
                  ),
                  child: const SizedBox(width: 36, height: 5),
                ),
              ),
            Flexible(child: child),
            const ToastClearance.room(),
            SizedBox(
              height: media.viewInsets.bottom > 0
                  ? 8
                  : media.padding.bottom.clamp(8, 34),
            ),
          ],
        ),
      ),
    );
  }
}

/// Runs the Undo on a sharing toast. It can be tapped after the sheet or page
/// that offered it has closed, so it reports on [overlay], held from when the
/// toast was shown, and never on that surface: [undo] answers with what to say
/// once it has worked.
Future<void> undoSharing(
  OverlayState overlay,
  Future<String> Function() undo,
) async {
  try {
    Toast.showOn(overlay, await undo());
  } catch (error) {
    Toast.showOn(overlay, describeSharingError(error), isError: true);
  }
}

/// Asks before a sharing change: a sheet on a phone, the centred alert on a
/// Mac or a PC. With [option], a box ticked to start with, whose answer comes
/// back. Null means the person said no; without [option], yes is true.
/// [details] go under [body], scrolling when they are long, and [body] is
/// then their quiet caption. [main]: the action is the screen's one main
/// action, filled on a phone as it is on a Mac or a PC.
Future<bool?> askFirst(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
  String? option,
  Widget? details,
  bool main = false,
  String cancel = 'Cancel',
}) {
  final ask = _AskFirst(
    title: title,
    body: body,
    action: action,
    option: option,
    details: details,
    main: main,
    cancel: cancel,
  );
  return showSheetOrDialog<bool>(
    context,
    builder: (asSheet) => asSheet ? SharingSheetFrame(child: ask) : ask,
  );
}

class _AskFirst extends StatefulWidget {
  const _AskFirst({
    required this.title,
    required this.body,
    required this.action,
    required this.option,
    required this.details,
    required this.main,
    required this.cancel,
  });

  final String title;
  final String body;
  final String action;
  final String? option;
  final Widget? details;
  final bool main;

  /// What saying no is called: Cancel, or what it keeps.
  final String cancel;

  @override
  State<_AskFirst> createState() => _AskFirstState();
}

class _AskFirstState extends State<_AskFirst> {
  bool _option = true;

  void _answer() => Navigator.of(context).pop(_option);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final option = widget.option;
    final details = widget.details;
    if (!AppPlatform.isMobile) {
      final style = chromeStyle(
        size: AppTypeScale.control,
        line: AppTypeScale.control * 1.4,
        weight: AppWeight.regular,
        color: palette.textPrimary,
      );
      return AlertDialog(
        key: const ValueKey('sharing-ask'),
        title: Text(widget.title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.body,
                style: details == null
                    ? style
                    : style.copyWith(color: palette.textSecondary),
              ),
              if (details != null) ...[
                const SizedBox(height: 10),
                Flexible(child: SingleChildScrollView(child: details)),
              ],
              if (option != null) ...[
                const SizedBox(height: 10),
                _OptionRow(
                  label: option,
                  value: _option,
                  style: style,
                  onChanged: (value) => setState(() => _option = value),
                ),
              ],
            ],
          ),
        ),
        actions: [
          QuietTextButton(
            key: const ValueKey('sharing-ask-cancel'),
            onPressed: () => Navigator.of(context).pop(),
            child: Text(widget.cancel),
          ),
          FilledButton(
            key: const ValueKey('sharing-ask-ok'),
            onPressed: _answer,
            child: Text(widget.action),
          ),
        ],
      );
    }

    final quiet = palette.textPrimary.withValues(alpha: 0.06);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.control),
    );
    final label = TextRole.control.style(palette, touch: true);
    return SingleChildScrollView(
      key: const ValueKey('sharing-ask'),
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.title,
            style: chromeStyle(
              size: 17,
              line: 22,
              weight: AppWeight.regular,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            widget.body,
            style: chromeStyle(
              size: 15,
              line: 22,
              weight: AppWeight.regular,
              color: palette.textSecondary,
            ),
          ),
          if (details != null) ...[const SizedBox(height: 10), details],
          if (option != null) ...[
            const SizedBox(height: 10),
            _OptionRow(
              label: option,
              value: _option,
              style: label,
              onChanged: (value) => setState(() => _option = value),
            ),
          ],
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextButton(
                  key: const ValueKey('sharing-ask-cancel'),
                  onPressed: () => Navigator.of(context).pop(),
                  style: TextButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                    backgroundColor: quiet,
                    foregroundColor: palette.textPrimary,
                    textStyle: TextRole.control.style(palette, touch: true),
                    shape: shape,
                  ),
                  child: Text(widget.cancel),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: widget.main
                    ? FilledButton(
                        key: const ValueKey('sharing-ask-ok'),
                        onPressed: _answer,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(44),
                          textStyle: TextRole.title.inColor(
                            palette.textPrimary,
                            touch: false,
                          ),
                          shape: shape,
                        ),
                        child: Text(widget.action),
                      )
                    : TextButton(
                        key: const ValueKey('sharing-ask-ok'),
                        onPressed: _answer,
                        style: TextButton.styleFrom(
                          minimumSize: const Size.fromHeight(44),
                          backgroundColor: palette.tonalBackground,
                          foregroundColor: palette.tonalForeground,
                          textStyle: TextRole.title.inColor(
                            palette.tonalForeground,
                            touch: false,
                          ),
                          shape: shape,
                        ),
                        child: Text(widget.action),
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The ask's one tick box, the whole row a target.
class _OptionRow extends StatelessWidget {
  const _OptionRow({
    required this.label,
    required this.value,
    required this.style,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final TextStyle style;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => InkWell(
    key: const ValueKey('sharing-ask-option'),
    borderRadius: BorderRadius.circular(AppRadii.control),
    onTap: () => onChanged(!value),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 44),
      child: Row(
        children: [
          SizedBox.square(
            dimension: 20,
            child: Checkbox(
              value: value,
              onChanged: (value) => onChanged(value ?? false),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(5),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(label, style: style)),
        ],
      ),
    ),
  );
}
