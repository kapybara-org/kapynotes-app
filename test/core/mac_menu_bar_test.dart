import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/mac_menu_bar.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';

import '../app_test.dart' show MemoryStore;

typedef _Menus = Map<Object?, Object?>;

void main() {
  setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  /// The menu bar as the Mac side sees it: every update it is sent.
  List<_Menus> menuBar(WidgetTester tester) {
    final updates = <_Menus>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      MacMenuBar.channel,
      (call) async {
        if (call.method == 'update') updates.add(call.arguments as Map);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MacMenuBar.channel,
        null,
      ),
    );
    return updates;
  }

  /// One menu's groups, each a list of its items.
  List<List<Map<Object?, Object?>>> groupsOf(_Menus menus, MacMenuName name) =>
      [
        for (final group in menus[name.name]! as List)
          [for (final item in group as List) item as Map],
      ];

  Future<void> choose(WidgetTester tester, String id) =>
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        MacMenuBar.channel.name,
        MacMenuBar.channel.codec.encodeMethodCall(MethodCall('choose', id)),
        (_) {},
      );

  Widget bar(
    ShortcutPrefs shortcuts,
    Map<MacMenuName, List<List<MacMenuItem>>> menus,
  ) => MacMenuBar(shortcuts: shortcuts, menus: menus, child: const SizedBox());

  testWidgets('sends each menu in its groups and order, each item with its '
      'title and keys, and greys what the window cannot do now', (
    tester,
  ) async {
    final updates = menuBar(tester);
    final shortcuts = ShortcutPrefs(MemoryStore());
    void run() {}
    await tester.pumpWidget(
      bar(shortcuts, {
        MacMenuName.file: [
          [
            MacMenuItem(
              'newNote',
              'New Note',
              keys: ShortcutAction.newNote,
              onChoose: run,
            ),
          ],
          [
            const MacMenuItem(
              'reopenTab',
              'Reopen Closed Tab',
              keys: ShortcutAction.reopenTab,
            ),
            MacMenuItem(
              'importNotes',
              'Import…',
              keys: ShortcutAction.importNotes,
              onChoose: run,
            ),
            MacMenuItem(
              'printNote',
              'Print…',
              keys: ShortcutAction.printNote,
              onChoose: run,
            ),
          ],
        ],
        MacMenuName.note: [
          [MacMenuItem('pin', 'Pin Note', onChoose: run)],
        ],
      }),
    );

    final menus = updates.single;
    expect(menus.keys, ['file', 'note']);
    final file = groupsOf(menus, MacMenuName.file);
    expect(file.map((group) => group.map((item) => item['id'])), [
      ['newNote'],
      ['reopenTab', 'importNotes', 'printNote'],
    ]);
    expect(file.first.single['key'], 'n');
    expect(file.last[0]['enabled'], isFalse);
    expect(file.last[1], {
      'id': 'importNotes',
      'title': 'Import…',
      'enabled': true,
    });
    expect(file.last[2], {
      'id': 'printNote',
      'title': 'Print…',
      'enabled': true,
      'key': 'p',
      'meta': true,
      'shift': false,
      'alt': false,
      'control': false,
    });
    expect(groupsOf(menus, MacMenuName.note), [
      [
        {'id': 'pin', 'title': 'Pin Note', 'enabled': true},
      ],
    ]);
  });

  testWidgets('leaves out a group with nothing in it, so no line shows for '
      'it', (tester) async {
    final updates = menuBar(tester);
    await tester.pumpWidget(
      bar(ShortcutPrefs(MemoryStore()), {
        MacMenuName.view: [
          const [MacMenuItem('a', 'A')],
          const [],
          const [MacMenuItem('b', 'B')],
        ],
      }),
    );
    expect(groupsOf(updates.single, MacMenuName.view), [
      [
        {'id': 'a', 'title': 'A', 'enabled': false},
      ],
      [
        {'id': 'b', 'title': 'B', 'enabled': false},
      ],
    ]);
  });

  testWidgets('a shortcut cleared in Settings leaves its item with no keys, '
      'and a changed one shows its new keys', (tester) async {
    final updates = menuBar(tester);
    final shortcuts = ShortcutPrefs(MemoryStore())
      ..clear(ShortcutAction.printNote);
    Widget print() => bar(shortcuts, {
      MacMenuName.file: [
        [
          MacMenuItem(
            'printNote',
            'Print…',
            keys: ShortcutAction.printNote,
            onChoose: () {},
          ),
        ],
      ],
    });
    await tester.pumpWidget(print());
    expect(groupsOf(updates.single, MacMenuName.file).single.single, {
      'id': 'printNote',
      'title': 'Print…',
      'enabled': true,
    });

    shortcuts.update(
      ShortcutAction.printNote,
      const ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyR,
        physicalKey: PhysicalKeyboardKey.keyR,
        meta: true,
        alt: true,
      ),
    );
    await tester.pumpWidget(print());
    expect(groupsOf(updates.last, MacMenuName.file).single.single, {
      'id': 'printNote',
      'title': 'Print…',
      'enabled': true,
      'key': 'r',
      'meta': true,
      'shift': false,
      'alt': true,
      'control': false,
    });
  });

  testWidgets('Delete and Forward Delete show as the Mac draws them, and '
      'a key with no character shows nothing', (tester) async {
    final updates = menuBar(tester);
    final shortcuts = ShortcutPrefs(MemoryStore())
      ..update(
        ShortcutAction.deleteNote,
        const ShortcutBinding(
          logicalKey: LogicalKeyboardKey.backspace,
          physicalKey: PhysicalKeyboardKey.backspace,
          meta: true,
        ),
      )
      ..update(
        ShortcutAction.printNote,
        const ShortcutBinding(
          logicalKey: LogicalKeyboardKey.delete,
          physicalKey: PhysicalKeyboardKey.delete,
        ),
      )
      ..update(
        ShortcutAction.exportNote,
        const ShortcutBinding(
          logicalKey: LogicalKeyboardKey.arrowUp,
          physicalKey: PhysicalKeyboardKey.arrowUp,
          meta: true,
        ),
      );
    await tester.pumpWidget(
      bar(shortcuts, {
        MacMenuName.note: [
          const [
            MacMenuItem('archive', 'Archive', keys: ShortcutAction.deleteNote),
            MacMenuItem('print', 'Print', keys: ShortcutAction.printNote),
            MacMenuItem('export', 'Export', keys: ShortcutAction.exportNote),
          ],
        ],
      }),
    );
    final items = groupsOf(updates.single, MacMenuName.note).single;
    expect(items[0]['key'], '\u{8}');
    expect(items[0]['meta'], isTrue);
    expect(items[1]['key'], '\u{F728}');
    expect(items[2].containsKey('key'), isFalse);
  });

  testWidgets('choosing an item runs its command, in any menu, and a '
      'greyed one nothing', (tester) async {
    menuBar(tester);
    final chosen = <String>[];
    await tester.pumpWidget(
      bar(ShortcutPrefs(MemoryStore()), {
        MacMenuName.file: [
          [
            MacMenuItem(
              'newNote',
              'New Note',
              onChoose: () => chosen.add('new'),
            ),
            const MacMenuItem('closeTab', 'Close Tab'),
          ],
        ],
        MacMenuName.view: [
          [
            MacMenuItem(
              'focusMode',
              'Focus Mode',
              onChoose: () => chosen.add('focus'),
            ),
          ],
        ],
        MacMenuName.window: [
          [
            MacMenuItem(
              'toggleAlwaysOnTop',
              'Keep on Top',
              onChoose: () => chosen.add('on top'),
            ),
          ],
        ],
      }),
    );

    await choose(tester, 'toggleAlwaysOnTop');
    await choose(tester, 'closeTab');
    await choose(tester, 'focusMode');
    await choose(tester, 'newNote');
    await choose(tester, 'nothing');
    expect(chosen, ['on top', 'focus', 'new']);
  });

  testWidgets('a tick and a Show or Hide title follow what is on', (
    tester,
  ) async {
    final updates = menuBar(tester);
    final shortcuts = ShortcutPrefs(MemoryStore());
    void toggle() {}
    Widget view({required bool listShown, required bool focusMode}) =>
        bar(shortcuts, {
          MacMenuName.view: [
            [
              MacMenuItem(
                'toggleSidebar',
                listShown ? 'Hide Notes List' : 'Show Notes List',
                keys: ShortcutAction.toggleSidebar,
                onChoose: toggle,
              ),
              MacMenuItem(
                'focusMode',
                'Focus Mode',
                keys: ShortcutAction.focusMode,
                onChoose: toggle,
                checked: focusMode,
              ),
            ],
          ],
        });
    await tester.pumpWidget(view(listShown: true, focusMode: false));
    expect(groupsOf(updates.single, MacMenuName.view).single, [
      {
        'id': 'toggleSidebar',
        'title': 'Hide Notes List',
        'enabled': true,
        'key': 's',
        'meta': true,
        'shift': false,
        'alt': false,
        'control': false,
      },
      {
        'id': 'focusMode',
        'title': 'Focus Mode',
        'enabled': true,
        'checked': false,
        'key': 's',
        'meta': true,
        'shift': true,
        'alt': false,
        'control': false,
      },
    ]);

    await tester.pumpWidget(view(listShown: false, focusMode: true));
    expect(updates, hasLength(2));
    final items = groupsOf(updates.last, MacMenuName.view).single;
    expect(items.first['title'], 'Show Notes List');
    expect(items.last['checked'], isTrue);
  });

  testWidgets('sends again only when something in the menu changed', (
    tester,
  ) async {
    final updates = menuBar(tester);
    final shortcuts = ShortcutPrefs(MemoryStore());
    void onPrint() {}
    Widget print(VoidCallback? onChoose) => bar(shortcuts, {
      MacMenuName.file: [
        [
          MacMenuItem(
            'printNote',
            'Print…',
            keys: ShortcutAction.printNote,
            onChoose: onChoose,
          ),
        ],
      ],
    });
    await tester.pumpWidget(print(onPrint));
    await tester.pumpWidget(print(() {}));
    expect(updates, hasLength(1));

    await tester.pumpWidget(print(null));
    expect(updates, hasLength(2));
    expect(
      groupsOf(updates.last, MacMenuName.file).single.single['enabled'],
      isFalse,
    );
  });

  test("names a line from the app's menus in a Mac's title case", () {
    expect(macMenuTitle('Pin note'), 'Pin Note');
    expect(macMenuTitle('Move to notebook…'), 'Move to Notebook…');
    expect(macMenuTitle('Move to another day'), 'Move to Another Day');
    expect(macMenuTitle('Move to Hidden Notes'), 'Move to Hidden Notes');
    expect(macMenuTitle('Remind me…'), 'Remind Me…');
    expect(macMenuTitle('Put back'), 'Put Back');
    expect(macMenuTitle('Delete now…'), 'Delete Now…');
    expect(macMenuTitle('Hide calculations'), 'Hide Calculations');
  });
}
