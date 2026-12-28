import 'package:material_ui/material_ui.dart';

import '../../ai/kapy_memory.dart';
import '../../core/theme.dart';
import '../editor/editor_context_menu.dart' show kapyTextFieldMenu;
import 'kapy_ai_parts.dart';

/// The quiet line under a message Kapy AI remembered something from, or
/// forgot something for: "Remembered: Gunjan is my colleague", with Undo.
/// It keeps under the question, inset like the question's chips, and wraps
/// against its right edge. The first time Kapy AI kept something by itself,
/// [hint] says where to see everything it remembers, on a line of its own so
/// Undo stays with the fact.
class KapyMemoryLine extends StatelessWidget {
  const KapyMemoryLine({
    super.key,
    required this.line,
    required this.onUndo,
    this.hint,
  });

  final String line;
  final String? hint;

  /// Null once undone: the line then says so, with nothing to press.
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final undo = onUndo;
    final style = TextRole.meta.inColor(palette.textTertiary);
    final hint = this.hint;
    final fact = Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Flexible(
          child: Text.rich(
            TextSpan(
              children: [
                if (undo != null) ...[
                  WidgetSpan(
                    alignment: PlaceholderAlignment.middle,
                    child: KapyIcon(
                      KapyIcons.checkRounded,
                      size: 12,
                      color: palette.textTertiary,
                    ),
                  ),
                  const TextSpan(text: '  '),
                ],
                TextSpan(text: line),
              ],
            ),
            key: const ValueKey('kapy-ai-memory-line'),
            textAlign: TextAlign.end,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: style,
          ),
        ),
        if (undo != null) ...[
          const SizedBox(width: 2),
          TextButton(
            key: const ValueKey('kapy-ai-memory-undo'),
            onPressed: onUndo,
            style: TextButton.styleFrom(
              foregroundColor: palette.accentText,
              minimumSize: const Size(0, 28),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              overlayColor: Colors.transparent,
            ),
            child: Text(
              'Undo',
              style: TextRole.label.inColor(palette.accentText, line: 16),
            ),
          ),
        ],
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(left: 40),
      child: hint == null
          ? fact
          : Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                fact,
                Padding(
                  padding: const EdgeInsets.only(right: 8, top: 2),
                  child: Text(
                    hint,
                    key: const ValueKey('kapy-ai-memory-hint'),
                    textAlign: TextAlign.end,
                    style: style,
                  ),
                ),
              ],
            ),
    );
  }
}

/// Settings → Kapy AI → Memory's list: everything Kapy AI remembers, each
/// with Edit and Delete.
Future<void> showKapyMemories(BuildContext context, KapyMemories memories) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('What Kapy AI remembers'),
        content: SizedBox(
          width: 440,
          child: ListenableBuilder(
            listenable: memories,
            builder: (context, _) => _MemoryList(memories: memories),
          ),
        ),
        actions: [
          TextButton(
            key: const ValueKey('kapy-ai-memories-done'),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Done'),
          ),
        ],
      ),
    );

class _MemoryList extends StatelessWidget {
  const _MemoryList({required this.memories});

  final KapyMemories memories;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final all = memories.all;
    if (all.isEmpty) {
      return Text(
        'Nothing yet. Tell Kapy AI something to keep, like “Remember that '
        'Gunjan is my colleague”.',
        style: TextRole.body.inColor(palette.textSecondary, touch: false),
      );
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 360),
      child: ListView.separated(
        shrinkWrap: true,
        itemCount: all.length,
        separatorBuilder: (_, _) =>
            Divider(height: 1, thickness: 1, color: palette.separator),
        itemBuilder: (context, i) {
          final memory = all[i];
          return Padding(
            key: ValueKey('kapy-ai-memory-${memory.id}'),
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    memory.text.v,
                    style: TextRole.body.inColor(palette.textPrimary, line: 19),
                  ),
                ),
                const SizedBox(width: 8),
                KapyAiIconButton(
                  key: const ValueKey('kapy-ai-memory-edit'),
                  icon: KapyIcons.editOutlined,
                  tooltip: 'Edit',
                  extent: 28,
                  iconSize: 15,
                  color: palette.textTertiary,
                  onPressed: () => _edit(context, memory),
                ),
                KapyAiIconButton(
                  key: const ValueKey('kapy-ai-memory-delete'),
                  icon: KapyIcons.deleteOutlined,
                  tooltip: 'Delete',
                  extent: 28,
                  iconSize: 15,
                  color: palette.textTertiary,
                  onPressed: () => memories.forget([memory.id]),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _edit(BuildContext context, KapyMemory memory) async {
    final controller = TextEditingController(text: memory.text.v);
    final edited = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit memory'),
        content: SizedBox(
          width: 400,
          child: TextField(
            key: const ValueKey('kapy-ai-memory-field'),
            contextMenuBuilder: kapyTextFieldMenu,
            controller: controller,
            autofocus: true,
            minLines: 1,
            maxLines: 4,
            maxLength: memoryTextMax,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              counterText: '',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            key: const ValueKey('kapy-ai-memory-save'),
            onPressed: () => Navigator.of(context).pop(controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (edited != null) memories.edit(memory.id, edited);
  }
}
