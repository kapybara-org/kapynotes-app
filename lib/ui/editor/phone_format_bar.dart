import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../core/toast.dart';
import '../floating_glass.dart';
import '../sheet_grabber.dart';
import '../touch_sheet.dart';
import 'editor_context_menu.dart';
import '../tonal_button.dart';

/// One button on the [PhoneFormatBar].
///
/// A null [onPressed] dims the button, which still takes the tap and does
/// nothing: a thumb that lands on it must not fall through to the note.
class FormatBarAction {
  const FormatBarAction({
    required this.key,
    required this.label,
    this.icon,
    this.glyph,
    required this.onPressed,
    this.active = false,
    this.lead = false,
  }) : assert((icon == null) != (glyph == null));

  final String key;
  final String label;
  final KapyIconData? icon;

  /// A character drawn in place of an icon: the "/" that Commands is known by.
  final String? glyph;
  final VoidCallback? onPressed;

  /// The caret or selection is already in what this button makes.
  final bool active;

  /// The bar's first button, Ask Kapy, on a round warm tile with a rule
  /// after it.
  final bool lead;
}

/// The row above a phone's software keyboard while a note is being written:
/// one tap per markdown action, scrolling sideways, with the key that puts
/// the keyboard away fixed on the right.
///
/// Its buttons are plain gesture targets, so a tap never takes focus from the
/// note or ends its selection, and the bar is a [TapRegion] of [tapGroup] so
/// the note's own tap-outside handling treats it as part of the note.
class PhoneFormatBar extends StatefulWidget {
  const PhoneFormatBar({
    super.key,
    required this.actions,
    required this.tapGroup,
    required this.onDismissKeyboard,
  });

  final List<FormatBarAction> actions;
  final Object tapGroup;
  final VoidCallback onDismissKeyboard;

  static const double height = 44;
  static const double _fade = 12;
  static const double _divider = 5;
  static const double _target = 44;
  static const double _tile = 38;

  @override
  State<PhoneFormatBar> createState() => _PhoneFormatBarState();
}

class _PhoneFormatBarState extends State<PhoneFormatBar> {
  final _scroll = ScrollController();

  double get _leadWidth => widget.actions.firstOrNull?.lead == true
      ? PhoneFormatBar._target + PhoneFormatBar._divider
      : 0;

  double _buttonWidth(double viewport) {
    const target = PhoneFormatBar._target;
    final room = viewport - _leadWidth;
    final count = widget.actions.length - (_leadWidth > 0 ? 1 : 0);
    if (room >= count * target || room < target) return target;
    final visible = (room / target - 0.5).floor() + 0.5;
    return room / visible;
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Brings a button that has just lit up into view: Code, inside a code
  /// block, is past the end of a row that opens at Attach.
  @override
  void didUpdateWidget(PhoneFormatBar old) {
    super.didUpdateWidget(old);
    final before = {
      for (final action in old.actions)
        if (action.active) action.key,
    };
    final index = widget.actions.indexWhere(
      (action) => action.active && !before.contains(action.key),
    );
    if (index < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.positions.last;
      final width = _buttonWidth(position.viewportDimension);
      final left = _leadWidth > 0 && index > 0
          ? _leadWidth + (index - 1) * width
          : index * width;
      final right =
          left +
          (_leadWidth > 0 && index == 0 ? PhoneFormatBar._target : width);
      final start = math.max(0.0, left - PhoneFormatBar._fade);
      final end = math.min(
        position.maxScrollExtent,
        right + PhoneFormatBar._fade - position.viewportDimension,
      );
      if (start < position.pixels) {
        _scroll.jumpTo(start);
      } else if (end > position.pixels) {
        _scroll.jumpTo(end);
      }
    });
  }

