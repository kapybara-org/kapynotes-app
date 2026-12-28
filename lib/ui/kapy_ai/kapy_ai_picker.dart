import 'package:material_ui/material_ui.dart';

import '../../ai/kapy_ai.dart';
import '../../core/phone_keyboard.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../sync/device_name.dart';
import '../billing/pro_sheet.dart';
import 'kapy_ai_parts.dart';

/// The model picker over the composer (kapy-ai-5/6): On this device, Kapy AI
/// and Your accounts. The pick sticks to the chat.
class KapyAiPicker extends StatelessWidget {
  const KapyAiPicker({
    super.key,
    required this.kapyAi,
    required this.onPick,
    required this.onManageAccounts,
    this.onUpgrade,
  });

  final KapyAi kapyAi;
  final ValueChanged<KapyModel> onPick;

  /// Kapy AI Cloud chosen without Pro: the page that sells Pro, as Upgrade on
  /// the panel's card opens it. Null where there is none to open, which
  /// leaves the row dimmed.
  final VoidCallback? onUpgrade;

  /// Settings › Kapy AI at Your accounts: where a key goes in, and where
  /// every account is looked after.
  final VoidCallback onManageAccounts;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final ai = kapyAi;
    final word = thisDeviceWord;
    final selected = ai.model;
    final device = ai.device;
    final deviceModel = device.model;
    final usage = ai.cloudUsage;
    final accounts = [...ai.accounts]
      ..sort((a, b) => a.kind.index.compareTo(b.kind.index));

    _Row modelRow(KapyModel model, String subline) => _Row(
      key: ValueKey('kapy-ai-model-${model.kind.name}-${model.id}'),
      icon: kapyModelIcon(model.kind),
      title: model.plainLabel,
      subline: subline,
      selected: model == selected,
      onTap: () => onPick(model),
    );

    final accountRows = <_Row>[];
    var connectRows = 0;
    for (final account in accounts) {
      final kind = account.kind;
      if (account.status == KapyAccountStatus.connected) {
        if (kind != KapyAccountKind.openRouter && !account.enabled) continue;
        for (final model in account.models) {
          accountRows.add(
            modelRow(model, model.goodFor ?? model.whereItRuns(word)),
          );
        }
        continue;
      }
      connectRows++;
      accountRows.add(
        _Row(
          key: ValueKey('kapy-ai-connect-${kind.name}'),
          icon: kapyAccountIcon(kind),
          title: switch (kind) {
            KapyAccountKind.openRouter => 'Add your key',
            _ => 'Use ${kapyAccountName(kind)}',
          },
          subline: switch (kind) {
            KapyAccountKind.openRouter => 'Get one, then add it in Settings',
            _ => 'Install it and sign in there first',
          },
          chevron: true,
          onTap: onManageAccounts,
        ),
      );
    }

    const deviceHeading = 'On this device';
    final note = device.note;
    final Widget deviceRow = note != null
        ? Padding(
            key: const ValueKey('kapy-ai-device-note'),
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
            child: Text(
              note,
              style: TextRole.body.inColor(palette.textSecondary, touch: false),
            ),
          )
        : switch (device.status) {
            _
                when deviceModel == null ||
                    device.status == DeviceModelStatus.unavailable =>
              _Row(
                key: const ValueKey('kapy-ai-model-device-none'),
                icon: KapyIcons.computerOutlined,
                title: 'On-device model',
                subline: 'This $word can’t run one',
              ),
            DeviceModelStatus.needsSystemFeature => _Row(
              key: ValueKey('kapy-ai-model-device-${deviceModel.id}'),
              icon: KapyIcons.computerOutlined,
              title: deviceModel.plainLabel,
              subline: 'Turn it on in System Settings first',
            ),
            _ => modelRow(deviceModel, deviceModel.whereItRuns(word)),
          };

    final groups = <List<Widget>>[
      [
        if (deviceRow is! _Row || deviceRow.title != deviceHeading)
          const _Label(deviceHeading),
        deviceRow,
      ],
      [
        const _Label('Kapy AI'),
        ai.isPro
            ? modelRow(
                KapyModel.cloud,
                usage == null
                    ? 'Answers through Kapy cloud'
                    : '${usage.remaining} of ${usage.limit} credits left this month',
              )
            : _Row(
                key: const ValueKey('kapy-ai-model-cloud-cloud'),
                icon: KapyIcons.cloudRounded,
                title: KapyModel.cloud.label,
                trailing: 'Part of Pro',
                onTap: onUpgrade,
              ),
      ],
      if (accountRows.isNotEmpty)
        [const _Label('Your accounts'), ...accountRows],
      // Only once every account is connected: until then each connect row
      // is already the way in.
      if (accounts.isNotEmpty && connectRows == 0)
        [
          _Row(
            key: const ValueKey('kapy-ai-manage-accounts'),
            title: 'Manage accounts…',
            chevron: true,
            compact: true,
            onTap: onManageAccounts,
          ),
        ],
    ];

