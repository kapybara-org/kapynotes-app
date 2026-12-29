// Keys reach the app after Quick find closes, or the list opens over the
// page, on a real Mac with accessibility on, as VoiceOver and many other
// apps turn it on. There Flutter's text input sits inside a native field
// that leaves the window with its Flutter field, and on 1.38.1 it left the
// window itself holding the keyboard: ⌘S, ⌘K and esc did nothing until a
// note was clicked (KAPY-116). MainFlutterWindow.keepKeysInFlutter gives the
// keyboard back. This first shows the keys dying with it off, then that each
// key arrives exactly once with it on: at an ordinary width and at 400, with
// the list over the page at 700, after a switch to another app and back, in
// a field under a Japanese or Hindi input source where this Mac has one, and
// not at all while an AppKit alert is up.
//
// The keys go through AppKit from NSApp.sendEvent down, as the keyboard's
// do, menus and key equivalents included. Debug builds only: they come from
// a debug-only channel in the runner.
//
//   flutter drive --driver test_driver/integration_test.dart \
//     --target integration_test/keys_after_find_test.dart -d macos \
//     --dart-define=KAPYNOTES_SYNC=false

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/ui/command_menu.dart';
import 'package:window_manager/window_manager.dart';

import 'offline_binding.dart';
import 'rates_support.dart';
import 'screenshot.dart';

class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'keys-after-find-integration.json');

  @override
  Future<void> load() async {}

  @override
  Future<void> flush() async {}

  @override
  void put(String key, Object? value) => data[key] = value;
}

const _keys = MethodChannel('kapynotes/test_keys');

/// macOS key codes.
const _keyS = 1;
const _keyK = 40;
const _keyA = 0;
const _escape = 53;

/// Input sources to try in a field, where this Mac has them.
const _inputSources = [
  'com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese',
  'com.apple.keylayout.Devanagari-QWERTY',
  'com.apple.keylayout.Devanagari',
];

