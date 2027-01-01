import 'package:material_ui/material_ui.dart';

import '../../ai/kapy_ai.dart';
import '../../core/theme.dart';
import '../compact_icon_button.dart';
import '../context_menu.dart';
import '../touch_reach.dart';
import 'kapy_ai_attach.dart';
import 'kapy_ai_credits.dart';
import 'kapy_ai_mentions.dart';
import 'kapy_ai_parts.dart';
import 'kapy_ai_picker.dart';

class KapyPhoneControls extends StatelessWidget {
  const KapyPhoneControls({
    super.key,
    required this.ai,
    required this.draft,
    required this.mentionPlace,
    required this.mentions,
    required this.onMention,
    required this.onModel,
    required this.onPlan,
    required this.mic,
    required this.offersCall,
    required this.action,
  });

  final KapyAi ai;
  final KapyAttachDraft draft;
  final KapyMentionPlace Function()? mentionPlace;
  final List<KapyMention> mentions;
  final ValueChanged<KapyMention> onMention;
  final VoidCallback onModel;
  final VoidCallback? onPlan;
  final Widget? mic;
  final bool offersCall;
  final Widget? action;

  Future<void> _add(BuildContext context) async {
    final box = context.findRenderObject()! as RenderBox;
    final origin = box.localToGlobal(Offset.zero);
    final place = mentionPlace;
    final palette = context.palette;
    PopupMenuItem<Object> item(
      Object value,
      String name,
      KapyIconData icon, {
      bool enabled = true,
    }) => PopupMenuItem(
      key: ValueKey(switch (value) {
        KapyAttachSource source =>
          'attach-${source == KapyAttachSource.files ? 'file' : source.name}',
        KapyMentionKind kind => 'kapy-ai-add-${kind.name}',
        _ => 'kapy-ai-add-model',
      }),
      value: value,
      enabled: enabled,
      height: 44,
      child: Row(
        children: [
          KapyIcon(
            icon,
            size: 18,
            color: enabled ? palette.textSecondary : palette.textTertiary,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              name,
              style: TextRole.body.inColor(
                enabled ? palette.textPrimary : palette.textTertiary,
                touch: true,
              ),
            ),
          ),
          if (value is KapyModel)
            KapyIcon(
              KapyIcons.chevronRightRounded,
              size: 16,
              color: palette.textSecondary,
            ),
        ],
      ),
    );
    final choice = await showKapyContextMenu<Object>(
      context: context,
      keepKeyboard: true,
      globalPosition: origin,
      avoidGlobalBounds: Rect.fromPoints(
        origin,
        MediaQuery.sizeOf(context).bottomRight(Offset.zero),
      ),
      minWidth: 232,
      items: [
        for (final (source, label, icon) in const [
          (KapyAttachSource.camera, 'Camera', KapyIcons.cameraOutlined),
          (KapyAttachSource.photos, 'Photos', KapyIcons.photoLibraryOutlined),
          (KapyAttachSource.files, 'File', KapyIcons.attachFileRounded),
        ])
          item(source, label, icon, enabled: draft.room > 0),
        if (place != null)
          for (final (kind, label) in const [
            (KapyMentionKind.note, 'Note'),
            (KapyMentionKind.day, 'Day'),
            (KapyMentionKind.folder, 'Notebook'),
          ])
            item(
              kind,
              label,
              kapyMentionIcon(kind),
              enabled: mentions.length < KapyMention.perQuestion,
            ),
        const PopupMenuDivider(height: 9),
        item(ai.model, ai.model.plainLabel, kapyModelIcon(ai.model.kind)),
      ],
    );
    if (!context.mounted) return;
    switch (choice) {
      case KapyAttachSource source:
        await kapyPickAttachment(context, ai, draft, source);
      case KapyMentionKind kind when place != null:
        final picked = await showKapyMentionSheet(
          context,
          (query) => kapyMentionOffers(
            query,
            place(),
            taken: mentions.toSet(),
            kind: kind,
          ),
          kind: kind,
        );
        if (picked != null && context.mounted) onMention(picked);
      case KapyModel():
        onModel();
    }
  }

  Widget _target(Widget child) => SizedBox.square(
    dimension: 44,
    child: Center(
      child: TouchReach(reach: const EdgeInsets.all(8), child: child),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final cloud = ai.model.kind == KapyModelKind.cloud;
    final usage = cloud ? ai.cloudUsage : null;
    final name = !cloud || usage?.remaining == 0
        ? KapyAiModelButton.nameOf(ai)
        : null;
    final model = name == null
        ? null
        : InkWell(
            key: const ValueKey('kapy-ai-model-button'),
            onTap: onModel,
            borderRadius: BorderRadius.circular(AppRadii.control),
            child: Container(
              constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
              alignment: Alignment.centerLeft,
              child: Text(name, style: KapyAiModelButton.styleOf(context)),
            ),
          );
    final add = _target(
      CompactIconButton(
        key: const ValueKey('kapy-ai-add'),
        extent: 28,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        icon: KapyIcon(
          KapyIcons.addRounded,
          size: 18,
          color: palette.textSecondary,
        ),
        tooltip: 'Add or choose a model',
        onPressed: () => _add(context),
      ),
    );
    final start = [add, if (offersCall && mic != null) _target(mic!)];
    final end = [
      if (usage != null)
        _target(
          KapyAiCredits(
            remaining: usage.remaining,
            limit: usage.limit,
            resetsAt: usage.resetsAt,
            onPlan: onPlan,
          ),
        ),
      if (!offersCall && mic != null) _target(mic!),
      if (action case final button?) _target(button),
    ];
    return LayoutBuilder(
      builder: (context, row) {
        final separate =
            name != null &&
            KapyAiModelButton.nameWidth(context, name) >
                row.maxWidth - (start.length + end.length) * 44;
        final controls = Row(
          children: [
            ...start,
            Expanded(
              child: separate || model == null
                  ? const SizedBox.shrink()
                  : model,
            ),
            ...end,
          ],
        );
        return separate
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [model!, controls],
              )
            : controls;
      },
    );
  }
}
