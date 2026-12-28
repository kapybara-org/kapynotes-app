import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../data/shortcut_prefs.dart';

/// The menus on the Mac's menu bar that Flutter keeps (MenuBar in
/// macos/Runner/MenuBar.swift): File, the top of View, Note, and Keep on
/// Top in Window.
enum MacMenuName { file, view, note, window }

/// One command on the Mac's menu bar.
class MacMenuItem {
  const MacMenuItem(
    this.id,
    this.title, {
    this.keys,
    this.onChoose,
    this.checked,
  });

  /// The name the Mac side knows it by, the same in every update.
  final String id;
  final String title;

  /// The action whose keys from Settings it shows; none shows no keys.
  final ShortcutAction? keys;

  /// What choosing it does; null greys it.
  final VoidCallback? onChoose;

  /// Whether it is ticked, for a command that is on or off; null never ticks.
  final bool? checked;
}

/// A label from the app's own menus as a Mac menu names it: in title case,
/// with the short words between other words left small.
String macMenuTitle(String label) {
  final words = label.split(' ');
  return [
    for (final (index, word) in words.indexed)
      index > 0 &&
              index < words.length - 1 &&
              _smallWords.contains(word.toLowerCase())
          ? word
          : word.isEmpty
          ? word
          : word[0].toUpperCase() + word.substring(1),
  ].join(' ');
}

const _smallWords = {
  'a',
  'an',
  'and',
  'as',
  'at',
  'by',
  'for',
  'in',
  'of',
  'on',
  'or',
  'the',
  'to',
};

/// Keeps the Mac's menu bar in step with what the window can do now and the
/// keys Settings gives each command. Each menu's items, in their groups, go
/// to the Mac side as "update" whenever any of them changes, and a click
/// comes back as "choose".
class MacMenuBar extends StatefulWidget {
  const MacMenuBar({
    super.key,
    required this.shortcuts,
    required this.menus,
    required this.child,
  });

  static const MethodChannel channel = MethodChannel('kapynotes/menu_bar');

  final ShortcutPrefs shortcuts;

  /// Each menu's groups of items, in order; a line goes between groups.
  final Map<MacMenuName, List<List<MacMenuItem>>> menus;
  final Widget child;

  @override
  State<MacMenuBar> createState() => _MacMenuBarState();
}

class _MacMenuBarState extends State<MacMenuBar> {
  Map<String, Object?>? _sent;

  @override
  void initState() {
    super.initState();
    MacMenuBar.channel.setMethodCallHandler(_choose);
    _send();
  }

  @override
  void didUpdateWidget(MacMenuBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _send();
  }

  @override
  void dispose() {
    MacMenuBar.channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _choose(MethodCall call) async {
    if (call.method != 'choose') return;
    for (final groups in widget.menus.values) {
      for (final group in groups) {
        for (final item in group) {
          if (item.id == call.arguments) item.onChoose?.call();
        }
      }
    }
  }

  void _send() {
    final menus = {
      for (final MapEntry(key: name, value: groups) in widget.menus.entries)
        name.name: [
          for (final group in groups)
            if (group.isNotEmpty)
              [
                for (final item in group)
                  {
                    'id': item.id,
                    'title': item.title,
                    'enabled': item.onChoose != null,
                    'checked': ?item.checked,
                    ...?_keys(switch (item.keys) {
                      final action? => widget.shortcuts.bindingFor(action),
                      null => null,
                    }),
                  },
              ],
        ],
    };
    if (_sent != null && _sent.toString() == menus.toString()) return;
    _sent = menus;
    MacMenuBar.channel.invokeMethod<void>('update', menus).catchError((_) {});
  }

  /// A binding as AppKit's key equivalent: one character and its modifiers.
  /// Delete and Forward Delete show as ⌫ and ⌦; other keys with no
  /// character, such as the arrows, show nothing in the menu.
  static Map<String, Object?>? _keys(ShortcutBinding? binding) {
    if (binding == null) return null;
    final label = binding.logicalKey.keyLabel;
    final key = switch (binding.logicalKey) {
      LogicalKeyboardKey.backspace => '\u{8}',
      LogicalKeyboardKey.delete => '\u{F728}',
      _ when label.length == 1 => label.toLowerCase(),
      _ => null,
    };
    if (key == null) return null;
    return {
      'key': key,
      'meta': binding.meta,
      'shift': binding.shift,
      'alt': binding.alt,
      'control': binding.control,
    };
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