void main() {
  offlineBinding();

  testWidgets('keys reach the app after Quick find closes, with accessibility '
      'on', (tester) async {
    await windowManager.ensureInitialized();
    Future<void> width(double width) =>
        windowManager.setBounds(const Offset(80, 80) & Size(width, 800));
    await width(1280);
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final notes = NotesStore(store);
    final prefs = LayoutPrefs(store)..load();
    final shortcuts = ShortcutPrefs(store)..load();
    await notes.load();
    notes.create(body: 'Lisbon trip budget\nFlights 420');
    if (!prefs.sidebarVisible) prefs.toggleSidebar();
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: shortcuts,
      ),
    );

    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
    }

    await settle();

    // What reaches Flutter at all, before anything in it acts on a key.
    var commandS = 0;
    var commandK = 0;
    var escape = 0;
    bool count(KeyEvent event) {
      if (event is! KeyDownEvent) return false;
      final command = HardwareKeyboard.instance.isMetaPressed;
      // ignore: avoid_print
      print(
        'KEYS down ${event.logicalKey.debugName}${command ? ' with ⌘' : ''}',
      );
      if (command && event.logicalKey == LogicalKeyboardKey.keyS) commandS++;
      if (command && event.logicalKey == LogicalKeyboardKey.keyK) commandK++;
      if (event.logicalKey == LogicalKeyboardKey.escape) escape++;
      return false;
    }

    HardwareKeyboard.instance.addHandler(count);
    addTearDown(() => HardwareKeyboard.instance.removeHandler(count));
    var listSwitches = 0;
    var listShown = prefs.sidebarVisible;
    void listChanged() {
      if (prefs.sidebarVisible == listShown) return;
      listShown = prefs.sidebarVisible;
      listSwitches++;
    }

    prefs.addListener(listChanged);
    addTearDown(() => prefs.removeListener(listChanged));
    void reset() => commandS = commandK = escape = listSwitches = 0;

    /// ⌘S reached the app once: through Flutter, or, where AppKit sends it
    /// there, through the menus' key equivalent (View › Hide Notes List),
    /// which switches the list. Says which way it came.
    void commandSOnce(String where) {
      // ignore: avoid_print
      print(
        'KEYS $where: ⌘S reached Flutter $commandS times, and the list '
        'switched $listSwitches times',
      );
      expect(
        commandS <= 1 && listSwitches <= 1 && commandS + listSwitches >= 1,
        isTrue,
        reason: '$where: ⌘S arrives once',
      );
    }

    Future<void> press(
      String characters,
      int keyCode, {
      bool command = false,
    }) async {
      await _keys.invokeMethod<void>('press', {
        'characters': characters,
        'keyCode': keyCode,
        'command': command,
      });
      await settle();
    }

    Future<String> holder() async =>
        (await _keys.invokeMethod<String>('keyboardHolder'))!;

    final quickFind = find.byType(CommandMenu);

    /// Pumps until [done], for up to 4 seconds: a sheet at a narrow width
    /// takes longer to go than the menu at a wide one.
    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 40 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
    }

    bool open() => quickFind.evaluate().isNotEmpty;

    /// ⌘K, a letter, ⌘S in the field, then esc: Quick find opens, takes
    /// the letter, and closes, each key arriving once.
    /// Without [handBack], the hand-back is off from just before esc, so
    /// only the close itself can lose the keys.
    /// With [commandSInField] false, no ⌘S in the field: where the list
    /// doesn't fit beside the page, ⌘S opens it over the page as well, and
    /// after a switch back the press may find no key window and go through
    /// the menus' key equivalents, which tests the test.
    Future<void> findAndClose(
      String where, {
      bool handBack = true,
      bool commandSInField = true,
    }) async {
      reset();
      await press('k', _keyK, command: true);
      await until(open);
      expect(commandK, 1, reason: '$where: ⌘K arrives once');
      expect(quickFind, findsOneWidget, reason: '$where: ⌘K opens Quick find');
      await press('a', _keyA);
      if (commandSInField) {
        await press('s', _keyS, command: true);
        commandSOnce('$where, in the field');
      }
      expect(quickFind, findsOneWidget, reason: '$where: still open');
      await screenshot('keys-after-find-$where-open');
      if (!handBack) {
        await _keys.invokeMethod<void>('keepsKeys', {'on': false});
      }
      await press('\u{1b}', _escape);
      await until(() => !open());
      if (open()) {
        await screenshot('keys-after-find-$where-still-open');
        // ignore: avoid_print
        print(
          'KEYS $where: still open, the keyboard is with ${await holder()}',
        );
      }
      expect(escape, 1, reason: '$where: esc arrives once');
      expect(quickFind, findsNothing, reason: '$where: esc closes Quick find');
    }

    // In front, where the runner lets it be.
    Future<void> inFront() async {
      // ignore: avoid_print
      print('KEYS ${await _keys.invokeMethod<String>('active')}');
    }

    await _keys.invokeMethod<void>('activate', {'on': true});
    await settle();
    await inFront();
    // ignore: avoid_print
    print('KEYS at launch the keyboard is with ${await holder()}');

    // Accessibility on, as VoiceOver turns it on.
    await _keys.invokeMethod<void>('accessibility', {'on': true});
    await settle();

    // 400 wide.
    await width(400);
    await settle();
    await findAndClose('400', commandSInField: false);
    reset();
    await press('k', _keyK, command: true);
    await until(open);
    expect((commandK, quickFind.evaluate().length), (1, 1), reason: '400: ⌘K');
    await press('\u{1b}', _escape);
    await until(() => !open());
    expect((escape, quickFind.evaluate().length), (1, 0), reason: '400: esc');

    // An ordinary width, where ⌘S switches the list beside the page once.
    await width(1280);
    await settle();
    await findAndClose('1280');
    reset();
    await press('s', _keyS, command: true);
    expect((commandS, listSwitches), (1, 1), reason: '1280: ⌘S after esc');
    await press('s', _keyS, command: true);
    expect((commandS, listSwitches), (2, 2), reason: '1280: and again');

    // 700 wide, the list over the page: ⌘S opens it and takes the keyboard
    // from the note, ⌘K still opens Quick find over it, and ⌘S shuts it.
    await width(700);
    await settle();
    reset();
    await press('s', _keyS, command: true);
    expect(commandS, 1, reason: '700: ⌘S opens the list over the page');
    await screenshot('keys-after-find-700-list-over');
    await findAndClose('700-list-over', commandSInField: false);
    reset();
    await press('s', _keyS, command: true);
    await press('k', _keyK, command: true);
    await until(open);
    expect((commandS, commandK), (1, 1), reason: '700: ⌘S then ⌘K');
    expect(quickFind, findsOneWidget, reason: '700: ⌘K opens Quick find');
    await press('\u{1b}', _escape);
    await until(() => !open());
    expect(quickFind, findsNothing);

    // Another app and back.
    await width(1280);
    await settle();
    await _keys.invokeMethod<void>('activate', {'on': false});
    await Future<void>.delayed(const Duration(seconds: 1));
    await _keys.invokeMethod<void>('activate', {'on': true});
    await settle();
    await inFront();
    await findAndClose('switched-back', commandSInField: false);
    reset();
    await press('s', _keyS, command: true);
    // Through Flutter or, with no key window, the menus' key equivalent
    // (View › Hide Notes List): either way, the list switches once.
    expect(listSwitches, 1, reason: 'after a switch back');
    expect(commandS, lessThanOrEqualTo(1), reason: 'after a switch back');

    // A field with the ordinary layout, after the switch back: the way ⌘S
    // comes in here tells the switch's part from the input source's below.
    await findAndClose('switched-back-in-field');

    // A field under another input source, where this Mac has one.
    final before = (await _keys.invokeMethod<String>('inputSource'))!;
    addTearDown(() => _keys.invokeMethod<bool>('inputSource', {'id': before}));
    for (final source in _inputSources) {
      final chosen = await _keys.invokeMethod<bool>('inputSource', {
        'id': source,
      });
      // ignore: avoid_print
      print('KEYS input source $source: ${chosen! ? 'in use' : 'not here'}');
      if (!chosen) continue;
      await settle();
      await findAndClose(source.split('.').last.toLowerCase());
      reset();
      await press('s', _keyS, command: true);
      commandSOnce('$source, after esc');
    }
    await _keys.invokeMethod<bool>('inputSource', {'id': before});

    // An alert AppKit puts up: its keys are its own, and none reach Flutter.
    reset();
    final answer = _keys.invokeMethod<String>('alert');
    await settle();
    await press('s', _keyS, command: true);
    await press('\u{1b}', _escape);
    expect(await answer, 'cancel', reason: 'esc is the alert\'s Cancel');
    expect((commandS, escape), (0, 0), reason: 'nothing reached Flutter');
    reset();
    await press('s', _keyS, command: true);
    commandSOnce('after the alert');

    // Last, without the hand-back, as 1.38.1 shipped: the window keeps the
    // keyboard and no key reaches Flutter. The next key with the hand-back
    // takes it back.
    await width(1280);
    await settle();
    await findAndClose('without', handBack: false);
    final lostTo = await holder();
    // ignore: avoid_print
    print('KEYS without the hand-back, the keyboard is with $lostTo');
    expect(lostTo, 'MainFlutterWindow', reason: 'as on 1.38.1');
    reset();
    await press('s', _keyS, command: true);
    await press('k', _keyK, command: true);
    expect((commandS, commandK), (0, 0), reason: 'no key reaches Flutter');
    expect(quickFind, findsNothing);
    await _keys.invokeMethod<void>('keepsKeys', {'on': true});
    reset();
    await press('s', _keyS, command: true);
    expect(commandS, 1, reason: 'with it, the next ⌘S arrives, once');
    expect(await holder(), 'FlutterView');

    // Only told: whether Quick find still closes with esc after the keys
    // were lost and taken back.
    reset();
    await press('k', _keyK, command: true);
    await until(open);
    await press('a', _keyA);
    await press('\u{1b}', _escape);
    await until(() => !open());
    // ignore: avoid_print
    print(
      'KEYS after taking the keys back, ⌘K ${commandK == 1 ? 'arrived' : 'lost'}'
      ', esc ${open() ? 'left Quick find open' : 'closed Quick find'}, the '
      'keyboard is with ${await holder()}',
    );
  });

  // KAPY-116 on 1.39.0's build: at 900 × 600 with accessibility on, ⌘S
  // opened the list, View › Hide Notes List shut it, and View › Focus Mode
  // three seconds later left Focus mode off. This takes the same steps with
  // the menu bar's own items, and says what changed Focus mode each time.
  testWidgets('View › Focus Mode leaves Focus mode on after ⌘S and Hide '
      'Notes List', (tester) async {
    await windowManager.ensureInitialized();
    await windowManager.setBounds(const Offset(80, 80) & const Size(900, 600));
    final store = _MemoryStore();
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    final notes = NotesStore(store);
    final prefs = LayoutPrefs(store)..load();
    final shortcuts = ShortcutPrefs(store)..load();
    await notes.load();
    notes.create(body: 'Quick find check');
    if (prefs.sidebarVisible) prefs.toggleSidebar();
    var focusMode = prefs.focusMode;
    void focusChanged() {
      if (prefs.focusMode == focusMode) return;
      focusMode = prefs.focusMode;
      final from = StackTrace.current.toString().split('\n').take(12);
      // ignore: avoid_print
      print(
        'KEYS Focus mode ${focusMode ? 'on' : 'off'}, from\n${from.join('\n')}',
      );
    }

    prefs.addListener(focusChanged);
    addTearDown(() => prefs.removeListener(focusChanged));
    await tester.pumpWidget(
      KapyNotesApp(
        store: store,
        notes: notes,
        rates: offlineRates(store),
        prefs: prefs,
        shortcuts: shortcuts,
      ),
    );

    Future<void> wait(Duration time) async {
      final end = DateTime.now().add(time);
      while (DateTime.now().isBefore(end)) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
    }

    Future<Object?> menu(String title) async {
      final chosen = await _keys.invokeMethod<Object?>('menu', {
        'title': title,
      });
      // ignore: avoid_print
      print('KEYS menu $title: $chosen');
      return chosen;
    }

    await wait(const Duration(seconds: 1));
    await _keys.invokeMethod<void>('activate', {'on': true});
    await _keys.invokeMethod<void>('accessibility', {'on': true});
    await wait(const Duration(seconds: 1));

    await _keys.invokeMethod<void>('press', {
      'characters': 's',
      'keyCode': _keyS,
      'command': true,
    });
    await wait(const Duration(seconds: 2));
    expect(prefs.sidebarVisible, isTrue, reason: '⌘S opens the list');
    expect(await menu('Hide Notes List'), isNotNull);
    await wait(const Duration(seconds: 3));
    expect(prefs.sidebarVisible, isFalse, reason: 'the menu shuts it');
    await screenshot('keys-focus-menu-before');

    expect(await menu('Focus Mode'), isNotNull);
    await wait(const Duration(seconds: 3));
    final ticked = await _keys.invokeMethod<bool>('menuTick', {
      'title': 'Focus Mode',
    });
    // ignore: avoid_print
    print(
      'KEYS after View › Focus Mode: on ${prefs.focusMode}, ticked $ticked',
    );
    await screenshot('keys-focus-menu-after');
    expect(prefs.focusMode, isTrue, reason: 'Focus mode stays on');
    expect(ticked, isTrue, reason: 'the menu ticks it');

    // And off again from the menu.
    await menu('Focus Mode');
    await wait(const Duration(seconds: 2));
    expect(prefs.focusMode, isFalse);
  });
}
