import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/keyring.dart';
import '../core/platform.dart';
import '../core/theme.dart';
import '../sync/config.dart';
import '../core/toast.dart';
import '../sync/mcp_web_api.dart' show McpReadWrite, McpWebGrant;
import '../mcp/mcp_clients.dart';
import '../mcp/mcp_service.dart';
import '../mcp/mcp_tools.dart';
import 'context_menu.dart';
import 'read_anytime_sheet.dart';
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

const String _appsHeading = 'Apps that can use your notes';

const String _connectElsewhere =
    'Assistants connect through Kapy Notes on your Mac, Windows PC or Linux '
    'computer';

String get _computer => AppPlatform.isWindows
    ? 'this PC'
    : AppPlatform.isLinux
    ? 'this computer'
    : 'this Mac';

/// Where Kapy Notes stays open while an assistant asks.
String get _staysOpen => AppPlatform.isLinux
    ? 'Kapy Notes needs to be running.'
    : 'Kapy Notes needs to be open; it can stay in the '
          '${AppPlatform.isWindows ? 'notification area' : 'menu bar'}.';

/// The apps Connected apps lists: Claude Desktop is not on Linux, and the
/// Mac App Store's copy offers neither Claude Code nor Codex.
Iterable<McpClientKind> get _clientKinds => [
  for (final kind in McpClientKind.values)
    if ((kind != McpClientKind.claudeDesktop || !AppPlatform.isLinux) &&
        (!_codingTool(kind) || !AppPlatform.isMacAppStore))
      kind,
];

bool _codingTool(McpClientKind kind) =>
    kind == McpClientKind.claudeCode || kind == McpClientKind.codex;

/// What settings search finds in Connected apps: the switches, each app, and
/// Recent changes. The words people use for them lead there too:
/// "assistants", "AI", the apps by name, and every name these rows had.
List<SettingsSearchEntry<SettingsSection>> mcpSearchEntries(
  McpService? service,
) {
  final apps = [
    'Claude',
    if (!AppPlatform.isMacAppStore) 'Claude Code',
    'Claude Desktop',
    'Cursor',
    if (!AppPlatform.isMacAppStore) 'Codex',
    'VS Code',
  ];
  final words = ['assistants', 'AI', 'MCP', 'model context protocol', ...apps];
  SettingsSearchEntry<SettingsSection> entry(
    String title, {
    String? target,
    String group = _appsHeading,
    String? description,
    String? value,
    List<String>? keywords,
  }) => SettingsSearchEntry(
    section: SettingsSection.connectedApps,
    sectionLabel: SettingsSection.connectedApps.label,
    title: title,
    icon: SettingsSection.connectedApps.icon,
    target: target,
    group: group,
    description: description,
    value: value,
    keywords: keywords ?? words,
  );
  if (service == null) {
    return [
      entry(
        _appsHeading,
        target: 'mcp-apps',
        description: _connectElsewhere,
        keywords: ['AI assistants', 'AI apps', ...words],
      ),
    ];
  }
  const connect = [
    'assistants',
    'AI',
    'MCP',
    'connect an app',
    'connect',
    'add',
    'copy setup',
    'token',
    'remove',
    'revoke',
    'read only',
    'allow changes',
    'permission',
    'undo',
  ];
  return [
    if (AppPlatform.isDesktop) ...[
      entry(
        'Let apps use your notes',
        target: 'mcp-enabled',
        group: 'On $_computer',
        value: service.enabled ? 'On' : 'Off',
        keywords: ['Let assistants use Kapy Notes', 'AI apps', ...words],
      ),
      for (final kind in _clientKinds)
        entry(
          kind.label,
          target: 'mcp-app-${kind.name}',
          value: service.connections[kind] == null ? null : 'Connected',
          keywords: [
            ...connect,
            if (kind == McpClientKind.other) 'another app',
            ...apps,
          ],
        ),
    ],
    entry(
      'Let assistants on the web use your notes',
      target: 'mcp-web-enabled',
      group: 'On the web',
      value: service.webEnabled && service.webAvailable ? 'On' : 'Off',
      keywords: [
        'Assistants on the web',
        'Let assistants on the web use Kapy Notes',
        'ChatGPT',
        'Grok',
        'connector',
        'Read when no device is open',
        'read anytime',
        'always on',
        ...words,
      ],
    ),
    if (service.activity.isNotEmpty)
      entry(
        'Recent changes',
        target: 'mcp-changes',
        group: 'Recent changes',
        keywords: ['undo', 'what apps changed', ...words],
      ),
  ];
}

