import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../data/shortcut_prefs.dart';

/// The Mac menu bar's File menu (macos/Runner/FileMenu.swift), kept in step
/// with what the window can do now and the keys Settings gives each command.
class MacFileMenu extends StatefulWidget {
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
  State<MacFileMenu> createState() => _MacFileMenuState();
}

class _MacFileMenuState extends State<MacFileMenu> {
  List<Map<String, Object?>>? _sent;

  @override
  void initState() {
    super.initState();
    MacFileMenu.channel.setMethodCallHandler(_choose);
    _send();
  }

  @override
  void didUpdateWidget(MacFileMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    _send();
  }

  @override
  void dispose() {
    MacFileMenu.channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _choose(MethodCall call) async {
    if (call.method != 'choose') return;
    for (final MapEntry(key: action, value: id) in MacFileMenu.items.entries) {
      if (id == call.arguments) widget.commands[action]?.call();
    }
  }

  void _send() {
    final entries = [
      for (final MapEntry(key: action, value: id) in MacFileMenu.items.entries)
        {
          'id': id,
          'enabled': widget.commands[action] != null,
          ...?_keys(widget.shortcuts.bindingFor(action)),
        },
    ];
    if (_sent != null &&
        listEquals(_sent!.map(_flat).toList(), entries.map(_flat).toList())) {
      return;
    }
    _sent = entries;
    MacFileMenu.channel
        .invokeMethod<void>('update', entries)
        .catchError((_) {});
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