  Shader _fade(Rect bounds) {
    final position = _scroll.positions.last;
    final band = math.min(PhoneFormatBar._fade, bounds.width / 2);
    final start = math.min(position.extentBefore, band) / bounds.width;
    final end = math.min(position.extentAfter, band) / bounds.width;
    const clear = Color(0x00FFFFFF);
    const solid = Color(0xFFFFFFFF);
    return LinearGradient(
      colors: [if (start > 0) clear, solid, solid, if (end > 0) clear],
      stops: [if (start > 0) 0, start, 1 - end, if (end > 0) 1],
    ).createShader(bounds);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ToastClearance(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: TapRegion(
          groupId: widget.tapGroup,
          child: FloatingGlass(
            key: const ValueKey('phone-format-bar'),
            role: GlassRole.bar,
            look: GlassLook.of(context),
            child: SizedBox(
              height: PhoneFormatBar.height,
              child: Row(
                children: [
                  Expanded(
                    child: ListenableBuilder(
                      listenable: _scroll,
                      builder: (context, row) => ShaderMask(
                        blendMode: BlendMode.dstIn,
                        shaderCallback: (bounds) => _fade(bounds),
                        child: row,
                      ),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final width = _buttonWidth(constraints.maxWidth);
                          return SingleChildScrollView(
                            key: const ValueKey('phone-format-scroll'),
                            controller: _scroll,
                            scrollDirection: Axis.horizontal,
                            physics: const ClampingScrollPhysics(),
                            child: Row(
                              children: [
                                for (final action in widget.actions) ...[
                                  _BarButton(
                                    key: ValueKey(action.key),
                                    action: action,
                                    width: action.lead
                                        ? PhoneFormatBar._target
                                        : width,
                                  ),
                                  if (action.lead)
                                    Container(
                                      width: PhoneFormatBar._divider - 4,
                                      height: 22,
                                      margin: const EdgeInsets.symmetric(
                                        horizontal: 2,
                                      ),
                                      color: palette.separator,
                                    ),
                                ],
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  Container(width: 1, height: 22, color: palette.separator),
                  _BarButton(
                    key: const ValueKey('dismiss-keyboard'),
                    width: 48,
                    action: FormatBarAction(
                      key: 'dismiss-keyboard',
                      label: 'Hide keyboard',
                      icon: KapyIcons.keyboardOutlined,
                      onPressed: widget.onDismissKeyboard,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BarButton extends StatelessWidget {
  const _BarButton({super.key, required this.action, required this.width});

  final FormatBarAction action;
  final double width;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final foreground = action.active || action.lead
        ? palette.tonalForeground
        : palette.textPrimary;
    final color = action.onPressed == null
        ? foreground.withValues(alpha: 0.32)
        : foreground;
    return Semantics(
      button: true,
      selected: action.active,
      enabled: action.onPressed != null,
      label: action.label,
      excludeSemantics: true,
      onTap: action.onPressed,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: action.onPressed ?? () {},
        child: SizedBox(
          width: width,
          height: PhoneFormatBar._target,
          child: Center(
            child: Container(
              width: PhoneFormatBar._tile,
              height: PhoneFormatBar._tile,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: action.active || action.lead
                    ? palette.tonalBackground
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(
                  action.lead ? PhoneFormatBar._tile / 2 : AppRadii.control,
                ),
              ),
              child: action.icon == null
                  ? Text(
                      action.glyph!,
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(
                        color: color,
                        fontSize: 21,
                        fontWeight: AppWeight.font(AppWeight.regular),
                        fontVariations: AppWeight.wght(AppWeight.regular),
                        height: 1,
                      ),
                    )
                  : KapyIcon(action.icon!, size: 21, color: color),
            ),
          ),
        ),
      ),
    );
  }
}

/// What the attach button adds to the note.
enum FormatBarAttachment { camera, photos, voice, file }

/// The small sheet the attach button opens, one row for each thing a note
/// can take that is not text. Voice note is left out where [voice] is false,
/// as Commands leaves it out.
Future<FormatBarAttachment?> chooseAttachment(
  BuildContext context, {
  required bool voice,
}) => showTouchSheet<FormatBarAttachment>(
  context,
  isScrollControlled: false,
  backgroundColor: null,
  barrierColor: Colors.black54,
  builder: (context) => SafeArea(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SheetGrabber(),
        for (final (choice, label, icon) in const [
          (FormatBarAttachment.camera, 'Camera', KapyIcons.cameraOutlined),
          (
            FormatBarAttachment.photos,
            'Photos',
            KapyIcons.photoLibraryOutlined,
          ),
          (FormatBarAttachment.voice, 'Voice note', KapyIcons.micRounded),
          (FormatBarAttachment.file, 'File', KapyIcons.attachFileRounded),
        ])
          if (voice || choice != FormatBarAttachment.voice)
            ListTile(
              key: ValueKey('attach-${choice.name}'),
              leading: KapyIcon(icon),
              title: Text(label),
              onTap: () => Navigator.pop(context, choice),
            ),
        const SizedBox(height: 8),
      ],
    ),
  ),
);

/// Asks for the address a link goes to; null when it is cancelled or empty.
Future<String?> askLinkAddress(BuildContext context) => showDialog<String>(
  context: context,
  builder: (context) => const _LinkAddressDialog(),
);

class _LinkAddressDialog extends StatefulWidget {
  const _LinkAddressDialog();

  @override
  State<_LinkAddressDialog> createState() => _LinkAddressDialogState();
}

class _LinkAddressDialogState extends State<_LinkAddressDialog> {
  final _address = TextEditingController();

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  void _submit() {
    final address = _address.text.trim();
    Navigator.pop(context, address.isEmpty ? null : address);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add a link'),
    content: TextField(
      key: const ValueKey('link-address'),
      contextMenuBuilder: kapyTextFieldMenu,
      controller: _address,
      autofocus: true,
      keyboardType: TextInputType.url,
      textInputAction: TextInputAction.done,
      decoration: const InputDecoration(hintText: 'https://'),
      onSubmitted: (_) => _submit(),
    ),
    actions: [
      QuietTextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        key: const ValueKey('link-add'),
        onPressed: _submit,
        child: const Text('Add'),
      ),
    ],
  );
}
