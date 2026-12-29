import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../ai/kapy_ai.dart';
import '../../ai/open_router.dart';
import '../../core/theme.dart';
import '../../core/toast.dart';
import '../../sync/device_name.dart';
import '../context_menu.dart';
import '../editor/editor_context_menu.dart';
import '../settings_rows.dart';
import 'kapy_ai_parts.dart';

/// The rows of Settings › Kapy AI that are more than a title and a button:
/// the default model's menu and each of Apps you already use.

/// The key of an account's row, which "Manage accounts…" scrolls to.
String kapyAccountRowId(KapyAccountKind kind) => 'kapy-account-${kind.name}';

/// What the default model is called in Settings: Kapy AI Cloud, or this
/// Mac, PC or phone for the one that answers without the internet.
String kapyDefaultModelLabel(KapyModel model) => switch (model.kind) {
  KapyModelKind.cloud => 'Kapy AI Cloud',
  KapyModelKind.device when model.id != 'apple' =>
    'This${kapyThisDevice.substring(4)}',
  _ => model.plainLabel,
};

/// What a new chat can start with: Kapy AI Cloud on Pro, this device's
/// model, and every model of a connected account Kapy may use.
List<KapyModel> kapyDefaultModelOptions(KapyAi kapyAi) => [
  if (kapyAi.isPro) KapyModel.cloud,
  if (kapyAi.device case DeviceModelState(
    :final model?,
    status: != DeviceModelStatus.unavailable,
  ))
    model,
  for (final account in kapyAi.accounts)
    if (account.status == KapyAccountStatus.connected &&
        (account.enabled || account.kind == KapyAccountKind.openRouter))
      ...account.models,
];

/// The on-device row's line where its control says nothing of the state.
String? kapyDeviceModelLine(DeviceModelState device) {
  final model = device.model;
  if (model == null) return null;
  return switch (device.status) {
    DeviceModelStatus.builtIn => '${model.plainLabel} · built in',
    DeviceModelStatus.downloading =>
      '${kapyGigabytes(device.receivedBytes)} of '
          '${kapyGigabytes(device.totalBytes)} GB',
    DeviceModelStatus.needsSystemFeature =>
      device.note ?? '${model.plainLabel} · turn it on in System Settings',
    _ => null,
  };
}

/// The on-device row's end: Ready, or the size beside Download or Remove (and
/// under it once the row is too narrow for both), or the pie beside Cancel.
Widget? kapyDeviceModelControl(KapyAi kapyAi) {
  final device = kapyAi.device;
  final size = SettingsValue(
    '${kapyGigabytes(device.totalBytes)} GB',
    chevron: false,
  );
  Widget beside(Widget button) => Wrap(
    alignment: WrapAlignment.end,
    crossAxisAlignment: WrapCrossAlignment.center,
    verticalDirection: VerticalDirection.up,
    spacing: 14,
    runSpacing: 6,
    children: [size, button],
  );
  return switch (device.status) {
    DeviceModelStatus.builtIn => const SettingsValue('Ready', chevron: false),
    DeviceModelStatus.notDownloaded => beside(
      SettingsRowButton(
        key: const ValueKey('kapy-device-download'),
        label: 'Download',
        onPressed: kapyAi.downloadDeviceModel,
      ),
    ),
    DeviceModelStatus.ready => beside(
      SettingsRowButton(
        key: const ValueKey('kapy-device-remove'),
        label: 'Remove',
        onPressed: () => unawaited(kapyAi.removeDeviceModel()),
      ),
    ),
    DeviceModelStatus.downloading => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SettingsPie(
          fraction: device.totalBytes == 0
              ? null
              : device.receivedBytes / device.totalBytes,
        ),
        const SizedBox(width: 8),
        SettingsRowButton(
          key: const ValueKey('kapy-device-cancel'),
          label: 'Cancel',
          onPressed: kapyAi.cancelDeviceDownload,
        ),
      ],
    ),
    _ => null,
  };
}

/// The default model, and the menu of what else a new chat could start with.
class KapyDefaultModelButton extends StatelessWidget {
  const KapyDefaultModelButton({super.key, required this.kapyAi});

  final KapyAi kapyAi;

  /// The quiet word at a choice's end: Kapy AI Cloud is Pro's, and the one
  /// on this device works offline.
  static String? _tag(KapyModel model) => switch (model.kind) {
    KapyModelKind.cloud => 'Pro',
    KapyModelKind.device => 'Offline',
    _ => null,
  };