    return KeepsKeyboard(
      child: Container(
        key: const ValueKey('kapy-ai-picker'),
        decoration: BoxDecoration(
          color: palette.menuBackground,
          border: Border.fromBorderSide(palette.menuEdge),
          borderRadius: BorderRadius.circular(AppRadii.surface),
          boxShadow: AppPlatform.hasPointer
              ? palette.menuShadow
              : [
                  BoxShadow(
                    color: palette.shadowAt(0x80),
                    offset: const Offset(0, 16),
                    blurRadius: 32,
                    spreadRadius: -16,
                  ),
                ],
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final group in groups) ...[
                if (group != groups.first)
                  Container(
                    height: 1,
                    margin: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 4,
                    ),
                    color: palette.separator,
                  ),
                for (final row in group)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 1),
                    child: row,
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 8, 8, 3),
    child: Text(
      text,
      style: TextRole.secondary.inColor(
        context.palette.textSecondary,
        touch: false,
      ),
    ),
  );
}

/// Opens the page that sells Pro with [upgrade], from the picker's Kapy AI
/// Cloud row, and picks Kapy AI Cloud with [pick] if the account has it once
/// that page is closed: bought, or signed in to an account that has Pro.
/// Closed while the account's plan was still on its way, it waits up to
/// [planArrives] for the plan, unless another model is picked first.
/// [mounted] says whether whoever showed the picker is still there to pick.
Future<void> upgradeToCloud(
  KapyAi kapyAi,
  Future<void> Function() upgrade,
  ValueChanged<KapyModel> pick, {
  required bool Function() mounted,
  Duration planArrives = const Duration(minutes: 1),
}) {
  final before = kapyAi.model;
  return afterProPage(
    upgrade,
    plan: kapyAi,
    hasPro: () => kapyAi.isPro,
    still: () => mounted() && kapyAi.model == before,
    then: () => pick(KapyModel.cloud),
    planArrives: planArrives,
  );
}