/// Settings › Connected apps: the switch for apps on this computer, each app
/// that can connect, the assistants on the web, and what the apps did. A
/// phone has only the assistants on the web and what they did.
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
          SettingsLabel(_appsHeading),
          SettingsNote('$_connectElsewhere.'),
        ],
      );
    }
    final activity = service.activity;
    final gap = SizedBox(height: SettingsMetrics.groupGap);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (AppPlatform.isDesktop) ..._local(service, gap),
        ..._web(service),
        if (activity.isNotEmpty) ...[
          gap,
          SettingsLabel(
            'Recent changes',
            key: const ValueKey('mcp-changes'),
            action: SettingsLabelAction(
              key: const ValueKey('mcp-clear-activity'),
              label: 'Clear',
              onPressed: service.clearActivity,
            ),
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

  /// Apps on this computer: the switch, and each app that can connect.
  List<Widget> _local(McpService service, Widget gap) => [
    SettingsLabel('On $_computer'),
    SettingsGroup(
      children: [
        SettingsToggleRow(
          key: const ValueKey('mcp-enabled'),
          title: 'Let apps use your notes',
          value: service.enabled,
          onChanged: (on) => unawaited(service.setEnabled(on)),
        ),
      ],
    ),
    SettingsNote(_status(service)),
    gap,
    const SettingsLabel(_appsHeading, key: ValueKey('mcp-connect')),
    if (!KeyringStatus.instance.available)
      const SettingsNote(KeyringNotice.connect),
    SettingsGroup(
      children: [for (final kind in _clientKinds) _clientRow(service, kind)],
    ),
    const SettingsNote(
      'Each app can read your notes, or read and change them. Remove one '
      'from its menu.',
    ),
    gap,
  ];

  /// The footer under the switch: what is wrong, or what it is for.
  String _status(McpService service) {
    if (service.problem case final problem?) return problem;
    if (service.moved) {
      return 'Moved, because the old spot was taken. Connect your apps again.';
    }
    return '${service.enabled ? '' : 'Off, so apps on $_computer can’t reach '
              'your notes. '}Hidden notes never reach them. $_staysOpen';
  }

  Widget _clientRow(McpService service, McpClientKind kind) {
    final connection = service.connections[kind];
    final open = _open == kind;
    final snippet = open ? _snippet : null;
    final used = connection?.lastUsedAt;
    final Widget trailing;
    if (open && snippet != null) {
      trailing = SettingsRowButton(
        label: 'Copy again',
        prominent: true,
        onPressed: () =>
            unawaited(Clipboard.setData(ClipboardData(text: snippet))),
      );
    } else if (connection != null && !open) {
      trailing = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SettingsValue(
            used == null ? 'Waiting to connect' : 'Used ${_ago(used)}',
            chevron: false,
          ),
          const SizedBox(width: 14),
          Builder(
            builder: (context) => SettingsMenuButton(
              key: ValueKey('mcp-level-${kind.name}'),
              label: connection.level.label,
              onPressed: () => unawaited(
                _levelMenu(
                  context,
                  key: kind.name,
                  current: connection.level,
                  onLevel: (level) => service.setLevel(kind, level),
                  onRemove: () => service.revoke(kind),
                ),
              ),
            ),
          ),
        ],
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
    return KeyedSubtree(
      key: ValueKey('mcp-app-${kind.name}'),
      child: SettingsRow(
        title: kind.label,
        subtitle: open ? _hint : null,
        trailing: trailing,
        below: snippet == null
            ? null
            : _Well(text: McpClientSetup.masked(snippet, _token!)),
      ),
    );
  }

  /// What an app may do, and Remove, under its button.
  Future<void> _levelMenu(
    BuildContext context, {
    required String key,
    required McpLevel current,
    required FutureOr<void> Function(McpLevel level) onLevel,
    required Future<void> Function() onRemove,
    Future<void> Function()? onReadAnytime,
    Future<void> Function()? onStopReading,
  }) async {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    PopupMenuItem<String> item(KapyMenuAction action) => PopupMenuItem(
      key: ValueKey('mcp-$key-${action.value}'),
      value: action.value,
      height: AppControlMetrics.menuRow(),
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
        if (onReadAnytime != null) ...[
          const PopupMenuDivider(height: 9),
          item(
            const KapyMenuAction(
              value: 'read-anytime',
              label: 'Read when no device is open…',
              icon: KapyIcons.scheduleRounded,
            ),
          ),
          if (onStopReading != null)
            item(
              const KapyMenuAction(
                value: 'stop-reading',
                label: 'Stop reading when no device is open',
                icon: KapyIcons.cancelRounded,
              ),
            ),
        ],
        const PopupMenuDivider(height: 9),
        item(
          const KapyMenuAction(
            value: 'remove',
            label: 'Remove',
            icon: KapyIcons.deleteOutlined,
            destructive: true,
          ),
        ),
      ],
    );
    try {
      if (choice == 'remove') return await onRemove();
      if (choice == 'read-anytime') return await onReadAnytime?.call();
      if (choice == 'stop-reading') return await onStopReading?.call();
      if (McpLevel.named(choice) case final level? when level != current) {
        await onLevel(level);
      }
    } catch (_) {
      if (mounted) setState(() => _webError = _unreachable);
    }
  }

  /// Which folders [grant] may read while no device is open, chosen on the
  /// sheet; the copy is made and kept by the service.
  Future<void> _readAnytime(McpService service, McpWebGrant grant) async {
    final chosen = await showReadAnytimeSheet(
      context,
      client: grant.client,
      folders: service.readAnytimeChoices,
      chosen: service.readAnytimeFolders(grant.id) ?? const {},
    );
    if (chosen == null || chosen.isEmpty || !mounted) return;
    try {
      final result = await service.allowReadAnytime(grant.id, chosen);
      if (!mounted) return;
      setState(
        () => _webError = switch (result) {
          McpReadWrite.done => null,
          McpReadWrite.tooBig => _tooBig,
          McpReadWrite.gone || McpReadWrite.stale => _unreachable,
        },
      );
    } on StateError {
      if (mounted) setState(() => _webError = _locked);
    }
  }

  Future<void> _stopReading(McpService service, McpWebGrant grant) async {
    await service.stopReadAnytime(grant.id);
    if (mounted) {
      Toast.show(
        context,
        'Copy deleted. ${grant.client} reads only while Kapy Notes is open.',
      );
    }
  }

  static const String _tooBig =
      'Those notebooks hold too much to keep a copy of. Choose fewer.';
  static const String _locked =
      'Enter your encryption passphrase on this device first.';

  /// What a connection reads at any time, once it does.
  String? _reads(McpService service, McpWebGrant grant) {
    if (service.readAnytimeTooBig(grant.id)) {
      return 'Too much to copy. Choose fewer notebooks';
    }
    if (grant.readAnytime == null) return null;
    final count = service.readAnytimeFolders(grant.id)?.length;
    return switch (count) {
      null => 'Reads notebooks anytime',
      1 => 'Reads 1 notebook anytime',
      final n => 'Reads $n notebooks anytime',
    };
  }

  String _used(McpWebGrant grant) => switch (grant.lastUsedAt) {
    final used? => 'Used ${_ago(used)}',
    null => 'Not used yet',
  };

  static const String _unreachable =
      'Couldn’t reach Kapy Notes to change that. Try again later.';

  /// The assistants on the web: the switch, the address to give them, and
  /// each one let in.
  List<Widget> _web(McpService service) {
    final address = Uri.parse(kApiBaseUrl).resolve('mcp').toString();
    final on = service.webEnabled && service.webAvailable;
    final problem = _webError ?? service.webProblem;
    return [
      const SettingsLabel('On the web', key: ValueKey('mcp-web')),
      SettingsGroup(
        children: [
          SettingsToggleRow(
            key: const ValueKey('mcp-web-enabled'),
            title: 'Let assistants on the web use your notes',
            subtitle: !service.webAvailable
                ? 'Sign in to Kapy Notes first'
                : !on || service.webConnected
                ? null
                : service.webRetrying
                ? 'Couldn’t reach Kapy Notes. Trying again…'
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
                subtitle: AppPlatform.isDesktop
                    ? [grant.host, ?_reads(service, grant)].join('\n')
                    : '${grant.host}\n${_reads(service, grant) ?? _used(grant)}',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (AppPlatform.isDesktop) ...[
                      SettingsValue(_used(grant), chevron: false),
                      const SizedBox(width: 14),
                    ],
                    Builder(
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
                              onRemove: () => service.revokeWeb(grant.id),
                              onReadAnytime: service.readAnytimeOffered(grant)
                                  ? () => _readAnytime(service, grant)
                                  : null,
                              onStopReading: grant.readAnytime == null
                                  ? null
                                  : () => _stopReading(service, grant),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
        ],
      ),
      SettingsNote(
        on
            ? 'In ChatGPT, Claude or Grok, add a connector with this address, '
                  'then sign in with your Kapy Notes email. To read your '
                  'notes, they need Kapy Notes open on a device where this '
                  'switch is on, except notebooks you’ve let an assistant read '
                  'at any time. When it isn’t open, changes they ask for wait '
                  'until it opens.'
            : 'ChatGPT, Claude, Grok and others in a browser. They reach your '
                  'notes while Kapy Notes is open.',
      ),
      if (on && problem != null) SettingsNote(problem),
    ];
  }

  static String _action(McpClientKind kind) => switch (kind) {
    McpClientKind.cursor ||
    McpClientKind.claudeDesktop ||
    McpClientKind.vsCode => 'Add',
    McpClientKind.claudeCode ||
    McpClientKind.codex ||
    McpClientKind.other => 'Copy setup',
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

/// One thing an app changed: who and what, how long ago, and Undo while it
/// can be taken back.
class _ActivityRow extends StatelessWidget {
  const _ActivityRow({required this.entry, this.onUndo});

  final McpActivity entry;
  final VoidCallback? onUndo;

  static String _lowerFirst(String text) =>
      text.isEmpty ? text : text[0].toLowerCase() + text.substring(1);

  static String _since(DateTime at) {
    final elapsed = DateTime.now().difference(at);
    if (elapsed.inMinutes < 1) return 'now';
    if (elapsed.inHours < 1) return '${elapsed.inMinutes} min';
    if (elapsed.inDays < 1) return '${elapsed.inHours} hr';
    return '${elapsed.inDays} d';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return SettingsRow(
      title: '${entry.app} ${_lowerFirst(entry.text)}',
      leading: entry.refused
          ? Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: palette.clay,
                shape: BoxShape.circle,
              ),
            )
          : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SettingsValue(_since(entry.at), chevron: false),
          if (onUndo != null) ...[
            const SizedBox(width: 14),
            SettingsRowButton(label: 'Undo', onPressed: onUndo),
          ],
        ],
      ),
    );
  }
}
