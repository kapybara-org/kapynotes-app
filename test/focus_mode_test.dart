import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart' show RenderParagraph, RenderViewport;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/mac_menu_bar.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/theme.dart' show EditorMetrics;
import 'package:kapy_notes/core/window_chrome.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/ui/command_menu.dart';
import 'package:kapy_notes/ui/editor/note_field.dart';
import 'package:kapy_notes/ui/editor/note_find.dart' show NoteFindBar;
import 'package:kapy_notes/ui/focus_mode.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ask_bar.dart';
import 'package:kapy_notes/ui/page_toolbar.dart'
    show RowEdge, RowInset, TopEdge;
import 'package:kapy_notes/ui/sidebar.dart';
import 'package:kapy_notes/ui/spaces_rail.dart';
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'focus-mode-test.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;

  @override
  void putNow(String key, Object? value) {
    data[key] = value;
    unawaited(flush());
  }
}

/// Focus mode (KAP-990, named in KAP-1032): one command puts away the rail,
/// the notes list and the row over the note, and brings back exactly what was
/// there. The rail and the list come back over the note from the window's
/// left edge, the row from its top, and both leave again on their own.
void main() {
  setUpAll(loadTestFonts);

  late _MemoryStore store;
  late NotesStore notes;
  late LayoutPrefs prefs;
  late ShortcutPrefs shortcuts;

  final rail = find.byType(SpacesRail);
  final list = find.byType(Sidebar);
  final row = find.byKey(const ValueKey('page-toolbar'));
  final barrier = find.byKey(const ValueKey('sidebar-overlay-barrier'));
  final bar = find.byType(KapyPageBar);

  setUp(() {
    store = _MemoryStore();
    notes = NotesStore(store);
    prefs = LayoutPrefs(store);
    shortcuts = ShortcutPrefs(store);
    WindowChrome.debugReset();
  });

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(1100, 760),
    bool listShown = true,
    bool fresh = true,
    String body = 'Groceries\nMilk and bread',
    TaskLibrary? tasks,
  }) async {
    AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data[Onboarding.setupKey] = true;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    if (fresh) {
      await notes.load();
      notes.create(body: body);
    }
    prefs.load();
    if (fresh && prefs.sidebarVisible != listShown) prefs.toggleSidebar();
    shortcuts.load();
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: RatesRepository(store),
        prefs: prefs,
        shortcuts: shortcuts,
        tasks: tasks,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, ShortcutAction action) async {
    final binding = shortcuts.bindingFor(action)!;
    final held = [
      if (binding.meta) LogicalKeyboardKey.metaLeft,
      if (binding.control) LogicalKeyboardKey.controlLeft,
      if (binding.alt) LogicalKeyboardKey.altLeft,
      if (binding.shift) LogicalKeyboardKey.shiftLeft,
    ];
    for (final key in held) {
      await tester.sendKeyDownEvent(key);
    }
    await tester.sendKeyDownEvent(binding.logicalKey);
    await tester.sendKeyUpEvent(binding.logicalKey);
    for (final key in held.reversed) {
      await tester.sendKeyUpEvent(key);
    }
    await tester.pumpAndSettle();
  }

  /// Whether the row over the note is on screen and takes clicks.
  bool rowShown(WidgetTester tester) {
    final part = find.ancestor(of: row, matching: find.byType(HidingPart));
    if (part.evaluate().isEmpty) return row.evaluate().isNotEmpty;
    final fade = tester.widget<AnimatedOpacity>(
      find
          .descendant(of: part.first, matching: find.byType(AnimatedOpacity))
          .first,
    );
    return fade.opacity == 1;
  }

  /// Where the open note's words are.
  Rect words(WidgetTester tester) =>
      tester.getRect(find.byType(NoteField).first);

  String openNote(WidgetTester tester) =>
      tester.widget<NoteField>(find.byType(NoteField).first).controller.text;

  /// Whether the notes list is on screen, beside the page or over it.
  bool listOnScreen(WidgetTester tester) =>
      list.evaluate().isNotEmpty &&
      tester
              .getSize(
                find
                    .ancestor(of: list.first, matching: find.byType(ClipRect))
                    .first,
              )
              .width >
          1;

  bool noteHasKeyboard() =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorStateOfType<NoteFieldState>() !=
      null;

  Future<TestGesture> mouseAt(WidgetTester tester, Offset at) async {
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: at);
    addTearDown(mouse.removePointer);
    await tester.pump();
    return mouse;
  }

  /// Rests the pointer at the window's top edge, as long as the row waits.
  Future<void> restAtTop(
    WidgetTester tester,
    TestGesture mouse, {
    double x = 600,
  }) async {
    await mouse.moveTo(Offset(x, 4));
    await tester.pump(RevealEdges.rest);
  }

  testWidgets(
    'its keys put away the rail, the list, the row and the bar, and bring '
    'back exactly what was there',
    (tester) async {
      await pump(tester);
      expect(rail, findsOneWidget);
      expect(listOnScreen(tester), isTrue);
      expect(rowShown(tester), isTrue);
      expect(bar, findsOneWidget);

      await press(tester, ShortcutAction.focusMode);
      expect(prefs.focusMode, isTrue);
      expect(rail, findsNothing);
      expect(listOnScreen(tester), isFalse);
      expect(rowShown(tester), isFalse);
      expect(bar, findsNothing);
      // The list beside the page is still the person's choice underneath.
      expect(prefs.sidebarVisible, isTrue);

      await press(tester, ShortcutAction.focusMode);
      expect(prefs.focusMode, isFalse);
      expect(rail, findsOneWidget);
      expect(listOnScreen(tester), isTrue);
      expect(rowShown(tester), isTrue);
      expect(bar, findsOneWidget);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    'with the bar put away, its keys still open search in Focus mode',
    (tester) async {
      await pump(tester);
      await press(tester, ShortcutAction.focusMode);
      expect(bar, findsNothing);

      await press(tester, ShortcutAction.findNotes);
      expect(find.byType(CommandMenu), findsOneWidget);
      expect(prefs.focusMode, isTrue);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    'a list that was hidden stays hidden when everything comes back',
    (tester) async {
      await pump(tester, listShown: false);
      expect(listOnScreen(tester), isFalse);

      await press(tester, ShortcutAction.focusMode);
      await press(tester, ShortcutAction.focusMode);
      expect(rail, findsOneWidget);
      expect(listOnScreen(tester), isFalse);
      expect(prefs.sidebarVisible, isFalse);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    'the words move once, as it starts, and the keyboard stays in the note',
    (tester) async {
      await pump(tester);
      final before = words(tester);
      expect(noteHasKeyboard(), isTrue);

      await press(tester, ShortcutAction.focusMode);
      final alone = words(tester);
      expect(alone.left, lessThan(before.left));
      expect(alone.top, lessThan(before.top), reason: 'up where the row was');
      expect(noteHasKeyboard(), isTrue);

      await press(tester, ShortcutAction.focusMode);
      expect(words(tester), before);
      expect(noteHasKeyboard(), isTrue);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    'resting at the left edge slides the rail and the list in over the note, '
    'which does not move, and they leave after the pointer does',
    (tester) async {
      await pump(tester);
      await press(tester, ShortcutAction.focusMode);
      final alone = words(tester);

      final mouse = await mouseAt(tester, const Offset(600, 400));
      await mouse.moveTo(const Offset(4, 400));
      await tester.pump(const Duration(milliseconds: 100));
      expect(rail, findsNothing, reason: 'passing the edge brings nothing');
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(rail, findsOneWidget);
      expect(listOnScreen(tester), isTrue);
      expect(barrier, findsNothing, reason: 'the note stays undimmed');
      expect(words(tester), alone);
      expect(noteHasKeyboard(), isTrue);

      // Over the list it stays.
      await mouse.moveTo(const Offset(200, 400));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(rail, findsOneWidget);

      await mouse.moveTo(const Offset(900, 400));
      await tester.pump(const Duration(milliseconds: 100));
      expect(rail, findsOneWidget, reason: 'it leaves shortly after');
      await tester.pump(EdgeReveal.leaveAfter);
      await tester.pumpAndSettle();
      expect(rail, findsNothing);
      expect(words(tester), alone);
      expect(prefs.focusMode, isTrue);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets('a button held at the edge, as in a selection, brings nothing', (
    tester,
  ) async {
    await pump(tester);
    await press(tester, ShortcutAction.focusMode);
    final mouse = await mouseAt(tester, const Offset(600, 400));
    await mouse.down(const Offset(600, 400));
    await mouse.moveTo(const Offset(4, 400));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(rail, findsNothing);
    await mouse.up();
  }, variant: TargetPlatformVariant.desktop());

  testWidgets(
    'a pointer passing through the top, as on its way to a Mac\'s menu bar, '
    'or resting below its thin edge, brings no row',
    (tester) async {
      await pump(tester);
      await press(tester, ShortcutAction.focusMode);

      final mouse = await mouseAt(tester, const Offset(600, 400));
      await mouse.moveTo(const Offset(600, 4));
      await tester.pump(const Duration(milliseconds: 100));
      await mouse.moveTo(const Offset(600, 400));
      await tester.pump(RevealEdges.rest);
      await tester.pumpAndSettle();
      expect(rowShown(tester), isFalse);

      await mouse.moveTo(const Offset(600, RevealEdges.topEdge + 4));
      await tester.pump(RevealEdges.rest * 2);
      await tester.pumpAndSettle();
      expect(rowShown(tester), isFalse);

      await restAtTop(tester, mouse);
      await tester.pumpAndSettle();
      expect(rowShown(tester), isTrue);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    'pointing at the top brings back the row over the note, which leaves '
    'after the pointer does',
    (tester) async {
      await pump(tester);
      await press(tester, ShortcutAction.focusMode);
      final alone = words(tester);

      final mouse = await mouseAt(tester, const Offset(600, 400));
      await restAtTop(tester, mouse);
      await tester.pumpAndSettle();
      expect(rowShown(tester), isTrue);
      expect(rail, findsNothing);
      expect(words(tester), alone);
      expect(noteHasKeyboard(), isTrue);

      await mouse.moveTo(const Offset(600, 400));
      await tester.pump(const Duration(milliseconds: 100));
      expect(rowShown(tester), isTrue);
      await tester.pump(EdgeReveal.leaveAfter);
      await tester.pumpAndSettle();
      expect(rowShown(tester), isFalse);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    'typing sends them away and goes on in the note; Escape does too',
    (tester) async {
      await pump(tester);
      await press(tester, ShortcutAction.focusMode);
      final mouse = await mouseAt(tester, const Offset(600, 400));
      await restAtTop(tester, mouse);
      await tester.pumpAndSettle();
      expect(rowShown(tester), isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.pumpAndSettle();
      expect(rowShown(tester), isFalse);
      expect(noteHasKeyboard(), isTrue);

      await mouse.moveTo(const Offset(4, 400));
      await tester.pump(RevealEdges.rest);
      await tester.pumpAndSettle();
      expect(rail, findsOneWidget);
      // Shift alone and shortcuts aren't typing.
      await tester.sendKeyEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      expect(rail, findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(rail, findsNothing);
      expect(noteHasKeyboard(), isTrue);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  Future<void> railBack(WidgetTester tester, TestGesture mouse) async {
    await mouse.moveTo(const Offset(4, 400));
    await tester.pump(RevealEdges.rest);
    await tester.pumpAndSettle();
    expect(rail.hitTestable(), findsOneWidget);
  }

  testWidgets(
    'a press on the note sends them away at once, a press on them keeps them',
    (tester) async {
      await pump(tester);
      await press(tester, ShortcutAction.focusMode);
      final mouse = await mouseAt(tester, const Offset(600, 400));
      await railBack(tester, mouse);

      await mouse.moveTo(const Offset(150, 300));
      await mouse.down(const Offset(150, 300));
      await mouse.up();
      await tester.pump(const Duration(milliseconds: 100));
      expect(rail.hitTestable(), findsOneWidget);

      await mouse.moveTo(const Offset(900, 400));
      await mouse.down(const Offset(900, 400));
      await mouse.up();
      await tester.pump(const Duration(milliseconds: 100));
      expect(rail.hitTestable(), findsNothing, reason: 'before it would leave');
      await tester.pumpAndSettle();

      await restAtTop(tester, mouse);
      await tester.pumpAndSettle();
      expect(rowShown(tester), isTrue);
      await mouse.moveTo(const Offset(600, 400));
      await mouse.down(const Offset(600, 400));
      await mouse.up();
      await tester.pump(const Duration(milliseconds: 50));
      expect(rowShown(tester), isFalse, reason: 'before it would leave');
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets('the pointer leaving the window sends them away too', (
    tester,
  ) async {
    await pump(tester);
    await press(tester, ShortcutAction.focusMode);
    final mouse = await mouseAt(tester, const Offset(600, 400));
    await restAtTop(tester, mouse);
    await tester.pumpAndSettle();
    expect(rowShown(tester), isTrue);
    await mouse.moveTo(const Offset(600, -20));
    await tester.pump(EdgeReveal.leaveAfter);
    await tester.pumpAndSettle();
    expect(rowShown(tester), isFalse);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets(
    'Escape that sends them away goes no further; keys held with Cmd or '
    'Ctrl, and typing inside them, leave them where they are',
    (tester) async {
      await pump(tester);
      await press(tester, ShortcutAction.focusMode);
      final mouse = await mouseAt(tester, const Offset(600, 400));
      await railBack(tester, mouse);

      final command = defaultTargetPlatform == TargetPlatform.macOS
          ? LogicalKeyboardKey.metaLeft
          : LogicalKeyboardKey.controlLeft;
      await tester.sendKeyDownEvent(command);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(command);
      await tester.pumpAndSettle();
      expect(rail.hitTestable(), findsOneWidget);

      // The keyboard inside them, where typing is meant for them.
      final inRail = find
          .descendant(of: rail, matching: find.byWidgetPredicate((_) => true))
          .evaluate()
          .toList();
      final node = inRail
          .map((element) => Focus.maybeOf(element, createDependency: false))
          .firstWhere(
            (node) =>
                node != null &&
                node.canRequestFocus &&
                inRail.contains(node.context),
          )!;
      node.requestFocus();
      await tester.pump();
      expect(noteHasKeyboard(), isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.pumpAndSettle();
      expect(rail.hitTestable(), findsOneWidget);

      expect(await tester.sendKeyEvent(LogicalKeyboardKey.escape), isTrue);
      await tester.pumpAndSettle();
      expect(rail.hitTestable(), findsNothing);
      expect(noteHasKeyboard(), isTrue, reason: 'given back to the note');
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets('keys pressed in a menu over the window leave the row be', (
    tester,
  ) async {
    await pump(tester);
    await press(tester, ShortcutAction.focusMode);
    final mouse = await mouseAt(tester, const Offset(600, 400));
    await restAtTop(tester, mouse);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-more')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(rowShown(tester), isTrue);
    expect(find.text('Focus mode'), findsOneWidget);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('the row put away takes no clicks', (tester) async {
    await pump(tester);
    await press(tester, ShortcutAction.focusMode);
    expect(find.byKey(const ValueKey('page-more')).hitTestable(), findsNothing);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('picking a note in the list that came in puts it away, with the '
      'keyboard in the note picked', (tester) async {
    await pump(tester);
    notes.create(body: 'Trip\nPack the tent');
    await tester.pumpAndSettle();
    await press(tester, ShortcutAction.focusMode);
    final mouse = await mouseAt(tester, const Offset(600, 400));
    await mouse.moveTo(const Offset(4, 400));
    await tester.pump(RevealEdges.rest);
    await tester.pumpAndSettle();
    final groceries = find.descendant(
      of: list,
      matching: find.text('Groceries', findRichText: true),
    );
    await mouse.moveTo(tester.getCenter(groceries.first));
    await tester.pump();
    await tester.tap(groceries.first, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(rail, findsNothing);
    expect(noteHasKeyboard(), isTrue);
    expect(openNote(tester), contains('Milk and bread'));
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('an open menu keeps the row on screen until it closes', (
    tester,
  ) async {
    await pump(tester);
    await press(tester, ShortcutAction.focusMode);
    final mouse = await mouseAt(tester, const Offset(600, 400));
    await restAtTop(tester, mouse);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-more')));
    await tester.pumpAndSettle();
    expect(find.text('Focus mode'), findsOneWidget);

    await mouse.moveTo(const Offset(600, 600));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(rowShown(tester), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Focus mode'), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(rowShown(tester), isFalse);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets(
    "More offers it with its keys and a tick, and the row's first button "
    'turns it off',
    (tester) async {
      await pump(tester);
      final keys = shortcuts.bindingFor(ShortcutAction.focusMode)!;
      await tester.tap(find.byKey(const ValueKey('page-more')));
      await tester.pumpAndSettle();
      expect(find.text(keys.keycapLabel), findsOneWidget);
      await tester.tap(find.text('Focus mode'));
      await tester.pumpAndSettle();
      expect(prefs.focusMode, isTrue);

      final mouse = await mouseAt(tester, const Offset(600, 400));
      await restAtTop(tester, mouse);
      await tester.pumpAndSettle();
      final first = find.byKey(const ValueKey('page-show-list'));
      final tooltip = tester.widget<Tooltip>(
        find.descendant(of: first, matching: find.byType(Tooltip)).first,
      );
      expect(tooltip.message, 'Show everything  ${keys.keycapLabel}');
      await tester.tap(first);
      await tester.pumpAndSettle();
      expect(prefs.focusMode, isFalse);
      expect(rail, findsOneWidget);
      expect(listOnScreen(tester), isTrue);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets('the first two times a toast says how to come back, with Undo', (
    tester,
  ) async {
    await pump(tester);
    final toast = find.text('Focus mode is on. Esc turns it off');

    await press(tester, ShortcutAction.focusMode);
    expect(toast, findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(prefs.focusMode, isFalse);
    expect(toast, findsNothing);

    await press(tester, ShortcutAction.focusMode);
    expect(toast, findsOneWidget);
    await press(tester, ShortcutAction.focusMode);
    expect(toast, findsNothing, reason: 'coming back withdraws it');

    await press(tester, ShortcutAction.focusMode);
    expect(toast, findsNothing, reason: 'only the first two times');
    expect(prefs.focusMode, isTrue);
  }, variant: TargetPlatformVariant.desktop());

  /// The words of [text] on each line it is drawn on.
  List<String> linesOf(WidgetTester tester, String text) {
    final paragraph = tester.renderObject<RenderParagraph>(find.text(text));
    final lines = <int, String>{};
    for (var i = 0; i < text.length; i++) {
      final boxes = paragraph.getBoxesForSelection(
        TextSelection(baseOffset: i, extentOffset: i + 1),
      );
      if (boxes.isEmpty) continue;
      final top = boxes.first.top.round();
      lines[top] = (lines[top] ?? '') + text[i];
    }
    return [for (final line in lines.values) line.trim()];
  }

  testWidgets('the toast fits on one line in a window 1,100 wide', (
    tester,
  ) async {
    await pump(tester);
    await press(tester, ShortcutAction.focusMode);
    const toast = 'Focus mode is on. Esc turns it off';
    expect(linesOf(tester, toast), [toast]);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets(
    'with its keys cleared, the toast says the same, and Esc does turn it off',
    (tester) async {
      await pump(tester);
      shortcuts.clear(ShortcutAction.focusMode);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('page-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Focus mode'));
      await tester.pumpAndSettle();
      expect(prefs.focusMode, isTrue);
      const toast = 'Focus mode is on. Esc turns it off';
      expect(find.text(toast), findsOneWidget);
      expect(
        linesOf(tester, toast).every((line) => line.contains(' ')),
        isTrue,
        reason: 'no word left alone on a line',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(prefs.focusMode, isFalse);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    'the notes list key opens the list over the note and closes it again',
    (tester) async {
      await pump(tester);
      await press(tester, ShortcutAction.focusMode);

      await press(tester, ShortcutAction.toggleSidebar);
      expect(listOnScreen(tester), isTrue);
      expect(rail, findsOneWidget);
      expect(barrier, findsOneWidget);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'sidebar-overlay');

      await press(tester, ShortcutAction.toggleSidebar);
      expect(listOnScreen(tester), isFalse);
      expect(rail, findsNothing);
      expect(noteHasKeyboard(), isTrue);
      expect(prefs.focusMode, isTrue);
      expect(prefs.sidebarVisible, isTrue);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets('it is remembered: the next launch opens in Focus mode', (
    tester,
  ) async {
    await pump(tester);
    await press(tester, ShortcutAction.focusMode);
    expect(store.data['justTheNote.v1'], isTrue);

    prefs = LayoutPrefs(store);
    await tester.pumpWidget(const SizedBox());
    await pump(tester, fresh: false);
    expect(prefs.focusMode, isTrue);
    expect(rail, findsNothing);
    expect(listOnScreen(tester), isFalse);
    expect(rowShown(tester), isFalse);

    await press(tester, ShortcutAction.focusMode);
    expect(rail, findsOneWidget);
    expect(listOnScreen(tester), isTrue);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets(
    'turned on from anywhere else, the window follows, edges and all',
    (tester) async {
      await pump(tester);
      prefs.focusMode = true;
      await tester.pumpAndSettle();
      expect(rail, findsNothing);
      expect(rowShown(tester), isFalse);
      final mouse = await mouseAt(tester, const Offset(600, 400));
      await mouse.moveTo(const Offset(4, 400));
      await tester.pump(RevealEdges.rest);
      await tester.pumpAndSettle();
      expect(rail, findsOneWidget);
      prefs.focusMode = false;
      await tester.pumpAndSettle();
      expect(rail, findsOneWidget);
      expect(listOnScreen(tester), isTrue);
      expect(rowShown(tester), isTrue);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets('Drawings keep their own row', (tester) async {
    await pump(tester);
    await press(tester, ShortcutAction.focusMode);
    await press(tester, ShortcutAction.showDrawings);
    expect(rail, findsNothing);
    expect(rowShown(tester), isTrue);
    await press(tester, ShortcutAction.showNotes);
    expect(rowShown(tester), isFalse);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('it works in the smallest window', (tester) async {
    await pump(tester, size: LayoutPrefs.minimumWindowSize);
    await press(tester, ShortcutAction.focusMode);
    expect(rail, findsNothing);
    final mouse = await mouseAt(tester, const Offset(200, 300));
    await mouse.moveTo(const Offset(3, 300));
    await tester.pump(RevealEdges.rest);
    await tester.pumpAndSettle();
    expect(rail, findsOneWidget);
    expect(listOnScreen(tester), isTrue);
    // Off the list, at the top: the rail leaves and the row comes.
    await restAtTop(tester, mouse, x: 390);
    await tester.pump(EdgeReveal.leaveAfter);
    await tester.pumpAndSettle();
    expect(rail, findsNothing);
    expect(rowShown(tester), isTrue);
    await press(tester, ShortcutAction.focusMode);
    expect(rail, findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets(
    "on a Mac the window's own buttons go with the row and come back with it",
    (tester) async {
      final calls = <Object?>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('kapynotes/window_buttons'),
        (call) async => calls.add(call.arguments),
      );
      await pump(tester);
      await press(tester, ShortcutAction.focusMode);
      expect(calls, [false]);

      final mouse = await mouseAt(tester, const Offset(600, 400));
      await restAtTop(tester, mouse);
      await tester.pumpAndSettle();
      expect(calls, [false, true]);
      await mouse.moveTo(const Offset(600, 400));
      await tester.pump(EdgeReveal.leaveAfter);
      await tester.pumpAndSettle();
      expect(calls, [false, true, false]);

      await press(tester, ShortcutAction.focusMode);
      expect(calls, [false, true, false, true]);

      // And with the rail that comes in at the left edge, which they sit on.
      await press(tester, ShortcutAction.focusMode);
      await mouse.moveTo(const Offset(4, 400));
      await tester.pump(RevealEdges.rest);
      await tester.pumpAndSettle();
      expect(calls, [false, true, false, true, false, true]);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    "the Mac's View menu ticks it while it is on, and choosing it there "
    'turns it off',
    (tester) async {
      final updates = <Map<Object?, Object?>>[];
      const channel = MacMenuBar.channel;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async => updates.add(call.arguments as Map),
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      Map<Object?, Object?> item(String id) => [
        for (final group in updates.last['view']! as List)
          ...(group as List).cast<Map<Object?, Object?>>(),
      ].firstWhere((entry) => entry['id'] == id);

      await pump(tester);
      expect(item('focusMode')['checked'], isFalse);
      expect(item('toggleSidebar')['title'], 'Hide Notes List');

      await press(tester, ShortcutAction.focusMode);
      expect(item('focusMode')['checked'], isTrue);
      expect(item('toggleSidebar')['title'], 'Show Notes List');

      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        channel.name,
        channel.codec.encodeMethodCall(const MethodCall('choose', 'focusMode')),
        (_) {},
      );
      await tester.pumpAndSettle();
      expect(prefs.focusMode, isFalse);
      expect(rail, findsOneWidget);
      expect(item('focusMode')['checked'], isFalse);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  /// A note long enough to scroll well past the row.
  final long = [
    'Long note',
    for (var i = 1; i <= 120; i++) 'Line $i of the long note',
  ].join('\n');

  NoteFieldState field(WidgetTester tester) =>
      tester.state<NoteFieldState>(find.byType(NoteField).first);

  /// Where [line] of the open note is drawn in the window.
  double lineAt(WidgetTester tester, int line) =>
      words(tester).top + field(tester).lineTop(line)!;

  ScrollController scrollOf(WidgetTester tester) =>
      tester.widget<NoteField>(find.byType(NoteField).first).scrollController;

  for (final size in const [Size(1100, 760), Size(400, 760)]) {
    testWidgets(
      'at ${size.width.toInt()} wide the note starts at one margin from the '
      "window's top, where its lines fade out instead of stopping short",
      (tester) async {
        await pump(tester, size: size);
        await press(tester, ShortcutAction.focusMode);
        final top = TopEdge.windowEdge + EditorMetrics.headRoom(size);
        expect(words(tester).top, top);
        final edge = find.byType(TopEdge);
        expect(edge, findsOneWidget);
        expect(tester.getRect(edge).top, 0);
        expect(tester.getRect(edge).height, top);
        expect(
          tester.widget<NoteField>(find.byType(NoteField).first).bleed.top,
          top,
          reason: 'the lines go on being drawn up to the window\'s edge',
        );

        await press(tester, ShortcutAction.focusMode);
        expect(edge, findsNothing);
        expect(words(tester).top, greaterThan(top));
      },
      variant: TargetPlatformVariant.desktop(),
    );
  }

  testWidgets(
    'in a scrolled note the words on screen stay where they are, both ways, '
    'and many times over',
    (tester) async {
      await pump(tester, body: long);
      scrollOf(tester).jumpTo(600);
      await tester.pumpAndSettle();
      final line = field(tester).layout.length ~/ 2;
      final before = lineAt(tester, line);
      final rowTop = words(tester).top;

      await press(tester, ShortcutAction.focusMode);
      expect(lineAt(tester, line), before);
      expect(words(tester).top, lessThan(rowTop), reason: 'more lines above');

      for (var i = 0; i < 7; i++) {
        await press(tester, ShortcutAction.focusMode);
        expect(lineAt(tester, line), before);
      }
      expect(prefs.focusMode, isFalse);
      expect(scrollOf(tester).offset, 600);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  /// Where the open note's lines are drawn in the window, from one paint of
  /// the field's viewport.
  List<double> drawnTops(WidgetTester tester) {
    final viewport = tester.renderObject<RenderViewport>(
      find.descendant(
        of: find.byType(NoteField).first,
        matching: find.byType(Viewport),
      ),
    );
    final tops = <double>[];
    expect(
      viewport,
      paints..everything((method, arguments) {
        if (method == #drawParagraph) {
          tops.add(words(tester).top + (arguments[1] as Offset).dy);
        }
        return true;
      }),
    );
    return tops;
  }

  /// Scrolls the open note so [line]'s top stands at [y] in the window.
  Future<void> putLineAt(WidgetTester tester, int line, double y) async {
    final scroll = scrollOf(tester);
    scroll.jumpTo(scroll.offset + lineAt(tester, line) - y);
    await tester.pumpAndSettle();
    expect(lineAt(tester, line), moreOrLessEquals(y));
  }

  testWidgets(
    'a line wholly between the row and the top of the note is still drawn '
    'there, to fade out under the row rather than pop away',
    (tester) async {
      await pump(tester, body: long);
      final rowHeight = field(tester).layout.rowHeight;
      final rowBottom = tester.getRect(row).bottom;
      final above = words(tester).top - rowHeight - 2;
      expect(above, greaterThanOrEqualTo(rowBottom));
      await putLineAt(tester, 40, above);
      expect(drawnTops(tester), contains(moreOrLessEquals(above)));
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    "a line wholly between the foot of the note and the window's is still "
    'drawn there, under the bar at the foot',
    (tester) async {
      await pump(tester, body: long);
      final rowHeight = field(tester).layout.rowHeight;
      final below = words(tester).bottom + 2;
      expect(
        below + rowHeight,
        lessThanOrEqualTo(tester.view.physicalSize.height),
      );
      await putLineAt(tester, 60, below);
      expect(drawnTops(tester), contains(moreOrLessEquals(below)));
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    'scrolled to its end, the lines above the note are drawn under the row',
    (tester) async {
      await pump(tester, body: long);
      final rowHeight = field(tester).layout.rowHeight;
      final rowBottom = tester.getRect(row).bottom;
      final scroll = scrollOf(tester);
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(
        drawnTops(tester).where(
          (top) => top + rowHeight <= words(tester).top && top >= rowBottom,
        ),
        isNotEmpty,
      );
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    'a click on a line showing under the row or over the bar puts the caret '
    'in it, and a click on the row or the bar never reaches the note',
    (tester) async {
      await pump(tester, body: long);
      final text = openNote(tester);
      TextSelection selection() => tester
          .widget<NoteField>(find.byType(NoteField).first)
          .controller
          .selection;
      final rowHeight = field(tester).layout.rowHeight;
      final left = words(tester).left + 30;

      final above = words(tester).top - rowHeight - 2;
      await putLineAt(tester, 40, above);
      await tester.tapAt(Offset(left, above + rowHeight / 2));
      await tester.pumpAndSettle();
      final line40 = text.indexOf('Line 40 of');
      expect(selection().baseOffset, inInclusiveRange(line40, line40 + 10));

      final below = words(tester).bottom + 2;
      await putLineAt(tester, 60, below);
      await tester.tapAt(Offset(left, below + rowHeight / 2));
      await tester.pumpAndSettle();
      final line60 = text.indexOf('Line 60 of');
      expect(selection().baseOffset, inInclusiveRange(line60, line60 + 10));

      final before = selection();
      await tester.tapAt(tester.getRect(row).centerLeft + const Offset(200, 0));
      await tester.pumpAndSettle();
      expect(selection(), before);
      await putLineAt(tester, 70, tester.getRect(bar).top + 4);
      await tester.tapAt(tester.getRect(bar).center);
      await tester.pumpAndSettle();
      expect(selection(), before);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    "in Focus mode a line wholly above the field, under the window's top "
    'edge, is still drawn there',
    (tester) async {
      await pump(tester, body: long);
      await press(tester, ShortcutAction.focusMode);
      final rowHeight = field(tester).layout.rowHeight;
      expect(words(tester).top, greaterThan(rowHeight + 2));
      final above = words(tester).top - rowHeight - 2;
      await putLineAt(tester, 40, above);
      expect(drawnTops(tester), contains(moreOrLessEquals(above)));
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets('at the top of a note the title moves to its place in one short '
      'movement, and comes back to exactly where it was', (tester) async {
    await pump(tester, body: long);
    scrollOf(tester).jumpTo(0);
    await tester.pumpAndSettle();
    final rest = lineAt(tester, 0);

    await press(tester, ShortcutAction.focusMode);
    final place = lineAt(tester, 0);
    expect(place, lessThan(rest));
    expect(scrollOf(tester).offset, 0);

    await press(tester, ShortcutAction.focusMode);
    expect(lineAt(tester, 0), rest);

    // Partly scrolled under the row: as far as it can, the note moves
    // up, and turning it off again puts it back where it was.
    scrollOf(tester).jumpTo(20);
    await tester.pumpAndSettle();
    final partway = lineAt(tester, 3);
    await press(tester, ShortcutAction.focusMode);
    expect(scrollOf(tester).offset, 0);
    await press(tester, ShortcutAction.focusMode);
    expect(scrollOf(tester).offset, 20);
    expect(lineAt(tester, 3), partway);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets(
    'turned on at the top in a wide window and off again in a narrow one, '
    'the note is back at its top under the taller row',
    (tester) async {
      await pump(tester, size: const Size(1280, 860), body: long);
      scrollOf(tester).jumpTo(0);
      await tester.pumpAndSettle();
      await press(tester, ShortcutAction.focusMode);
      tester.view.physicalSize = const Size(400, 720);
      await tester.pumpAndSettle();
      await press(tester, ShortcutAction.focusMode);
      expect(scrollOf(tester).offset, 0);
      expect(
        words(tester).top,
        RowInset.of(tester.element(find.byType(NoteField).first)) +
            EditorMetrics.headRoom(const Size(400, 720)),
      );
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    'in a small window a note taller than it opens in Focus mode as it does '
    'without, at its caret, and scrolled to its top the title sits whole one '
    'margin below the edge',
    (tester) async {
      const size = Size(400, 520);
      await pump(tester, size: size, body: long);
      // The app opens a note with the caret where it was left, at the end
      // of one just written, and scrolls it into view: Focus mode or not.
      void caretInView() {
        final last = field(tester).layout.length - 1;
        expect(scrollOf(tester).offset, greaterThan(0));
        expect(lineAt(tester, last), inInclusiveRange(0, size.height));
      }

      caretInView();
      await tester.pumpWidget(const SizedBox());
      store.data['justTheNote.v1'] = true;
      await pump(tester, size: size, fresh: false);
      expect(prefs.focusMode, isTrue);
      caretInView();
      scrollOf(tester).jumpTo(0);
      await tester.pumpAndSettle();
      final top = TopEdge.windowEdge + EditorMetrics.headRoom(size);
      expect(top, 56);
      expect(lineAt(tester, 0), top);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets('the movement is short, and drawn at once with Reduce Motion', (
    tester,
  ) async {
    await pump(tester, body: long);
    scrollOf(tester).jumpTo(0);
    await tester.pumpAndSettle();
    final rest =
        tester.getTopLeft(find.byType(NoteField).first).dy +
        field(tester).lineTop(0)!;

    Future<double> drawnAfter(Duration time) async {
      final binding = shortcuts.bindingFor(ShortcutAction.focusMode)!;
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(
        binding.meta
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft,
      );
      await tester.sendKeyEvent(binding.logicalKey);
      await tester.sendKeyUpEvent(
        binding.meta
            ? LogicalKeyboardKey.metaLeft
            : LogicalKeyboardKey.controlLeft,
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      await tester.pump(time);
      final box = tester.renderObject<RenderBox>(find.byType(NoteField).first);
      return box.localToGlobal(Offset(0, field(tester).lineTop(0)!)).dy;
    }

    final midway = await drawnAfter(const Duration(milliseconds: 60));
    await tester.pumpAndSettle();
    final place = lineAt(tester, 0);
    expect(midway, lessThan(rest));
    expect(midway, greaterThan(place));
    await press(tester, ShortcutAction.focusMode);

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpAndSettle();
    expect(await drawnAfter(Duration.zero), place);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('the caret never ends up under the row as it comes back', (
    tester,
  ) async {
    await pump(tester, body: long);
    await press(tester, ShortcutAction.focusMode);
    scrollOf(tester).jumpTo(600);
    await tester.pumpAndSettle();
    // The caret on the first line in view, where the row is about to go.
    final state = field(tester);
    final first = List.generate(
      state.layout.length,
      (i) => i,
    ).firstWhere((i) => state.lineTop(i)! >= 0);
    final text = state.widget.controller.text;
    var offset = 0;
    for (var i = 0; i < first; i++) {
      offset = text.indexOf('\n', offset) + 1;
    }
    state.widget.controller.selection = TextSelection.collapsed(offset: offset);
    await tester.pumpAndSettle();

    await press(tester, ShortcutAction.focusMode);
    final caret = field(tester).caretRectAt(TextPosition(offset: offset))!;
    expect(caret.top, greaterThanOrEqualTo(0), reason: 'below the row');
    expect(noteHasKeyboard(), isTrue);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets(
    'pointing at the top brings the row over the note with its own soft '
    'edge, and the scrolled words stay put',
    (tester) async {
      await pump(tester, body: long);
      await press(tester, ShortcutAction.focusMode);
      scrollOf(tester).jumpTo(600);
      await tester.pumpAndSettle();
      final line = field(tester).layout.length ~/ 2;
      final before = lineAt(tester, line);

      final mouse = await mouseAt(tester, const Offset(600, 400));
      await restAtTop(tester, mouse);
      await tester.pumpAndSettle();
      expect(rowShown(tester), isTrue);
      expect(find.byType(RowEdge), findsOneWidget);
      expect(find.byType(TopEdge), findsOneWidget);
      expect(lineAt(tester, line), before);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    'search finds it by its name, its old name and the words for it',
    (tester) async {
      await pump(tester);
      final keys = shortcuts.bindingFor(ShortcutAction.focusMode)!;
      for (final words in [
        'focus',
        'Focus mode',
        'just the note',
        'distraction',
        'full',
        'zen',
      ]) {
        await press(tester, ShortcutAction.findNotes);
        await tester.enterText(
          find.descendant(
            of: find.byType(CommandMenu),
            matching: find.byType(EditableText),
          ),
          words,
        );
        await tester.pumpAndSettle();
        // Its row, with its keys beside it.
        final row = find.ancestor(
          of: find.descendant(
            of: find.byType(CommandMenu),
            matching: find.text(keys.keycapLabel),
          ),
          matching: find.byWidgetPredicate(
            (widget) => find
                .descendant(
                  of: find.byWidget(widget),
                  matching: find.text('Focus mode'),
                )
                .evaluate()
                .isNotEmpty,
          ),
        );
        expect(row, findsWidgets, reason: words);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
      }
    },
    variant: TargetPlatformVariant.desktop(),
  );

  group('from 1.37.0, where it was called Just the note', () {
    testWidgets('it opens on or off as it was left', (tester) async {
      store.data['justTheNote.v1'] = true;
      await pump(tester);
      expect(prefs.focusMode, isTrue);
      expect(rail, findsNothing);
    }, variant: TargetPlatformVariant.desktop());

    test('keys the person set for it stay theirs', () {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
      const own = ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyF,
        physicalKey: PhysicalKeyboardKey.keyF,
        meta: true,
        alt: true,
      );
      store.data['shortcuts.v1'] = {'justTheNote': own.toJson()};
      shortcuts.load();
      expect(shortcuts.bindingFor(ShortcutAction.focusMode), own);

      // Written back under its new name, and still found after that.
      shortcuts.clear(ShortcutAction.toggleResults);
      final saved = store.data['shortcuts.v1']! as Map;
      expect(saved['focusMode'], own.toJson());
      final again = ShortcutPrefs(store)..load();
      expect(again.bindingFor(ShortcutAction.focusMode), own);
    });

    test('keys the person took away stay away, and the shipped ones stay', () {
      store.data['shortcuts.v1'] = {'justTheNote': 'unbound'};
      shortcuts.load();
      expect(shortcuts.bindingFor(ShortcutAction.focusMode), isNull);

      store.data['shortcuts.v1'] = <String, Object?>{};
      shortcuts.load();
      expect(
        shortcuts.bindingFor(ShortcutAction.focusMode),
        ShortcutPrefs.defaultFor(ShortcutAction.focusMode),
      );
      final keys = shortcuts.bindingFor(ShortcutAction.focusMode)!;
      expect(keys.logicalKey, LogicalKeyboardKey.keyS);
      expect(keys.shift, isTrue);
    });
  });

  group('Esc (KAP-1040)', () {
    /// Presses Escape once, and says whether anything in the app took it.
    Future<bool> escape(WidgetTester tester) async {
      final took = await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      return took;
    }

    bool everythingBack(WidgetTester tester) =>
        rail.evaluate().isNotEmpty && listOnScreen(tester) && rowShown(tester);

    testWidgets(
      'from the note it turns Focus mode off as its keys do: everything back, '
      'the words where they were and the keyboard still in the note',
      (tester) async {
        await pump(tester);
        final before = words(tester);
        await press(tester, ShortcutAction.focusMode);
        expect(prefs.focusMode, isTrue);

        await escape(tester);
        expect(prefs.focusMode, isFalse);
        expect(everythingBack(tester), isTrue);
        expect(bar, findsOneWidget);
        expect(words(tester), before);
        expect(noteHasKeyboard(), isTrue);
        expect(prefs.sidebarVisible, isTrue);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    for (final (space, name) in [
      (ShortcutAction.showTasks, 'Tasks'),
      (ShortcutAction.showCalendar, 'Calendar'),
      (ShortcutAction.showDrawings, 'Drawings'),
    ]) {
      testWidgets('from $name it turns Focus mode off too', (tester) async {
        await pump(tester);
        await press(tester, space);
        await press(tester, ShortcutAction.focusMode);
        expect(rail, findsNothing);

        await escape(tester);
        expect(prefs.focusMode, isFalse);
        expect(rail, findsOneWidget);
        expect(rowShown(tester), isTrue);
      }, variant: TargetPlatformVariant.desktop());
    }

    testWidgets(
      'in Tasks the pair is part of the page: with "Which is more important?" '
      'showing, Esc closes Add a task, the next Esc ends Focus mode, and no '
      'task changes',
      (tester) async {
        await notes.load();
        final library = TaskLibrary(
          notes: notes,
          store: store,
          storage: MemoryDocStorage(),
        );
        await library.load();
        notes.create(body: 'Tasks\n☐ Call Arjun\n☐ Book the room');
        await library.reconcileNow();
        await pump(tester, tasks: library);
        await press(tester, ShortcutAction.showTasks);
        await press(tester, ShortcutAction.focusMode);

        final question = find.text('Which is more important?');
        final adding = find.text('Description');
        final pair = find.byKey(const ValueKey('tasks-pair-left'));
        expect(question, findsOneWidget);
        expect(adding, findsOneWidget, reason: 'Add a task has the keys');
        String tasksNow() => [
          for (final entry in library.index.entries)
            '${entry.anchor} ${entry.doNow.v} ${entry.doNow.at}',
        ].join('\n');
        final before = tasksNow();
        expect(library.chosenOver, isNull);
        expect(find.text('esc'), findsNothing, reason: 'no key names esc');

        await escape(tester);
        expect(adding, findsNothing);
        expect(prefs.focusMode, isTrue);
        expect(question, findsOneWidget);

        await escape(tester);
        expect(prefs.focusMode, isFalse);
        expect(rail, findsOneWidget);
        expect(question, findsOneWidget);
        expect(pair, findsOneWidget);
        expect(library.chosenOver, isNull);
        expect(tasksNow(), before);
        expect(library.index.entries.where((entry) => entry.doNow.v), isEmpty);

        // With Focus mode off, esc on the pair changes no task either
        // (KAP-1049): only ↵ or Stop choosing stops choosing.
        await escape(tester);
        expect(question, findsOneWidget);
        expect(library.chosenOver, isNull);
        expect(tasksNow(), before);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'in Tasks, going through old tasks counts as open: Esc stops it, as in '
      '1.38.0, its Stop keeps esc, and the next Esc ends Focus mode',
      (tester) async {
        await notes.load();
        var ago = const Duration(days: 20);
        final library = TaskLibrary(
          notes: notes,
          store: store,
          storage: MemoryDocStorage(),
          now: () => DateTime.now().subtract(ago),
        );
        await library.load();
        notes.create(
          body: 'Errands\n☐ Errand 1\n☐ Errand 2\n☐ Errand 3\n☐ Errand 4',
        );
        await library.reconcileNow();
        ago = Duration.zero;
        notes.create(body: 'Fresh\n☐ New today');
        await library.reconcileNow();
        await pump(tester, tasks: library);
        await press(tester, ShortcutAction.showTasks);
        await press(tester, ShortcutAction.focusMode);
        await escape(tester);
        expect(find.text('Description'), findsNothing);
        expect(prefs.focusMode, isTrue);

        await tester.tap(find.byKey(const ValueKey('tasks-old-offer')));
        await tester.pumpAndSettle();
        final review = find.byKey(const ValueKey('tasks-review'));
        expect(review, findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('tasks-review-stop')),
            matching: find.text('esc'),
          ),
          findsOneWidget,
        );
        String tasksNow() => [
          for (final entry in library.index.entries)
            '${entry.anchor} ${entry.doNow.v} ${entry.doNow.at}',
        ].join('\n');
        final before = tasksNow();
        final bodies = [for (final note in notes.allNotes) note.body];

        await escape(tester);
        expect(review, findsNothing);
        expect(prefs.focusMode, isTrue);
        expect(prefs.oldTasksAsked, isNotNull);

        await escape(tester);
        expect(prefs.focusMode, isFalse);
        expect(rail, findsOneWidget);
        expect(tasksNow(), before);
        expect([for (final note in notes.allNotes) note.body], bodies);
        expect(library.chosenOver, isNull);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'with Focus mode off, Esc does and passes on what it did before: in '
      'Calendar and Drawings it goes on to the system, so a Mac in full '
      'screen leaves it',
      (tester) async {
        await pump(tester);
        final mac = defaultTargetPlatform == TargetPlatform.macOS;
        // What 1.38.0 answers, on each page: a note's field keeps Escape
        // on Windows and Linux, and hands it to the system on a Mac.
        for (final (space, kept) in [
          (ShortcutAction.showNotes, !mac),
          (ShortcutAction.showTasks, !mac),
          (ShortcutAction.showCalendar, false),
          (ShortcutAction.showDrawings, false),
        ]) {
          await press(tester, space);
          expect(await escape(tester), kept, reason: '$space');
          expect(prefs.focusMode, isFalse);
          expect(rail, findsOneWidget);
        }
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'whatever is open closes first, one thing a press, and Focus mode stays '
      'on until a press closes nothing',
      (tester) async {
        await pump(tester);
        await press(tester, ShortcutAction.focusMode);
        final mouse = await mouseAt(tester, const Offset(600, 400));

        // The find bar.
        await press(tester, ShortcutAction.findInNote);
        expect(find.byType(NoteFindBar), findsOneWidget);
        await escape(tester);
        expect(find.byType(NoteFindBar), findsNothing);
        expect(prefs.focusMode, isTrue);

        // The find bar and the rail brought back at the edge: the find bar,
        // which holds the keyboard, first.
        await press(tester, ShortcutAction.findInNote);
        await railBack(tester, mouse);
        await escape(tester);
        expect(find.byType(NoteFindBar), findsNothing);
        expect(rail.hitTestable(), findsOneWidget);
        await escape(tester);
        expect(rail.hitTestable(), findsNothing);
        expect(prefs.focusMode, isTrue);
        expect(noteHasKeyboard(), isTrue);

        // The row brought back at the top.
        await restAtTop(tester, mouse);
        await tester.pumpAndSettle();
        expect(rowShown(tester), isTrue);
        await escape(tester);
        expect(rowShown(tester), isFalse);
        expect(prefs.focusMode, isTrue);

        // A menu over the window, More's.
        await restAtTop(tester, mouse);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('page-more')));
        await tester.pumpAndSettle();
        expect(find.text('Focus mode'), findsOneWidget);
        await escape(tester);
        expect(find.text('Focus mode'), findsNothing);
        expect(prefs.focusMode, isTrue);
        await mouse.moveTo(const Offset(600, 400));
        await tester.pump(EdgeReveal.leaveAfter);
        await tester.pumpAndSettle();

        // Quick find.
        await press(tester, ShortcutAction.findNotes);
        expect(find.byType(CommandMenu), findsOneWidget);
        await escape(tester);
        expect(find.byType(CommandMenu), findsNothing);
        expect(prefs.focusMode, isTrue);

        // The notes list opened over the note with its keys.
        await press(tester, ShortcutAction.toggleSidebar);
        expect(listOnScreen(tester), isTrue);
        await escape(tester);
        expect(listOnScreen(tester), isFalse);
        expect(prefs.focusMode, isTrue);
        expect(noteHasKeyboard(), isTrue);

        // Now nothing is open.
        await escape(tester);
        expect(prefs.focusMode, isFalse);
        expect(everythingBack(tester), isTrue);
        expect(noteHasKeyboard(), isTrue);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'a held key closes one thing: its repeats are not more presses',
      (tester) async {
        await pump(tester);
        await press(tester, ShortcutAction.focusMode);
        await press(tester, ShortcutAction.findInNote);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        for (var i = 0; i < 5; i++) {
          await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
          await tester.pump(const Duration(milliseconds: 30));
        }
        await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(find.byType(NoteFindBar), findsNothing);
        expect(prefs.focusMode, isTrue);

        // Held with nothing open, it turns the mode off once, and its
        // repeats don't take anything that comes back after.
        await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
        await tester.pump();
        expect(prefs.focusMode, isFalse);
        await press(tester, ShortcutAction.focusMode);
        for (var i = 0; i < 5; i++) {
          await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
          await tester.pump(const Duration(milliseconds: 30));
        }
        await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(prefs.focusMode, isTrue);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets(
      'while an input method is putting a word together, Esc is its own',
      (tester) async {
        await pump(tester);
        await press(tester, ShortcutAction.focusMode);
        final field = tester.state<NoteFieldState>(
          find.byType(NoteField).first,
        );
        final value = field.currentTextEditingValue;
        final at = value.selection.baseOffset;
        field.updateEditingValueWithDeltas([
          TextEditingDeltaInsertion(
            oldText: value.text,
            textInserted: 'ka',
            insertionOffset: at,
            selection: TextSelection.collapsed(offset: at + 2),
            composing: TextRange(start: at, end: at + 2),
          ),
        ]);
        await tester.pump();
        expect(field.currentTextEditingValue.composing.isCollapsed, isFalse);

        await escape(tester);
        expect(prefs.focusMode, isTrue);

        final now = field.currentTextEditingValue;
        field.updateEditingValueWithDeltas([
          TextEditingDeltaNonTextUpdate(
            oldText: now.text,
            selection: now.selection,
            composing: TextRange.empty,
          ),
        ]);
        await tester.pump();
        await escape(tester);
        expect(prefs.focusMode, isFalse);
      },
      variant: TargetPlatformVariant.desktop(),
    );

    testWidgets('Esc with Shift, Ctrl, Alt or Cmd held is not ours', (
      tester,
    ) async {
      await pump(tester);
      await press(tester, ShortcutAction.focusMode);
      for (final modifier in [
        LogicalKeyboardKey.shiftLeft,
        LogicalKeyboardKey.controlLeft,
        LogicalKeyboardKey.altLeft,
        LogicalKeyboardKey.metaLeft,
      ]) {
        await tester.sendKeyDownEvent(modifier);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.sendKeyUpEvent(modifier);
        await tester.pumpAndSettle();
        expect(prefs.focusMode, isTrue, reason: '$modifier');
      }
    }, variant: TargetPlatformVariant.desktop());

    testWidgets('a shortcut the person set to Esc wins', (tester) async {
      await pump(tester);
      shortcuts.update(
        ShortcutAction.findNotes,
        const ShortcutBinding(
          logicalKey: LogicalKeyboardKey.escape,
          physicalKey: PhysicalKeyboardKey.escape,
        ),
      );
      await tester.pumpAndSettle();
      await press(tester, ShortcutAction.focusMode);

      await escape(tester);
      expect(find.byType(CommandMenu), findsOneWidget);
      expect(prefs.focusMode, isTrue);
    }, variant: TargetPlatformVariant.desktop());

    testWidgets(
      'a tooltip showing is no reason to press twice: one press turns it off',
      (tester) async {
        await pump(tester);
        await press(tester, ShortcutAction.showTasks);
        await press(tester, ShortcutAction.focusMode);
        final tip = find.byType(Tooltip).hitTestable().first;
        final message = tester.widget<Tooltip>(tip).message!;
        final mouse = await mouseAt(tester, const Offset(600, 400));
        await mouse.moveTo(tester.getCenter(tip));
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(find.text(message), findsOneWidget);

        await escape(tester);
        expect(prefs.focusMode, isFalse);
        expect(find.text(message), findsNothing);
      },
      variant: TargetPlatformVariant.desktop(),
    );
  });
}