/// One row: a model to pick, a dimmed one that cannot be, or a way in.
class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.title,
    this.icon,
    this.subline,
    this.trailing,
    this.selected = false,
    this.chevron = false,
    this.compact = false,
    this.onTap,
  });

  final KapyIconData? icon;
  final String title;
  final String? subline;

  /// Said quietly at the row's end: "Part of Pro".
  final String? trailing;
  final bool selected;
  final bool chevron;
  final bool compact;

  /// Null dims the row: there is nothing to pick.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final enabled = onTap != null;
    final icon = this.icon;
    final subline = this.subline;
    final trailing = this.trailing;
    return Material(
      color: selected ? palette.menuHighlight : Colors.transparent,
      borderRadius: BorderRadius.circular(AppRadii.control),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        hoverColor: palette.menuHighlight,
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: compact ? 32 : 40),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              children: [
                if (icon != null) ...[
                  KapyIcon(
                    icon,
                    size: 15,
                    color: enabled
                        ? palette.textSecondary
                        : palette.textTertiary,
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextRole.body.inColor(
                          enabled ? palette.textPrimary : palette.textTertiary,
                          line: 16,
                          touch: false,
                        ),
                      ),
                      if (subline != null) ...[
                        const SizedBox(height: 1),
                        Text(
                          subline,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextRole.meta.inColor(palette.textTertiary),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null)
                  Text(
                    trailing,
                    style: TextRole.meta.inColor(
                      palette.textTertiary,
                      touch: false,
                    ),
                  ),
                if (selected)
                  KapyIcon(
                    KapyIcons.checkRounded,
                    size: 14,
                    color: palette.accentText,
                  ),
                if (chevron)
                  KapyIcon(
                    KapyIcons.chevronRightRounded,
                    size: 13,
                    color: palette.textTertiary,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The composer's model button: the model this chat answers with, and the
/// way to the picker.
///
/// With [whole] the name is never cut or swapped for a shorter one: with too
/// little room the button gives up its icon, then its arrow, and when even
/// the bare name will not fit, the name wraps. [nameFits] says beforehand
/// whether the bare name fits a room, for a composer that gives the button a
/// line of its own when it does not.
class KapyAiModelButton extends StatelessWidget {
  const KapyAiModelButton({
    super.key,
    required this.kapyAi,
    required this.open,
    required this.onPressed,
    this.fontSize,
    this.weight = FontWeight.w400,
    this.whole = false,
  });

  final KapyAi kapyAi;
  final bool open;
  final VoidCallback onPressed;

  /// The phone's page sets its label as meta, 13 px at 400; without it,
  /// [TextRole.secondary]'s size.
  final double? fontSize;
  final FontWeight weight;
  final bool whole;

  /// What the button says: the name, with the count when nothing is left.
  String get _name => _nameOf(kapyAi);

  static String _nameOf(KapyAi kapyAi) {
    final model = kapyAi.model;
    final spent =
        model.kind == KapyModelKind.cloud && kapyAi.cloudUsage?.remaining == 0;
    return spent ? '${model.plainLabel} · 0 left' : model.plainLabel;
  }

  TextStyle _style(CalcPalette palette) => kapyText(
    fontSize ?? TextRole.secondary.size,
    16,
    palette.textSecondary,
    weight: weight,
  );

  /// Whether the name alone, between the button's own padding, fits [room].
  static bool nameFits(
    BuildContext context,
    KapyAi kapyAi, {
    required double room,
    double? fontSize,
    FontWeight weight = FontWeight.w400,
  }) {
    final style = kapyText(
      fontSize ?? TextRole.secondary.size,
      16,
      context.palette.textSecondary,
      weight: weight,
    );
    return _width(context, _nameOf(kapyAi), style) + _padding <= room;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final model = kapyAi.model;
    final style = _style(palette);
    final whole = _name;
    // With nothing left, the count is what matters; the icon says which.
    final short = this.whole
        ? null
        : model.kind == KapyModelKind.cloud && kapyAi.cloudUsage?.remaining == 0
        ? '0 left'
        : model.shortLabel;
    return LayoutBuilder(
      builder: (context, constraints) {
        final nameWidth = _width(context, whole, style);
        if (this.whole) {
          final room = constraints.maxWidth - _padding - nameWidth;
          return _button(
            palette,
            model,
            whole,
            style,
            icon: room >= _icon + _arrow,
            arrow: room >= _arrow,
            wraps: true,
          );
        }
        final room = constraints.maxWidth - _chrome;
        // A name is never cut short: where neither it nor its short form
        // fits, the icon and the chevron stand alone, and the name stays in
        // the menu and for a screen reader.
        final text = nameWidth <= room
            ? whole
            : short != null && _width(context, short, style) <= room
            ? short
            : null;
        return text == null
            ? Semantics(
                label: whole,
                child: _button(palette, model, null, style),
              )
            : _button(palette, model, text, style);
      },
    );
  }

  /// The button's padding, icon, chevron and the gaps between them.
  static const double _padding = 6 + 6;
  static const double _icon = 14 + 5;
  static const double _arrow = 5 + 12;
  static const double _chrome = _padding + _icon + _arrow;

  static double _width(BuildContext context, String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    return width;
  }

  Widget _button(
    CalcPalette palette,
    KapyModel model,
    String? text,
    TextStyle style, {
    bool icon = true,
    bool arrow = true,
    bool wraps = false,
  }) {
    return Material(
      color: open ? palette.menuHighlight : Colors.transparent,
      borderRadius: BorderRadius.circular(AppRadii.control),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: const ValueKey('kapy-ai-model-button'),
        hoverColor: palette.menuHighlight,
        onTap: onPressed,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 26),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon) ...[
                  KapyIcon(
                    kapyModelIcon(model.kind),
                    size: 14,
                    color: palette.textSecondary,
                  ),
                  const SizedBox(width: 5),
                ],
                if (text != null)
                  Flexible(
                    child: Text(
                      text,
                      maxLines: wraps ? null : 1,
                      overflow: wraps
                          ? TextOverflow.visible
                          : TextOverflow.ellipsis,
                      style: style,
                    ),
                  ),
                if (arrow) ...[
                  const SizedBox(width: 5),
                  KapyIcon(
                    KapyIcons.chevronDownRounded,
                    size: 12,
                    color: palette.textTertiary,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
