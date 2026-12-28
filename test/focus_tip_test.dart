import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/core/toast.dart';
import 'package:kapy_notes/core/window_chrome.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/update_checker.dart';
import 'package:kapy_notes/ui/editor/note_find.dart' show NoteFindBar;
import 'package:kapy_notes/ui/editor/note_sliver.dart' show RenderNoteLine;
import 'package:kapy_notes/ui/focus_mode.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ask_bar.dart' show KapyPageBar;
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'test_fonts.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'focus-tip-test.json');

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

/// Focus mode's one tip (KAP-1032): shown once on a device, under the way to
/// the notes list, when somebody has just hidden the list themselves or
/// pauses after a long stretch of writing in one note; never in the first
/// session, during the first-run steps, to somebody who has used Focus
/// mode, while they type, over a menu or Settings, or beside an update.
void main() {
  setUpAll(loadTestFonts);

  late _MemoryStore store;
  late NotesStore notes;
  late LayoutPrefs prefs;
  late ShortcutPrefs shortcuts;

  final tip = find.byType(FocusTip);

  setUp(() {
    store = _MemoryStore();
    notes = NotesStore(store);
    prefs = LayoutPrefs(store);
    shortcuts = ShortcutPrefs(store);
    WindowChrome.debugReset();
  });

  /// The app as it opens in a later session, past its first-run steps,
  /// with the list beside the note, unless told otherwise.
  Future<void> pump(
    WidgetTester tester, {
    int sessionsBefore = 1,
    bool setupDone = true,
    UpdateChecker? updates,
    Size size = const Size(1100, 760),
  }) async {
    AppPlatform.debugTargetPlatformOverride = defaultTargetPlatform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data[Onboarding.setupKey] = setupDone;
    store.data['focusModeTipSessions.v1'] = sessionsBefore;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await notes.load();
    notes.create(body: 'Groceries\nMilk and bread');
    prefs.load();
    if (!prefs.sidebarVisible) prefs.toggleSidebar();
    shortcuts.load();
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: RatesRepository(store),
        prefs: prefs,
        shortcuts: shortcuts,
        updates: updates,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, ShortcutAction action) async {
    final binding = shortcuts.bindingFor(action)!;
    final held = [
      if (binding.meta) LogicalKeyboardKey.metaLeft,
      if (binding.control) LogicalKeyboardKey.controlLeft,
      if (binding.shift) LogicalKeyboardKey.shiftLeft,
    ];
    for (final key in held) {
      await tester.sendKeyDownEvent(key);
    }
    await tester.sendKeyEvent(binding.logicalKey);
    for (final key in held.reversed) {
      await tester.sendKeyUpEvent(key);
    }
    await tester.pumpAndSettle();
  }

  /// Hides the list with its keys, and waits as long as the tip may.
  Future<void> hideList(WidgetTester tester) async {
    await press(tester, ShortcutAction.toggleSidebar);
    expect(prefs.sidebarVisible, isFalse);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  }

  Rect headline(WidgetTester tester) {
    final line = tester.allRenderObjects.whereType<RenderNoteLine>().first;
    return line.localToGlobal(Offset.zero) & line.size;
  }

  final askBar = find.byType(KapyPageBar);
  final turnOn = find.byKey(const ValueKey('focus-tip-turn-on'));
  final close = find.byKey(const ValueKey('focus-tip-close'));

  testWidgets(
    'hiding the list brings it to the page\'s foot, above the search bar and '
    'clear of the title, with the keys; its button turns Focus mode on, and '
    'no toast says it again',
    (tester) async {
      await pump(tester);
      await hideList(tester);
      expect(tip, findsOneWidget);
      final keys = shortcuts.bindingFor(ShortcutAction.focusMode)!;
      expect(find.text('Focus mode'), findsOneWidget);
      expect(find.text(FocusTip.message), findsOneWidget);
      expect(
        find.descendant(of: tip, matching: find.text(keys.keycapLabel)),
        findsOneWidget,
      );
      final card = tester.getRect(tip);
      final bar = tester.getRect(askBar);
      expect(card.bottom, lessThanOrEqualTo(bar.top));
      expect(card.top, greaterThan(headline(tester).bottom));
      expect((card.center.dx - bar.center.dx).abs(), lessThan(1));
      expect(store.data['focusModeTip.v1'], isTrue);

      await tester.tap(turnOn);
      await tester.pumpAndSettle();
      expect(prefs.focusMode, isTrue);
      expect(tip, findsNothing);
      // The tip said what Focus mode is, so no toast says it again, then or
      // later: one of the two, never both (KAP-1049).
      expect(find.byKey(const ValueKey('toast-surface')), findsNothing);
      await press(tester, ShortcutAction.focusMode);
      await press(tester, ShortcutAction.focusMode);
      expect(prefs.focusMode, isTrue);
      expect(find.byKey(const ValueKey('toast-surface')), findsNothing);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    'Focus mode turned on by its keys, with no tip shown, brings the toast '
    'centred on the page and as far above its foot as toasts stand with no '
    'bar',
    (tester) async {
      await pump(tester);
      await press(tester, ShortcutAction.focusMode);
      expect(prefs.focusMode, isTrue);
      expect(tip, findsNothing);
      // The rail and the bar have gone with the rest, so the page is the
      // whole window now (KAPY-330 L3).
      final toast = tester.getRect(find.byKey(const ValueKey('toast-surface')));
      expect((toast.center.dx - 1100 / 2).abs(), lessThan(1));
      expect(toast.bottom, closeTo(760 - 24, 1));
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets('it waits while a toast is up, and gives way to a new one', (
    tester,
  ) async {
    await pump(tester);
    Toast.show(tester.element(askBar), 'Copied');
    await tester.pumpAndSettle();
    await hideList(tester);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(tip, findsNothing, reason: 'a toast is up');

    Toast.debugTimeUp();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(tip, findsOneWidget);

    Toast.show(tester.element(askBar), 'Copied');
    await tester.pumpAndSettle();
    expect(tip, findsNothing, reason: 'the toast takes its place');
    expect(find.text('Copied'), findsOneWidget);
    Toast.debugTimeUp();
    await tester.pumpAndSettle();
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('Tab reaches Turn on and ×', (tester) async {
    await pump(tester);
    await hideList(tester);
    expect(tip, findsOneWidget);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    final reached = <String>{};
    for (var i = 0; i < 60 && reached.length < 2; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus?.context;
      if (focused == null) continue;
      for (final (name, finder) in [('turn on', turnOn), ('close', close)]) {
        final target = finder.evaluate().single;
        var inside = identical(focused, target);
        focused.visitAncestorElements((element) {
          if (identical(element, target)) inside = true;
          return !inside;
        });
        if (inside) reached.add(name);
      }
    }
    expect(reached, {'turn on', 'close'});
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets(
    'lies flat in a wide page, even with text at 1.5×: words, then Turn on, '
    'its keys and ×',
    (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(tester);
      await hideList(tester);
      final words = tester.getRect(find.text(FocusTip.message));
      final button = tester.getRect(turnOn);
      expect(button.left, greaterThan(words.right));
      expect(button.top, lessThan(words.bottom));
      final keys = shortcuts.bindingFor(ShortcutAction.focusMode)!;
      final keycap = tester.getRect(
        find.descendant(of: tip, matching: find.text(keys.keycapLabel)),
      );
      expect(keycap.left, greaterThan(button.right));
      expect(tester.getRect(close).left, greaterThan(keycap.right));
      expect(
        tester.getRect(tip).bottom,
        lessThanOrEqualTo(tester.getRect(askBar).top),
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
  testWidgets('once per device: closed, it never comes back', (tester) async {
    await pump(tester);
    await hideList(tester);
    expect(tip, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('focus-tip-close')));
    await tester.pumpAndSettle();
    expect(tip, findsNothing);
    expect(prefs.focusMode, isFalse);

    await press(tester, ShortcutAction.toggleSidebar);
    await hideList(tester);
    expect(tip, findsNothing);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('Escape closes it, and a screen reader hears it as it comes', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pump(tester);
    await hideList(tester);
    expect(tip, findsOneWidget);
    expect(
      tester.takeAnnouncements().map((a) => a.message),
      contains(
        'Tip: Focus mode. ${FocusTip.message} '
        '${shortcuts.bindingFor(ShortcutAction.focusMode)!.keycapLabel} '
        'turns it on.',
      ),
    );
    expect(find.bySemanticsLabel('Close tip'), findsOneWidget);
    expect(find.bySemanticsLabel('Turn on'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(tip, findsNothing);
    semantics.dispose();
  }, variant: TargetPlatformVariant.desktop());

  testWidgets(
    'what is open nearer the person takes Escape first: the find bar closes, '
    'then the tip with the next press, and Focus mode stays off',
    (tester) async {
      await pump(tester);
      await hideList(tester);
      expect(tip, findsOneWidget);
      await press(tester, ShortcutAction.findInNote);
      expect(find.byType(NoteFindBar), findsOneWidget);
      expect(tip, findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(NoteFindBar), findsNothing);
      expect(tip, findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(tip, findsNothing);
      expect(prefs.focusMode, isFalse);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets('its own keys turn Focus mode on and put it away', (
    tester,
  ) async {
    await pump(tester);
    await hideList(tester);
    expect(tip, findsOneWidget);
    await press(tester, ShortcutAction.focusMode);
    expect(prefs.focusMode, isTrue);
    expect(tip, findsNothing);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('never in the first session', (tester) async {
    await pump(tester, sessionsBefore: 0);
    await hideList(tester);
    expect(tip, findsNothing);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('never during the first-run steps', (tester) async {
    await pump(tester, setupDone: false);
    await press(tester, ShortcutAction.toggleSidebar);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(tip, findsNothing);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('never for somebody who has used Focus mode, here or in 1.37.0', (
    tester,
  ) async {
    store.data['justTheNoteHints.v1'] = 1;
    await pump(tester);
    await hideList(tester);
    expect(tip, findsNothing);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('never while typing: it waits for a pause', (tester) async {
    await pump(tester);
    await press(tester, ShortcutAction.toggleSidebar);
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.pump(const Duration(milliseconds: 900));
      expect(tip, findsNothing);
    }
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(tip, findsOneWidget);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets('never over a menu: it waits for the menu to close', (
    tester,
  ) async {
    await pump(tester);
    await press(tester, ShortcutAction.toggleSidebar);
    await tester.tap(find.byKey(const ValueKey('page-more')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    expect(tip, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(tip, findsOneWidget);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets(
    'somebody who never hides the list gets it at a pause after a long '
    'stretch of writing in one note',
    (tester) async {
      await pump(tester);
      // Nine and a half minutes of writing with short breaks: not yet.
      for (var i = 0; i < 38; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
        await tester.pump(const Duration(seconds: 15));
      }
      expect(tip, findsNothing);
      // A gap longer than half a minute starts the stretch again.
      await tester.pump(const Duration(seconds: 40));
      for (var i = 0; i < 39; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
        await tester.pump(const Duration(milliseconds: 15400));
      }
      expect(tip, findsNothing, reason: 'still typing');
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(tip, findsOneWidget);
      expect(prefs.sidebarVisible, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets(
    'never over Settings, where What\'s new is: it waits for Settings to close',
    (tester) async {
      await pump(tester);
      await press(tester, ShortcutAction.toggleSidebar);
      await tester.tap(find.byKey(const ValueKey('rail-settings')));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(tip, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(tip, findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('never beside an update that is waiting', (tester) async {
    store.data['updates.v1'] = {
      'available': {
        'version': '1.0.1',
        'build': 2,
        'notesUrl': 'https://example.test/notes',
      },
      'checkedAt': DateTime.now().toIso8601String(),
    };
    final updates = UpdateChecker(
      store,
      client: MockClient(
        (_) async => throw StateError('no network in this test'),
      ),
      packageInfo: PackageInfo(
        appName: 'Kapy Notes',
        packageName: 'com.kapybara.kapynotes',
        version: '1.0.0',
        buildNumber: '1',
      ),
    );
    await pump(tester, updates: updates);
    expect(updates.hasUpdate, isTrue);
    await hideList(tester);
    await tester.pump(const Duration(seconds: 70));
    await tester.pumpAndSettle();
    expect(tip, findsNothing);
    expect(store.data['focusModeTip.v1'], isNot(isTrue));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets(
    'in a narrow window Turn on goes under the words, and the card stays in '
    'the page, clear of the title',
    (tester) async {
      await pump(tester, size: const Size(400, 760));
      for (var i = 0; i < 42; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
        await tester.pump(const Duration(seconds: 15));
      }
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
      expect(tip, findsOneWidget);
      final card = tester.getRect(tip);
      final bar = tester.getRect(askBar);
      expect(card.top, greaterThan(headline(tester).bottom));
      expect(card.bottom, lessThanOrEqualTo(bar.top));
      expect(card.left, greaterThanOrEqualTo(bar.left - 1));
      expect(card.right, lessThanOrEqualTo(bar.right + 1));
      expect(
        tester.getRect(turnOn).top,
        greaterThan(tester.getRect(find.text(FocusTip.message)).bottom),
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );
}
