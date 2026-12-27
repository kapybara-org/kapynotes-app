import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';
import 'sharing_sheet.dart';
import 'tonal_button.dart';

/// One folder in the choice, after its parent.
typedef ReadAnytimeFolder = ({
  String id,
  String name,
  int depth,
  String? parentId,
});

/// Asks which folders [client] may read while no device of the person's is
/// open, with [chosen] ticked. A sheet on a phone and the centred dialog on
/// a computer. The folders chosen, or null for Not now.
Future<Set<String>?> showReadAnytimeSheet(
  BuildContext context, {
  required String client,
  required List<ReadAnytimeFolder> folders,
  Set<String> chosen = const {},
}) => showSharingSheet<Set<String>>(context, (asSheet) {
  final ask = _ReadAnytime(
    client: client,
    folders: folders,
    chosen: chosen,
    sheet: asSheet,
  );
  return asSheet ? SharingSheetFrame(child: ask) : ask;
});

class _ReadAnytime extends StatefulWidget {
  const _ReadAnytime({
    required this.client,
    required this.folders,
    required this.chosen,
    required this.sheet,
  });

  final String client;
  final List<ReadAnytimeFolder> folders;
  final Set<String> chosen;
  final bool sheet;

  @override
  State<_ReadAnytime> createState() => _ReadAnytimeState();
}

class _ReadAnytimeState extends State<_ReadAnytime> {
  late final Set<String> _chosen = {
    for (final folder in widget.folders)
      if (widget.chosen.contains(folder.id)) folder.id,
  };

  String get _title => 'Let ${widget.client} read these notebooks at any time';

  String get _body =>
      'We keep a locked copy of these notebooks on our server so '
      '${widget.client} can read them when Kapy Notes isn’t open. We can '
      'open it only while ${widget.client} is asking. Hidden notes are never '
      'copied.';

  late final Map<String, String?> _parents = {
    for (final folder in widget.folders) folder.id: folder.parentId,
  };

  void _allow() => Navigator.of(context).pop(Set<String>.of(_chosen));

  /// Whether a folder above [id] is chosen, which brings it in too.
  bool _underChosen(String id) {
    for (var at = _parents[id]; at != null; at = _parents[at]) {
      if (_chosen.contains(at)) return true;
    }
    return false;
  }

  void _toggle(String id, bool on) =>
      setState(() => on ? _chosen.add(id) : _chosen.remove(id));

  Widget _list(TextStyle style) => widget.folders.isEmpty
      ? Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text(
            'You have no notebooks yet. Make one, then choose it here.',
            style: style,
          ),
        )
      : Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final folder in widget.folders)
              if (_underChosen(folder.id))
                _FolderTick(
                  key: ValueKey('read-anytime-folder-${folder.id}'),
                  name: folder.name,
                  depth: folder.depth,
                  value: true,
                  style: style,
                  onChanged: null,
                )
              else
                _FolderTick(
                  key: ValueKey('read-anytime-folder-${folder.id}'),
                  name: folder.name,
                  depth: folder.depth,
                  value: _chosen.contains(folder.id),
                  style: style,
                  onChanged: (on) => _toggle(folder.id, on),
                ),
          ],
        );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final allow = _chosen.isEmpty ? null : _allow;
    if (!widget.sheet) {
      final style = chromeStyle(
        size: AppTypeScale.control,
        line: AppTypeScale.control * 1.4,
        weight: AppWeight.regular,
        color: palette.textPrimary,
      );
      return AlertDialog(
        key: const ValueKey('read-anytime'),
        title: Text(_title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380, maxHeight: 420),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  _body,
                  style: style.copyWith(color: palette.textSecondary),
                ),
                const SizedBox(height: 10),
                _list(style),
              ],
            ),
          ),
        ),
        actions: [
          QuietTextButton(
            key: const ValueKey('read-anytime-not-now'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Not now'),
          ),
          FilledButton(
            key: const ValueKey('read-anytime-allow'),
            onPressed: allow,
            child: const Text('Allow'),
          ),
        ],
      );
    }

    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.control),
    );
    TextStyle label(Color color) => chromeStyle(
      size: 15,
      line: 20,
      weight: AppWeight.regular,
      color: color,
    );
    return SingleChildScrollView(
      key: const ValueKey('read-anytime'),
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _title,
            style: chromeStyle(
              size: 17,
              line: 22,
              weight: AppWeight.regular,
              color: palette.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            _body,
            style: chromeStyle(
              size: 15,
              line: 22,
              weight: AppWeight.regular,
              color: palette.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          _list(label(palette.textPrimary)),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextButton(
                  key: const ValueKey('read-anytime-not-now'),
                  onPressed: () => Navigator.of(context).pop(),
                  style: TextButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                    backgroundColor: palette.textPrimary.withValues(
                      alpha: 0.06,
                    ),
                    foregroundColor: palette.textPrimary,
                    textStyle: label(palette.textPrimary),
                    shape: shape,
                  ),
                  child: const Text('Not now'),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextButton(
                  key: const ValueKey('read-anytime-allow'),
                  onPressed: allow,
                  style: TextButton.styleFrom(
                    minimumSize: const Size.fromHeight(44),
                    backgroundColor: palette.accentFill,
                    foregroundColor: palette.onAccent,
                    disabledBackgroundColor: palette.textPrimary.withValues(
                      alpha: 0.04,
                    ),
                    textStyle: label(palette.onAccent),
                    shape: shape,
                  ),
                  child: const Text('Allow'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One folder's tick box, indented under its parent, the whole row a target.
class _FolderTick extends StatelessWidget {
  const _FolderTick({
    super.key,
    required this.name,
    required this.depth,
    required this.value,
    required this.style,
    required this.onChanged,
  });

  final String name;
  final int depth;
  final bool value;
  final TextStyle style;

  /// Null for a folder a chosen one above it brings in.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => InkWell(
    borderRadius: BorderRadius.circular(AppRadii.control),
    onTap: onChanged == null ? null : () => onChanged!(!value),
    child: ConstrainedBox(
      constraints: BoxConstraints(minHeight: AppPlatform.isMobile ? 44 : 32),
      child: Padding(
        padding: EdgeInsets.only(left: 20.0 * depth.clamp(0, 6)),
        child: Row(
          children: [
            SizedBox.square(
              dimension: 20,
              child: Checkbox(
                value: value,
                onChanged: onChanged == null
                    ? null
                    : (value) => onChanged!(value ?? false),
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(5),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(name, style: style, overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
      ),
    ),
  );
}
