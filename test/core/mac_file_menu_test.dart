import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/mac_file_menu.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';

import '../app_test.dart' show MemoryStore;

void main() {
  setUp(() => AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS);
  tearDown(() => AppPlatform.debugTargetPlatformOverride = null);

  /// The File menu as the Mac side sees it: every list of items it is sent.
  List<List<Map<Object?, Object?>>> menuBar(WidgetTester tester) {
    final updates = <List<Map<Object?, Object?>>>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      MacFileMenu.channel,
      (call) async {
        if (call.method == 'update') {
          updates.add([for (final item in call.arguments as List) item as Map]);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MacFileMenu.channel,
        null,
      ),
    );
    return updates;
  }

  Future<void> choose(WidgetTester tester, String id) =>
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        MacFileMenu.channel.name,
        MacFileMenu.channel.codec.encodeMethodCall(MethodCall('choose', id)),
        (_) {},
      );

  Widget menu(
    ShortcutPrefs shortcuts,
    Map<ShortcutAction, VoidCallback?> commands,
  ) => MacFileMenu(
    shortcuts: shortcuts,
    commands: commands,
    child: const SizedBox(),
  );

  testWidgets('sends the items in the order a Mac lists them, each with '
      'its keys, and greys what the window cannot do now', (tester) async {
    final updates = menuBar(tester);
    final shortcuts = ShortcutPrefs(MemoryStore());
    await tester.pumpWidget(
      menu(shortcuts, {
        ShortcutAction.newNote: () {},
        ShortcutAction.newDrawing: () {},
        ShortcutAction.closeTab: () {},
        ShortcutAction.reopenTab: null,
        ShortcutAction.importNotes: () {},
        ShortcutAction.printNote: () {},
        ShortcutAction.exportNote: () {},
      }),
    );

    final items = updates.single;
    expect(items.map((item) => item['id']), [
      'newNote',
      'newDrawing',
      'closeTab',
      'reopenTab',
      'importNotes',
      'printNote',
      'exportNote',
    ]);
    expect(items.map((item) => item['enabled']), [
      true,
      true,
      true,
      false,
      true,
      true,
      true,
    ]);
    expect(items[4], {'id': 'importNotes', 'enabled': true});
    expect(items.last, {'id': 'exportNote', 'enabled': true});
    expect(items[5], {
      'id': 'printNote',
      'enabled': true,
      'key': 'p',
      'meta': true,
      'shift': false,
      'alt': false,
      'control': false,
    });
    expect(items.first['key'], 'n');
  });

  testWidgets('a shortcut cleared in Settings leaves its item with no keys', (
    tester,
  ) async {
    final updates = menuBar(tester);
    final shortcuts = ShortcutPrefs(MemoryStore())
      ..clear(ShortcutAction.printNote);
    await tester.pumpWidget(menu(shortcuts, {ShortcutAction.printNote: () {}}));
    expect(updates.single.firstWhere((item) => item['id'] == 'printNote'), {
      'id': 'printNote',
      'enabled': true,
    });
  });

  testWidgets('choosing an item runs its command, and a greyed one nothing', (
    tester,
  ) async {
    menuBar(tester);
    final chosen = <String>[];
    await tester.pumpWidget(
      menu(ShortcutPrefs(MemoryStore()), {
        ShortcutAction.newNote: () => chosen.add('new note'),
        ShortcutAction.printNote: () => chosen.add('print'),
        ShortcutAction.importNotes: () => chosen.add('import'),
        ShortcutAction.closeTab: null,
      }),
    );

    await choose(tester, 'printNote');
    await choose(tester, 'closeTab');
    await choose(tester, 'importNotes');
    await choose(tester, 'newNote');
    expect(chosen, ['print', 'import', 'new note']);
  });

  testWidgets('sends again only when something in the menu changed', (
    tester,
  ) async {
    final updates = menuBar(tester);
    final shortcuts = ShortcutPrefs(MemoryStore());
    void onPrint() {}
    await tester.pumpWidget(
      menu(shortcuts, {ShortcutAction.printNote: onPrint}),
    );
    await tester.pumpWidget(
      menu(shortcuts, {ShortcutAction.printNote: onPrint}),
    );
    expect(updates, hasLength(1));

    await tester.pumpWidget(menu(shortcuts, {ShortcutAction.printNote: null}));
    expect(updates, hasLength(2));
    expect(updates.last.last['enabled'], isFalse);
  });

  group('the View menu', () {
    List<List<Map<Object?, Object?>>> viewMenu(WidgetTester tester) {
      final updates = <List<Map<Object?, Object?>>>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MacViewMenu.channel,
        (call) async {
          if (call.method == 'update') {
            updates.add([
              for (final item in call.arguments as List) item as Map,
            ]);
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          MacViewMenu.channel,
          null,
        ),
      );
      return updates;
    }

    Widget view(
      ShortcutPrefs shortcuts,
      Map<ShortcutAction, VoidCallback?> commands,
      Set<ShortcutAction> checked,
    ) => MacViewMenu(
      shortcuts: shortcuts,
      commands: commands,
      checked: checked,
      child: const SizedBox(),
    );

    testWidgets('lists the notes list, then Just the note, each with its '
        'keys and a tick while it is on', (tester) async {
      final updates = viewMenu(tester);
      final shortcuts = ShortcutPrefs(MemoryStore());
      void toggle() {}
      await tester.pumpWidget(
        view(
          shortcuts,
          {
            ShortcutAction.toggleSidebar: toggle,
            ShortcutAction.justTheNote: toggle,
          },
          {ShortcutAction.toggleSidebar},
        ),
      );
      expect(updates.single, [
        {
          'id': 'toggleSidebar',
          'enabled': true,
          'checked': true,
          'key': 's',
          'meta': true,
          'shift': false,
          'alt': false,
          'control': false,
        },
        {
          'id': 'justTheNote',
          'enabled': true,
          'checked': false,
          'key': 's',
          'meta': true,
          'shift': true,
          'alt': false,
          'control': false,
        },
      ]);

      await tester.pumpWidget(
        view(
          shortcuts,
          {
            ShortcutAction.toggleSidebar: toggle,
            ShortcutAction.justTheNote: toggle,
          },
          {ShortcutAction.justTheNote},
        ),
      );
      expect(updates, hasLength(2));
      expect(updates.last.map((item) => item['checked']), [false, true]);
    });

    testWidgets('choosing an item runs its command', (tester) async {
      viewMenu(tester);
      final chosen = <String>[];
      await tester.pumpWidget(
        view(ShortcutPrefs(MemoryStore()), {
          ShortcutAction.toggleSidebar: () => chosen.add('list'),
          ShortcutAction.justTheNote: () => chosen.add('note'),
        }, const {}),
      );
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        MacViewMenu.channel.name,
        MacViewMenu.channel.codec.encodeMethodCall(
          const MethodCall('choose', 'justTheNote'),
        ),
        (_) {},
      );
      expect(chosen, ['note']);
    });
  });
}
