import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';

/// One of a short list, opened from a row's menu button with the current
/// choice in view: the night theme, an hour.
class ListPickerDialog<T> extends StatefulWidget {
  const ListPickerDialog({
    super.key,
    required this.title,
    required this.options,
    required this.selected,
    required this.label,
    required this.keyFor,
    this.leading,
  });

  final String title;
  final List<T> options;
  final T selected;
  final String Function(T option) label;
  final String Function(T option) keyFor;
  final Widget Function(T option)? leading;

  @override
  State<ListPickerDialog<T>> createState() => _ListPickerDialogState<T>();
}

class _ListPickerDialogState<T> extends State<ListPickerDialog<T>> {
  static const double _rowHeight = 44;
  static const double _maxHeight = 352;

  late final double _height = math.min(
    _maxHeight,
    _rowHeight * widget.options.length,
  );

  late final ScrollController _scroll = ScrollController(
    initialScrollOffset:
        ((widget.options.indexOf(widget.selected) + 0.5) * _rowHeight -
                _height / 2)
            .clamp(0.0, _rowHeight * widget.options.length - _height),
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AlertDialog(
      title: Text(widget.title),
      contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
      actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
      content: SizedBox(
        width: math.min(320, MediaQuery.sizeOf(context).width - 80),
        height: _height,
        child: ListView.builder(
          controller: _scroll,
          itemExtent: _rowHeight,
          itemCount: widget.options.length,
          itemBuilder: (context, index) {
            final option = widget.options[index];
            final selected = option == widget.selected;
            final leading = widget.leading;
            return Semantics(
              selected: selected,
              button: true,
              child: ListTile(
                key: ValueKey(widget.keyFor(option)),
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                leading: leading?.call(option),
                minLeadingWidth: 12,
                title: Text(widget.label(option)),
                trailing: KapyIcon(
                  selected
                      ? KapyIcons.checkCircleRounded
                      : KapyIcons.circleOutlined,
                  size: 18,
                  color: selected ? palette.accent : palette.textTertiary,
                ),
                onTap: () => Navigator.of(context).pop(option),
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
