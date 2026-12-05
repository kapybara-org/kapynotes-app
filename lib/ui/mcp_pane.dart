import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/keyring.dart';
import '../core/platform.dart';
import '../core/theme.dart';
import '../sync/config.dart';
import '../mcp/mcp_clients.dart';
import '../mcp/mcp_service.dart';
import '../mcp/mcp_tools.dart';
import 'context_menu.dart';
import 'settings_dialog.dart';
import 'settings_rows.dart';
import 'settings_search.dart';

/// Hands the MCP service to Settings, wherever it is opened from. Present
/// only on the desktops, where the server can run.
class McpScope extends InheritedNotifier<McpService> {
  const McpScope({super.key, required McpService service, required super.child})
    : super(notifier: service);

  static McpService? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<McpScope>()?.notifier;
}

/// The heading of the AI apps groups, at the foot of Voice & AI.
const String mcpSectionLabel = 'AI apps';

const String _connectElsewhere =
    'Assistants connect through Kapy Notes on your Mac, Windows PC or Linux '
    'computer';

String get _computer => AppPlatform.isWindows
    ? 'this PC'
    : AppPlatform.isLinux
    ? 'this computer'
    : 'this Mac';

/// What settings search finds in the AI apps groups. The words people use for
/// them lead there too: "assistants", "AI", and the apps by name.
List<SettingsSearchEntry<SettingsSection>> mcpSearchEntries(
  McpService? service,
) {
  const apps = [
    'Claude',
    'Claude Code',
    'Claude Desktop',
    'Cursor',
    'Codex',
    'VS Code',
  ];
  const words = ['assistants', 'AI', 'MCP', 'model context protocol', ...apps];
  SettingsSearchEntry<SettingsSection> entry(
    String title, {
    String? target,
    String? description,
    String? value,
    List<String> keywords = words,
  }) => SettingsSearchEntry(
    section: SettingsSection.voice,
    sectionLabel: SettingsSection.voice.label,
    title: title,
    icon: SettingsSection.voice.icon,
    target: target,
    group: mcpSectionLabel,
    description: description,
    value: value,
    keywords: keywords,
  );
  if (service == null) {
    return [
      entry(
        'AI assistants',
        target: 'mcp-apps',
        description: _connectElsewhere,
      ),
    ];
  }
  return [
    entry(
      'Let assistants use Kapy Notes',
      target: 'mcp-enabled',
      value: service.enabled ? 'On' : 'Off',
    ),
    entry(
      'Connect an app',
      target: 'mcp-connect',
      keywords: const [
        'assistants',
        'AI',
        'MCP',
        'connect',
        'token',
        'revoke',
        'read only',
        'allow changes',
        'permission',
        'undo',
        ...apps,
      ],
    ),
  ];
}

/// The AI apps groups at the foot of Settings › Voice & AI: the switch,
/// changes, connecting each app, and what the apps did.
class McpPane extends StatefulWidget {
  const McpPane({super.key});

  @override
  State<McpPane> createState() => _McpPaneState();
}

class _McpPaneState extends State<McpPane> {
  /// The app just connected, with what it was given and what to do next.
  McpClientKind? _open;
  String? _snippet;
  String? _token;
  String? _hint;
  bool _busy = false;
  String? _webError;

