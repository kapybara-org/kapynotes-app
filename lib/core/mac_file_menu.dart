import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../data/shortcut_prefs.dart';

/// The Mac menu bar's File menu (macos/Runner/FileMenu.swift), kept in step
/// with what the window can do now and the keys Settings gives each command.
class MacFileMenu extends StatelessWidget {
  const MacFileMenu({
    super.key,
    required this.shortcuts,
    required this.commands,
    required this.child,
  });

  static const MethodChannel channel = MethodChannel('kapynotes/file_menu');

  final ShortcutPrefs shortcuts;

  /// What each item does, by the action whose keys it shows; null greys it.
  final Map<ShortcutAction, VoidCallback?> commands;
  final Widget child;

  /// The items, in the menu's order, by the names the Mac side knows them by.
  static const Map<ShortcutAction, String> items = {
    ShortcutAction.newNote: 'newNote',
    ShortcutAction.newDrawing: 'newDrawing',
    ShortcutAction.closeTab: 'closeTab',
    ShortcutAction.reopenTab: 'reopenTab',
    ShortcutAction.importNotes: 'importNotes',
    ShortcutAction.printNote: 'printNote',
    ShortcutAction.exportNote: 'exportNote',
  };

  @override
  Widget build(BuildContext context) => MacMenu(
    channel: channel,
    items: items,
    shortcuts: shortcuts,
    commands: commands,
    child: child,
  );
}

/// The Mac menu bar's View menu, above its Enter Full Screen (ViewMenu in
/// macos/Runner/FileMenu.swift): Show or Hide Notes List, as Apple's own
/// apps name a pane, and Just the Note with a tick while it is on.
class MacViewMenu extends StatelessWidget {
  const MacViewMenu({
    super.key,
    required this.shortcuts,
    required this.commands,
    required this.listShown,
    required this.justTheNote,
    required this.child,
  });

  static const MethodChannel channel = MethodChannel('kapynotes/view_menu');

  final ShortcutPrefs shortcuts;
  final Map<ShortcutAction, VoidCallback?> commands;

  /// Whether the notes list shows, which the item's title says it hides.
  final bool listShown;

  /// Whether only the note shows, which the menu ticks.
  final bool justTheNote;
  final Widget child;

  static const Map<ShortcutAction, String> items = {
    ShortcutAction.toggleSidebar: 'toggleSidebar',
    ShortcutAction.justTheNote: 'justTheNote',
  };

  @override
  Widget build(BuildContext context) => MacMenu(
    channel: channel,
    items: items,
    shortcuts: shortcuts,
    commands: commands,
    checked: {if (justTheNote) ShortcutAction.justTheNote},
    ticks: const {ShortcutAction.justTheNote},
    titles: {
      ShortcutAction.toggleSidebar: listShown
          ? 'Hide Notes List'
          : 'Show Notes List',
    },
    child: child,
  );
}

/// One of the Mac menu bar's menus that Flutter keeps: each item's keys,
/// whether it can be chosen now and whether it is ticked go to the Mac side
/// as "update" whenever they change, and a click comes back as "choose".
class MacMenu extends StatefulWidget {
  const MacMenu({
    super.key,
    required this.channel,
    required this.items,
    required this.shortcuts,
    required this.commands,
    this.checked = const {},
    this.ticks = const {},
    this.titles = const {},
    required this.child,
  });

  final MethodChannel channel;

  /// The items, in the menu's order, by the names the Mac side knows them by.
  final Map<ShortcutAction, String> items;
  final ShortcutPrefs shortcuts;
  final Map<ShortcutAction, VoidCallback?> commands;

  /// Of the items that tick, those on now.
  final Set<ShortcutAction> checked;

  /// The items that tick while on.
  final Set<ShortcutAction> ticks;

  /// Titles that change with what an item does now, such as Show or Hide.
  final Map<ShortcutAction, String> titles;
  final Widget child;

  @override
  State<MacMenu> createState() => _MacMenuState();
}

class _MacMenuState extends State<MacMenu> {
  List<Map<String, Object?>>? _sent;

  @override
  void initState() {
    super.initState();
    widget.channel.setMethodCallHandler(_choose);
    _send();
  }

  @override
  void didUpdateWidget(MacMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.channel != widget.channel) {
      oldWidget.channel.setMethodCallHandler(null);
      widget.channel.setMethodCallHandler(_choose);
      _sent = null;
    }
    _send();
  }

  @override
  void dispose() {
    widget.channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _choose(MethodCall call) async {
    if (call.method != 'choose') return;
    for (final MapEntry(key: action, value: id) in widget.items.entries) {
      if (id == call.arguments) widget.commands[action]?.call();
    }
  }

  void _send() {
    final entries = [
      for (final MapEntry(key: action, value: id) in widget.items.entries)
        {
          'id': id,
          'enabled': widget.commands[action] != null,
          if (widget.ticks.contains(action))
            'checked': widget.checked.contains(action),
          'title': ?widget.titles[action],
          ...?_keys(widget.shortcuts.bindingFor(action)),
        },
    ];
    if (_sent != null &&
        listEquals(_sent!.map(_flat).toList(), entries.map(_flat).toList())) {
      return;
    }
    _sent = entries;
    widget.channel.invokeMethod<void>('update', entries).catchError((_) {});
  }

  static String _flat(Map<String, Object?> entry) => entry.toString();

  /// A binding as AppKit's key equivalent: one character and its modifiers.
  /// Keys with no character, such as Delete, show nothing in the menu.
  static Map<String, Object?>? _keys(ShortcutBinding? binding) {
    final label = binding?.logicalKey.keyLabel;
    if (binding == null || label == null || label.length != 1) return null;
    return {
      'key': label.toLowerCase(),
      'meta': binding.meta,
      'shift': binding.shift,
      'alt': binding.alt,
      'control': binding.control,
    };
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