  Future<void> _choose(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox?;
    final options = kapyDefaultModelOptions(kapyAi);
    if (box == null || options.isEmpty) return;
    final palette = context.palette;
    final firstApp = options.indexWhere(
      (model) => model.kind.index > KapyModelKind.cloud.index,
    );
    final chosen = await showKapyContextMenu<KapyModel>(
      context: context,
      globalPosition: box.localToGlobal(Offset(0, box.size.height + 4)),
      minWidth: 220,
      items: [
        for (final (index, model) in options.indexed) ...[
          if (index == firstApp && index > 0) const PopupMenuDivider(height: 9),
          PopupMenuItem(
            key: ValueKey('kapy-default-${model.kind.name}-${model.id}'),
            value: model,
            height: 34,
            child: Row(
              children: [
                SizedBox(
                  width: 14,
                  child: model == kapyAi.defaultModel
                      ? KapyIcon(
                          KapyIcons.checkRounded,
                          size: 14,
                          color: palette.textPrimary,
                        )
                      : null,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    kapyDefaultModelLabel(model),
                    style: TextRole.body.inColor(
                      palette.textPrimary,
                      line: 16,
                      touch: false,
                    ),
                  ),
                ),
                if (_tag(model) case final tag?)
                  Text(
                    tag,
                    style: TextRole.meta.inColor(
                      palette.textTertiary,
                      touch: false,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
    if (chosen != null) kapyAi.defaultModel = chosen;
  }

  @override
  Widget build(BuildContext context) => Builder(
    builder: (buttonContext) => SettingsMenuButton(
      key: const ValueKey('kapy-default-model-menu'),
      label: kapyDefaultModelLabel(kapyAi.defaultModel),
      onPressed: () => unawaited(_choose(buttonContext)),
    ),
  );
}

/// An account's line in Settings, said the same in the row and in a search.
String kapyAccountLine(KapyAccountState account) {
  final word = thisDeviceWord;
  return switch ((account.kind, account.status)) {
    (KapyAccountKind.openRouter, KapyAccountStatus.connected) =>
      'Key ending ${_lastFour(account.detail)}, kept on this $word',
    (KapyAccountKind.openRouter, KapyAccountStatus.error) =>
      'This key was rejected',
    (KapyAccountKind.openRouter, _) =>
      'Get a key, then add it here, for answers from a plan you pay for',
    (_, KapyAccountStatus.connected) => 'Found on this $word',
    (_, KapyAccountStatus.error) => switch (account.trouble) {
      KapyToolTrouble.unsupportedVersion =>
        'This version is newer than Kapy Notes knows. '
            'Update Kapy Notes, then check again',
      KapyToolTrouble.couldNotRun =>
        'Kapy Notes couldn’t start it. Check again',
      KapyToolTrouble.tooSlow => 'It took too long to answer. Check again',
      KapyToolTrouble.signedOut ||
      null => 'Signed out. Sign in there, then check again',
    },
    _ => 'Not found on this $word. Install it, sign in, then check again',
  };
}

/// Only ever the end of a key, whatever was handed over.
String _lastFour(String? detail) {
  final end = detail ?? '';
  return end.substring(math.max(0, end.length - 4));
}

/// One of Your accounts, in each of its states.
///
/// A key someone added that no longer works, which Settings marks beside
/// Kapy AI in its list and on the key's row. Codex and Claude Code aren't
/// counted: they're found on the computer rather than set up here, so one
/// that's signed out there may simply not be in use.
bool kapyAccountNeedsYou(KapyAccountState account) =>
    account.kind == KapyAccountKind.openRouter &&
    account.status == KapyAccountStatus.error;

/// Codex and Claude Code are found rather than signed in to: Kapy runs the
/// copy already installed and signed in on this computer, never sees a
/// password or a token, and its switch only says whether Kapy may use it.
/// OpenRouter takes a key, typed into a masked field that is emptied as soon
/// as Save has handed it over, and is only ever shown again as its last four
/// characters.
class KapyAccountRow extends StatefulWidget {
  const KapyAccountRow({
    super.key,
    required this.kapyAi,
    required this.account,
  });

  final KapyAi kapyAi;
  final KapyAccountState account;

  @override
  State<KapyAccountRow> createState() => _KapyAccountRowState();
}

class _KapyAccountRowState extends State<KapyAccountRow> {
  final _key = TextEditingController();
  bool _editing = false;
  bool _saving = false;

  /// OpenRouter turned the last key down, until another is tried.
  bool _rejected = false;

  /// Check again was pressed and has not finished, or finished too quickly
  /// to be seen: a check that finds the same as before still shows it ran.
  bool _checking = false;

  static const Duration _checkingShown = Duration(milliseconds: 600);

  Future<void> _checkAgain(Future<void> Function() check) async {
    setState(() => _checking = true);
    try {
      await Future.wait([check(), Future<void>.delayed(_checkingShown)]);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final key = _key.text.trim();
    if (key.isEmpty || _saving) return;
    setState(() => _saving = true);
    final saved = await widget.kapyAi.saveOpenRouterKey(key);
    _key.clear();
    if (!mounted) return;
    setState(() {
      _saving = false;
      _editing = false;
      _rejected = !saved;
    });
  }

  void _edit() => setState(() {
    _editing = true;
    _rejected = false;
  });

  Future<void> _getKey() async {
    var opened = false;
    try {
      opened = await launchUrl(
        OpenRouterAccount.keysPage,
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      opened = false;
    }
    if (opened || !mounted) return;
    Toast.show(
      context,
      'Could not open the page for a key',
      icon: KapyIcons.errorOutlined,
      isError: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ai = widget.kapyAi;
    final account = widget.account;
    final kind = account.kind;
    final name = kapyAccountTitle(kind);
    if (_editing) return _keyField();
    final error =
        !_checking && (account.status == KapyAccountStatus.error || _rejected);
    final connected = account.status == KapyAccountStatus.connected;

    if (kind != KapyAccountKind.openRouter && connected) {
      return SettingsToggleRow(
        title: name,
        trailing: const SettingsValue('Found', chevron: false),
        value: account.enabled,
        onChanged: kind == KapyAccountKind.codex
            ? ai.allowCodex
            : ai.allowClaudeCode,
      );
    }

    Widget state(String? label, Widget button) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (label != null) ...[
          SettingsValue(label, chevron: false),
          const SizedBox(width: 14),
        ],
        button,
      ],
    );
    final control = switch (kind) {
      KapyAccountKind.openRouter => switch (account.status) {
        _ when error => SettingsRowButton(
          label: 'Replace key',
          onPressed: _edit,
        ),
        KapyAccountStatus.connected => state(
          'Key ending ${_lastFour(account.detail)}',
          SettingsRowButton(
            label: 'Remove',
            onPressed: () => unawaited(ai.removeOpenRouterKey()),
          ),
        ),
        _ => SettingsRowButton(label: 'Add key…', onPressed: _edit),
      },
      KapyAccountKind.codex || KapyAccountKind.claudeCode => state(
        _checking
            ? 'Checking…'
            : account.status != KapyAccountStatus.error
            ? 'Not found'
            : switch (account.trouble) {
                KapyToolTrouble.signedOut || null => 'Signed out',
                _ => null,
              },
        SettingsRowButton(
          label: 'Check again',
          onPressed: _checking
              ? null
              : () => unawaited(
                  _checkAgain(
                    kind == KapyAccountKind.codex
                        ? ai.checkCodex
                        : ai.checkClaudeCode,
                  ),
                ),
        ),
      ),
    };
    if (!error) return SettingsRow(title: name, trailing: control);
    final line = _rejected ? 'This key was rejected' : kapyAccountLine(account);
    final palette = context.palette;
    return Container(
      constraints: BoxConstraints(minHeight: SettingsMetrics.minRowHeight),
      padding: EdgeInsets.symmetric(
        horizontal: SettingsMetrics.inset,
        vertical: 8,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                SettingsRowCopy(
                  title: name,
                  attention: kapyAccountNeedsYou(account),
                ),
                const SizedBox(height: 2),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1, right: 6),
                      child: KapyIcon(
                        KapyIcons.warningRounded,
                        size: 13,
                        color: palette.dangerText,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        line,
                        style: TextStyle(
                          fontSize: SettingsMetrics.subtitleSize,
                          height: 16 / SettingsMetrics.subtitleSize,
                          color: palette.dangerText,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          SizedBox(width: SettingsMetrics.gap),
          control,
        ],
      ),
    );
  }

  Widget _keyField() {
    final palette = context.palette;
    return Padding(
      key: const ValueKey('kapy-openrouter-key-form'),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsRowCopy(title: kapyAccountTitle(widget.account.kind)),
          const SizedBox(height: 10),
          TextField(
            key: const ValueKey('kapy-openrouter-key-field'),
            contextMenuBuilder: kapyTextFieldMenu,
            controller: _key,
            autofocus: true,
            obscureText: true,
            obscuringCharacter: '•',
            enableSuggestions: false,
            autocorrect: false,
            enabled: !_saving,
            cursorColor: palette.accent,
            style: TextStyle(
              fontFamily: AppFonts.mono,
              fontFamilyFallback: AppFonts.monoFallback,
              fontSize: 13,
              color: palette.textPrimary,
            ),
            decoration: InputDecoration(
              isDense: true,
              hintText: 'sk-or-…',
              hintStyle: TextStyle(
                fontFamily: AppFonts.mono,
                fontSize: 13,
                color: palette.textTertiary,
              ),
              filled: true,
              fillColor: palette.editorBackground,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 11,
              ),
              border: WidgetStateInputBorder.resolveWith((states) {
                return OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppRadii.control),
                  borderSide: states.contains(WidgetState.disabled)
                      ? BorderSide.none
                      : states.contains(WidgetState.focused)
                      ? palette.focusEdge
                      : BorderSide(color: palette.separator),
                );
              }),
            ),
            onSubmitted: (_) => unawaited(_save()),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Kept only on this $thisDeviceWord, never synced',
                  style: TextRole.meta.inColor(
                    palette.textTertiary,
                    touch: false,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              KapyAiButton(
                'Get a key',
                key: const ValueKey('kapy-openrouter-get-key'),
                onPressed: () => unawaited(_getKey()),
              ),
              const SizedBox(width: 8),
              KapyAiButton(
                'Cancel',
                onPressed: _saving
                    ? null
                    : () {
                        _key.clear();
                        setState(() => _editing = false);
                      },
              ),
              const SizedBox(width: 8),
              KapyAiButton(
                _saving ? 'Checking…' : 'Save',
                key: const ValueKey('kapy-openrouter-save'),
                filled: true,
                onPressed: _saving ? null : () => unawaited(_save()),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
