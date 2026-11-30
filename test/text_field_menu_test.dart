import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart';
import 'package:kapy_notes/ui/editor/editor_context_menu.dart';
import 'package:kapy_notes/ui/settings_search.dart';
import 'package:material_ui/material_ui.dart';

/// The fields that are left out: the editor's own text and a table cell, which
/// build their own menus, and Quick Capture's, which has no menu at all and
/// sits in a window with no Overlay to hold one.
const _ownMenus = {
  'lib/ui/editor/note_field.dart',
  'lib/ui/editor/table_cell_editor.dart',
  'lib/ui/instant_capture.dart',
};

final _field = RegExp(
  r'(?<![A-Za-z_.])(TextField|SelectableText|EditableText)\(',
);

/// Every field constructor in [sources] (path to Dart source) whose arguments
/// leave out a contextMenuBuilder, as "path:line: Name".
List<String> fieldsWithStockMenu(Map<String, String> sources) {
  final found = <String>[];
  for (final MapEntry(key: path, value: source) in sources.entries) {
    if (_ownMenus.contains(path)) continue;
    for (final match in _field.allMatches(source)) {
      var depth = 1;
      var end = match.end;
      String? quote;
      while (end < source.length && depth > 0) {
        final char = source[end];
        if (quote != null) {
          if (char == r'\') end++;
          if (char == quote) quote = null;
        } else if (char == "'" || char == '"') {
          quote = char;
        } else if (char == '(') {
          depth++;
        } else if (char == ')') {
          depth--;
        }
        end++;
      }
      if (source.substring(match.end, end).contains('contextMenuBuilder:')) {
        continue;
      }
      final line = '\n'.allMatches(source.substring(0, match.start)).length + 1;
      final name = match.group(1);
      found.add('$path:$line: $name');
    }
  }
  return found;
}

void main() {
  testWidgets("an iPhone's text field keeps the system's own edit menu", (
    tester,
  ) async {
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(supportsShowingSystemContextMenu: true),
            child: const Scaffold(
              body: Column(
                children: [
                  TextField(contextMenuBuilder: kapyTextFieldMenu),
                  SelectableText(
                    'Read only',
                    contextMenuBuilder: kapyTextFieldMenu,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    final [field, selectable] = tester
        .stateList<EditableTextState>(find.byType(EditableText))
        .toList();
    expect(
      kapyTextFieldMenu(field.context, field),
      isA<SystemContextMenu>(),
      reason: 'a TextField left alone shows the system menu here',
    );
    expect(
      kapyTextFieldMenu(selectable.context, selectable),
      isA<NoteEditorContextMenu>(),
      reason: 'read-only text has no system menu, as with the stock builder',
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  test('every text field and selectable text takes the Kapy menu', () {
    final sources = {
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          file.path: file.readAsStringSync(),
    };
    expect(
      fieldsWithStockMenu(sources),
      isEmpty,
      reason:
          'Give each one contextMenuBuilder: kapyTextFieldMenu, or the '
          "stock menu slides over the pointer near the window's edge.",
    );
  });

  test('the scan finds a field that keeps the stock menu', () {
    expect(
      fieldsWithStockMenu({
        'a.dart': "Widget a() => TextField(hintText: 'x)');",
        'b.dart':
            'Widget b() => TextField(\n'
            '  contextMenuBuilder: kapyTextFieldMenu,\n'
            ');',
        'c.dart': 'Widget c() => SelectableText(\n  text,\n);',
      }),
      ['a.dart:1: TextField', 'c.dart:1: SelectableText'],
    );
  });

  Future<Rect> openMenuAtCorner(WidgetTester tester, Widget field) async {
    tester.view.physicalSize = const Size(400, 300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: KapyTheme.dark(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: SizedBox(width: 120, child: field),
          ),
        ),
      ),
    );
    final at = tester.getCenter(find.byType(field.runtimeType));
    final pointer = await tester.startGesture(
      at,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await pointer.up();
    await tester.pumpAndSettle();
    final menu = tester.getRect(
      find.byKey(const ValueKey('editor-context-menu')),
    );
    expect(
      menu.topLeft >= Offset.zero && menu.bottomRight <= const Offset(400, 300),
      isTrue,
      reason: '$menu runs out of the window',
    );
    expect(
      [
        menu.topLeft,
        menu.topRight,
        menu.bottomLeft,
        menu.bottomRight,
      ].any((corner) => (corner - at).distance < 0.01),
      isTrue,
      reason: '$menu has no corner at $at',
    );
    final underPointer = {
      for (final entry in tester.hitTestOnBinding(at).path) entry.target,
    };
    expect(
      find
          .byType(InkWell)
          .evaluate()
          .where((item) => underPointer.contains(item.renderObject)),
      isEmpty,
      reason: 'the pointer rests on a menu item',
    );
    return menu;
  }

  testWidgets(
    'a text field near the window corner opens the Kapy menu whole, with a '
    'corner at the pointer',
    (tester) async {
      await openMenuAtCorner(
        tester,
        TextField(
          controller: TextEditingController(text: 'hello world'),
          contextMenuBuilder: kapyTextFieldMenu,
        ),
      );
      expect(
        find.byKey(const ValueKey('editor-context-action-Select all')),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'selectable text opens the Kapy menu with Select all and no Cut',
    (tester) async {
      await openMenuAtCorner(
        tester,
        const SelectableText(
          'hello world',
          contextMenuBuilder: kapyTextFieldMenu,
        ),
      );
      expect(
        find.byKey(const ValueKey('editor-context-action-Select all')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('editor-context-action-Cut')),
        findsNothing,
      );
    },
  );

  for (final (obscured, title) in [
    (true, 'a password field with its text selected offers Paste, no Cut'),
    (false, 'a name field with its text selected offers Cut and Copy'),
  ]) {
    testWidgets(title, (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => switch (call.method) {
          'Clipboard.getData' => <String, dynamic>{'text': 'pasted'},
          'Clipboard.hasStrings' => <String, dynamic>{'value': true},
          _ => null,
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final controller = TextEditingController(text: 'secret words');
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 200,
                child: TextField(
                  obscureText: obscured,
                  controller: controller,
                  contextMenuBuilder: kapyTextFieldMenu,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.pump();
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 6,
      );
      await tester.pump();
      final pointer = await tester.startGesture(
        tester.getCenter(find.byType(TextField)),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await pointer.up();
      await tester.pump(const Duration(milliseconds: 300));

      Finder action(String name) =>
          find.byKey(ValueKey('editor-context-action-$name'));
      expect(action('Paste'), findsOneWidget);
      expect(action('Select all'), findsOneWidget);
      expect(action('Cut'), obscured ? findsNothing : findsOneWidget);
      expect(action('Copy'), obscured ? findsNothing : findsOneWidget);
    });
  }

  for (final platform in [
    TargetPlatform.linux,
    TargetPlatform.windows,
    TargetPlatform.macOS,
  ]) {
    Future<void> pumpField(
      WidgetTester tester, {
      required Widget Function(TextEditingController) field,
      required TextEditingController controller,
      required bool clipboardHasText,
    }) async {
      AppPlatform.debugTargetPlatformOverride = platform;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async => switch (call.method) {
          'Clipboard.getData' => <String, dynamic>{'text': 'pasted'},
          'Clipboard.hasStrings' => <String, dynamic>{
            'value': clipboardHasText,
          },
          _ => null,
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: KapyTheme.dark(),
          home: Scaffold(
            body: Center(child: SizedBox(width: 200, child: field(controller))),
          ),
        ),
      );
      await tester.tap(find.byType(TextField));
      await tester.pump();
      controller.selection = const TextSelection(
        baseOffset: 0,
        extentOffset: 6,
      );
      await tester.pump();
      final pointer = await tester.startGesture(
        tester.getCenter(find.byType(TextField)),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await pointer.up();
      await tester.pump(const Duration(milliseconds: 300));
    }

    Finder action(String name) =>
        find.byKey(ValueKey('editor-context-action-$name'));

    for (final clipboardHasText in [true, false]) {
      final clipboard = clipboardHasText ? 'text' : 'no text';
      for (final (label, pick) in [
        ('Paste', 'Paste'),
        ('Paste plain text', 'Paste plain text'),
      ]) {
        testWidgets(
          'on ${platform.name} a field offers Paste and Paste plain text '
          'with $clipboard on the clipboard, and $label puts it in',
          (tester) async {
            final controller = TextEditingController(text: 'secret words');
            addTearDown(controller.dispose);
            await pumpField(
              tester,
              controller: controller,
              clipboardHasText: clipboardHasText,
              field: (controller) => TextField(
                controller: controller,
                contextMenuBuilder: kapyTextFieldMenu,
              ),
            );
            expect(action('Paste'), findsOneWidget);
            expect(action('Paste plain text'), findsOneWidget);
            await tester.tap(action(pick));
            await tester.pump();
            expect(controller.text, 'pasted words');
            expect(action('Paste'), findsNothing);
          },
          variant: TargetPlatformVariant.only(platform),
        );
      }
    }

    testWidgets('on ${platform.name} a password field offers both Pastes and a '
        'read-only one offers neither', (tester) async {
      final controller = TextEditingController(text: 'secret words');
      addTearDown(controller.dispose);
      await pumpField(
        tester,
        controller: controller,
        clipboardHasText: true,
        field: (controller) => TextField(
          obscureText: true,
          controller: controller,
          contextMenuBuilder: kapyTextFieldMenu,
        ),
      );
      expect(action('Paste'), findsOneWidget);
      expect(action('Paste plain text'), findsOneWidget);
      ContextMenuController.removeAny();
      await tester.pump();

      await pumpField(
        tester,
        controller: controller,
        clipboardHasText: true,
        field: (controller) => TextField(
          readOnly: true,
          controller: controller,
          contextMenuBuilder: kapyTextFieldMenu,
        ),
      );
      expect(action('Paste'), findsNothing);
      expect(action('Paste plain text'), findsNothing);
      expect(action('Copy'), findsOneWidget);
    }, variant: TargetPlatformVariant.only(platform));

    testWidgets(
      'on ${platform.name} Escape closes a field\'s menu and leaves its '
      'text alone, then reaches the field',
      (tester) async {
        final controller = TextEditingController(text: 'secret words');
        final focusNode = FocusNode();
        addTearDown(controller.dispose);
        addTearDown(focusNode.dispose);
        await pumpField(
          tester,
          controller: controller,
          clipboardHasText: true,
          field: (controller) => SettingsSearchField(
            controller: controller,
            focusNode: focusNode,
            onSubmitted: () {},
            onMove: (_) {},
          ),
        );
        expect(action('Paste'), findsOneWidget);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(action('Paste'), findsNothing);
        expect(controller.text, 'secret words');
        expect(focusNode.hasFocus, isTrue);

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(
          controller.text,
          isEmpty,
          reason: 'with no menu, Escape empties',
        );
      },
      variant: TargetPlatformVariant.only(platform),
    );

    testWidgets(
      'on ${platform.name} Escape on a field\'s menu does not reach a '
      'shortcut around the field',
      (tester) async {
        final controller = TextEditingController(text: 'secret words');
        var cancelled = 0;
        await pumpField(
          tester,
          controller: controller,
          clipboardHasText: true,
          field: (controller) => CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  cancelled++,
            },
            child: TextField(
              controller: controller,
              contextMenuBuilder: kapyTextFieldMenu,
            ),
          ),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(action('Paste'), findsNothing);
        expect(cancelled, 0);
        expect(controller.text, 'secret words');

        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        expect(cancelled, 1);
      },
      variant: TargetPlatformVariant.only(platform),
    );
  }
}