  @override
  Widget build(BuildContext context) {
    final service = McpScope.maybeOf(context);
    if (service == null) {
      return const Column(
        key: ValueKey('mcp-apps'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsLabel(mcpSectionLabel),
          SettingsNote('$_connectElsewhere.'),
        ],
      );
    }
    final activity = service.activity;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsLabel(mcpSectionLabel),
        SettingsGroup(
          children: [
            SettingsToggleRow(
              key: const ValueKey('mcp-enabled'),
              title: 'Let assistants use Kapy Notes',
              subtitle: _status(service),
              value: service.enabled,
              onChanged: (on) => unawaited(service.setEnabled(on)),
            ),
          ],
        ),
        SettingsNote(
          'Hidden notes never reach an assistant. Nothing is deleted for good: '
          'a deleted note waits in Recently deleted. Kapy Notes needs to '
          '${AppPlatform.isLinux ? 'be running' : 'be open; it can stay in the menu bar'}.',
        ),
        const SizedBox(height: SettingsMetrics.groupGap),
        const SettingsLabel(
          'Connect an app',
          key: ValueKey('mcp-connect'),
          caption: 'Each app can read your notes, or read and change them',
        ),
        if (!KeyringStatus.instance.available)
          const SettingsNote(KeyringNotice.connect),
        SettingsGroup(
          children: [
            for (final kind in McpClientKind.values)
              if (kind != McpClientKind.claudeDesktop || !AppPlatform.isLinux)
                _clientRow(service, kind),
          ],
        ),
        ..._web(service),
        if (activity.isNotEmpty) ...[
          const SizedBox(height: SettingsMetrics.groupGap),
          Row(
            key: const ValueKey('mcp-changes'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Expanded(child: SettingsLabel('Recent changes')),
              TextButton(
                key: const ValueKey('mcp-clear-activity'),
                onPressed: service.clearActivity,
                style: TextButton.styleFrom(
                  minimumSize: Size.zero,
                  padding: const EdgeInsets.fromLTRB(6, 0, 4, 8),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  foregroundColor: context.palette.textTertiary,
                ),
                child: const Text('Clear', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
          SettingsGroup(
            children: [
              for (final entry in activity.take(8))
                _ActivityRow(
                  entry: entry,
                  onUndo: service.canUndo(entry)
                      ? () => service.undo(entry)
                      : null,
                ),
            ],
          ),
        ],
      ],
    );
  }

  String _status(McpService service) {
    if (!service.enabled) {
      return 'Off. Apps on $_computer can’t reach your notes';
    }
    if (service.problem case final problem?) return problem;
    if (service.moved) {
      return 'Moved, because the old spot was taken. Connect your apps again';
    }
    return 'For apps on $_computer';
  }

  Widget _clientRow(McpService service, McpClientKind kind) {
    final connection = service.connections[kind];
    final open = _open == kind;
    final snippet = open ? _snippet : null;
    final used = connection?.lastUsedAt;
    final subtitle = open
        ? _hint!
        : used != null
        ? 'Connected · used ${_ago(used)}'
        : connection != null
        ? 'Waiting for the app to connect'
        : _idle(kind);
    final Widget trailing;
    if (open && snippet != null) {
      trailing = SettingsRowButton(
        label: 'Copy again',
        prominent: true,
        onPressed: () =>
            unawaited(Clipboard.setData(ClipboardData(text: snippet))),
      );
    } else if (connection != null && !open) {
      trailing = Builder(
        builder: (context) => SettingsMenuButton(
          key: ValueKey('mcp-level-${kind.name}'),
          label: connection.level.label,
          onPressed: () => unawaited(
            _levelMenu(
              context,
              key: kind.name,
              current: connection.level,
              onLevel: (level) => service.setLevel(kind, level),
              onRevoke: () => service.revoke(kind),
            ),
          ),
        ),
      );
    } else {
      trailing = SettingsRowButton(
        key: ValueKey('mcp-connect-${kind.name}'),
        label: _action(kind),
        onPressed: service.running && !_busy
            ? () => unawaited(_connect(service, kind))
            : null,
      );
    }
    return SettingsRow(
      title: kind.label,
      subtitle: subtitle,
      trailing: trailing,
      below: snippet == null
          ? null
          : _Well(text: McpClientSetup.masked(snippet, _token!)),
    );
  }

  /// What an app may do, and Revoke, under its button.
  Future<void> _levelMenu(
    BuildContext context, {
    required String key,
    required McpLevel current,
    required FutureOr<void> Function(McpLevel level) onLevel,
    required Future<void> Function() onRevoke,
  }) async {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    PopupMenuItem<String> item(KapyMenuAction action) => PopupMenuItem(
      key: ValueKey('mcp-$key-${action.value}'),
      value: action.value,
      height: 36,
      child: KapyMenuActionRow(action, touch: false),
    );
    final choice = await showKapyContextMenu<String>(
      context: context,
      globalPosition: box.localToGlobal(Offset(0, box.size.height + 4)),
      minWidth: 176,
      items: [
        for (final level in McpLevel.values)
          item(
            KapyMenuAction(
              value: level.name,
              label: level.label,
              icon: level == McpLevel.read
                  ? KapyIcons.visibilityOutlined
                  : KapyIcons.editOutlined,
              checked: level == current,
            ),
          ),
        const PopupMenuDivider(height: 9),
        item(
          const KapyMenuAction(
            value: 'revoke',
            label: 'Revoke',
            icon: KapyIcons.deleteOutlined,
            destructive: true,
          ),
        ),
      ],
    );
    try {
      if (choice == 'revoke') return await onRevoke();
      if (McpLevel.named(choice) case final level? when level != current) {
        await onLevel(level);
      }
    } catch (_) {
      if (mounted) setState(() => _webError = _unreachable);
    }
  }

  static const String _unreachable =
      'Couldn’t reach Kapy Notes to change that. Try again later.';

  /// The assistants on the web: the switch, the address to give them, and
  /// each one let in.
  List<Widget> _web(McpService service) {
    final address = Uri.parse(kApiBaseUrl).resolve('mcp').toString();
    final on = service.webEnabled && service.webAvailable;
    final problem = _webError ?? service.webProblem;
    return [
      const SizedBox(height: SettingsMetrics.groupGap),
      const SettingsLabel(
        'Assistants on the web',
        key: ValueKey('mcp-web'),
        caption: 'ChatGPT, Claude, Grok and others that work in a browser',
      ),
      SettingsGroup(
        children: [
          SettingsToggleRow(
            key: const ValueKey('mcp-web-enabled'),
            title: 'Let assistants on the web use Kapy Notes',
            subtitle: !service.webAvailable
                ? 'Sign in to Kapy Notes first'
                : !service.webEnabled
                ? 'Off'
                : service.webConnected
                ? 'On. They reach your notes while Kapy Notes is open on '
                      '$_computer'
                : 'Connecting…',
            value: on,
            onChanged: service.webAvailable
                ? (on) => unawaited(service.setWebEnabled(on))
                : null,
          ),
          if (on)
            SettingsRow(
              key: const ValueKey('mcp-web-address'),
              title: 'Address',
              subtitle: address,
              trailing: SettingsRowButton(
                key: const ValueKey('mcp-web-copy'),
                label: 'Copy',
                onPressed: () =>
                    unawaited(Clipboard.setData(ClipboardData(text: address))),
              ),
            ),
          if (on)
            for (final grant in service.webGrants)
              SettingsRow(
                key: ValueKey('mcp-web-${grant.id}'),
                title: grant.client,
                subtitle: switch (grant.lastUsedAt) {
                  final used? => '${grant.host} · used ${_ago(used)}',
                  null => '${grant.host} · not used yet',
                },
                trailing: Builder(
                  builder: (context) {
                    final level = McpLevel.named(grant.level)!;
                    return SettingsMenuButton(
                      key: ValueKey('mcp-level-web-${grant.id}'),
                      label: level.label,
                      onPressed: () => unawaited(
                        _levelMenu(
                          context,
                          key: 'web-${grant.id}',
                          current: level,
                          onLevel: (level) =>
                              service.setWebLevel(grant.id, level),
                          onRevoke: () => service.revokeWeb(grant.id),
                        ),
                      ),
                    );
                  },
                ),
              ),
        ],
      ),
      if (on)
        const SettingsNote(
          'In ChatGPT, Claude or Grok, add a connector with this address, then '
          'sign in with your Kapy Notes email. Kapy Notes needs to be open '
          'when you ask, here or on another computer where this switch is on.',
        ),
      if (on && problem != null) SettingsNote(problem),
    ];
  }

  static String _idle(McpClientKind kind) => switch (kind) {
    McpClientKind.claudeCode => 'Paste one command in Terminal',
    McpClientKind.cursor => 'Opens Cursor to confirm',
    McpClientKind.claudeDesktop => 'Installs as a Claude extension',
    McpClientKind.codex => 'Paste into Codex’s config file',
    McpClientKind.vsCode => 'Opens VS Code to confirm',
    McpClientKind.other => 'Any other app that can connect on this computer',
  };

  static String _action(McpClientKind kind) => switch (kind) {
    McpClientKind.claudeCode => 'Copy command',
    McpClientKind.cursor => 'Add to Cursor',
    McpClientKind.claudeDesktop => 'Add to Claude',
    McpClientKind.codex => 'Copy config',
    McpClientKind.vsCode => 'Add to VS Code',
    McpClientKind.other => 'Copy JSON',
  };

  Future<void> _connect(McpService service, McpClientKind kind) async {
    setState(() => _busy = true);
    try {
      final token = await service.connect(kind);
      final url = service.url;
      if (url == null) return;
      final setup = McpClientSetup(url: url, token: token);
      String? snippet;
      final String hint;
      switch (kind) {
        case McpClientKind.claudeCode:
          snippet = setup.claudeCode;
          hint =
              'Copied. Paste it in Terminal, then ask Claude about your notes';
        case McpClientKind.codex:
          snippet = setup.codex;
          hint = 'Copied. Add it to Codex’s config file, then start Codex';
        case McpClientKind.other:
          snippet = setup.json;
          hint = 'Copied. Add it where that app connects to other apps';
        case McpClientKind.cursor || McpClientKind.vsCode:
          final link = kind == McpClientKind.cursor
              ? setup.cursor
              : setup.vsCode;
          if (await _launch(link)) {
            hint = 'Opened ${kind.label}. Confirm there to finish';
          } else {
            snippet = setup.json;
            hint = '${kind.label} didn’t open, so its JSON is copied instead';
          }
        case McpClientKind.claudeDesktop:
          final file = await service.writeClaudeExtension(
            setup.claudeExtension(version: '1.0.0'),
          );
          if (await _launch(Uri.file(file.path))) {
            hint = 'Claude opens to install it';
          } else {
            service.discardClaudeExtension();
            await service.revoke(kind);
            hint = 'Claude didn’t open. Install Claude, then try again';
          }
      }
      if (snippet != null) {
        await Clipboard.setData(ClipboardData(text: snippet));
      }
      if (!mounted) return;
      setState(() {
        _open = kind;
        _snippet = snippet;
        _token = token;
        _hint = hint;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  static Future<bool> _launch(Uri uri) async {
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  static String _ago(DateTime at) {
    final elapsed = DateTime.now().difference(at);
    if (elapsed.inMinutes < 1) return 'just now';
    if (elapsed.inHours < 1) return '${elapsed.inMinutes} min ago';
    if (elapsed.inDays < 1) return '${elapsed.inHours} h ago';
    return '${elapsed.inDays} d ago';
  }
}

/// A config as it was copied, with its token cut short on screen.
class _Well extends StatelessWidget {
  const _Well({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
      decoration: BoxDecoration(
        color: palette.wellBackground,
        border: Border.all(color: palette.controlBorder),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontFamily: AppFonts.mono,
          fontSize: 11,
          height: 1.5,
          color: palette.textPrimary,
        ),
      ),
    );
  }
}

class _ActivityRow extends StatelessWidget {
  const _ActivityRow({required this.entry, this.onUndo});

  final McpActivity entry;
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 104,
            child: Text(
              entry.app,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: AppWeight.font(AppWeight.regular),
                fontVariations: AppWeight.wght(AppWeight.regular, size: 12.5),
                color: palette.textPrimary,
              ),
            ),
          ),
          if (entry.refused)
            Padding(
              padding: const EdgeInsets.only(top: 5, right: 6),
              child: Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: palette.clay,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          Expanded(
            child: Text(
              entry.text,
              style: TextStyle(fontSize: 12.5, color: palette.textDescription),
            ),
          ),
          if (onUndo != null)
            TextButton(
              onPressed: onUndo,
              style: TextButton.styleFrom(
                minimumSize: Size.zero,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: palette.textPrimary,
              ),
              child: const Text('Undo', style: TextStyle(fontSize: 12)),
            ),
          const SizedBox(width: 10),
          Text(
            _McpPaneState._ago(entry.at),
            style: TextStyle(fontSize: 11.5, color: palette.textTertiary),
          ),
        ],
      ),
    );
  }
}
