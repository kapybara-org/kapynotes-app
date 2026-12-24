import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/mcp/mcp_settings.dart';
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow;
import 'package:material_ui/material_ui.dart';

import 'test_fonts.dart';

/// A store that never touches the filesystem.
class _MemoryStore extends LocalStore {
  _MemoryStore() : super(fileName: 'test.json');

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

const _toast = 'This window now stays on top of other apps';

/// Keep window on top (KAP-961): off on a new install, said in a toast with
/// Undo when its keys or an assistant turn it on, and marked on the rail for
/// as long as it lasts, where a click stops it.
void main() {
  setUpAll(loadTestFonts);

  late _MemoryStore store;
  late NotesStore notes;
  late LayoutPrefs prefs;
  late ShortcutPrefs shortcuts;

  final mark = find.byKey(const ValueKey('rail-on-top'));
  final toast = find.text(_toast);

  setUp(() {
    store = _MemoryStore();
    notes = NotesStore(store);
    prefs = LayoutPrefs(store);
    shortcuts = ShortcutPrefs(store);
  });

  Future<void> pump(WidgetTester tester, {TargetPlatform? platform}) async {
    AppPlatform.debugTargetPlatformOverride = platform ?? defaultTargetPlatform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data[Onboarding.setupKey] = true;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 760);
    addTearDown(tester.view.reset);
    await notes.load();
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
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> press(WidgetTester tester, ShortcutBinding binding) async {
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

  ShortcutBinding keys() =>
      shortcuts.bindingFor(ShortcutAction.toggleAlwaysOnTop)!;

  testWidgets(
    'a new install starts with the window not on top, and no mark or toast',
    (tester) async {
      await pump(tester);
      expect(store.data.containsKey('alwaysOnTop.v1'), isFalse);
      expect(prefs.alwaysOnTop, isFalse);
      expect(mark, findsNothing);
      expect(toast, findsNothing);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    'its keys turn it on with a toast whose Undo turns it off again',
    (tester) async {
      await pump(tester);
      await press(tester, keys());
      expect(prefs.alwaysOnTop, isTrue);
      expect(toast, findsOneWidget);
      expect(mark, findsOneWidget);

      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(prefs.alwaysOnTop, isFalse);
      expect(mark, findsNothing);
      expect(toast, findsNothing);

      // Off by its keys says nothing: the mark going is the news.
      await press(tester, keys());
      await press(tester, keys());
      expect(prefs.alwaysOnTop, isFalse);
      expect(mark, findsNothing);
      expect(toast, findsNothing);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    'the mark says what it means and its keys, and a click stops it and '
    'takes the toast down',
    (tester) async {
      await pump(tester);
      await press(tester, keys());
      expect(toast, findsOneWidget);
      final tooltip = tester.widget<Tooltip>(
        find.ancestor(of: mark, matching: find.byType(Tooltip)).first,
      );
      expect(
        tooltip.message,
        'Kept on top of other apps\nClick to stop · ${keys().keycapLabel}',
      );
      final semantics = tester.ensureSemantics();
      expect(
        tester.getSemantics(
          find.bySemanticsLabel(
            'Kept on top of other apps. Stop keeping on top',
          ),
        ),
        isSemantics(isButton: true, hasTapAction: true),
      );
      semantics.dispose();
      // Under the spaces, over Settings at the rail's foot.
      expect(
        tester.getRect(mark).bottom,
        lessThan(
          tester.getRect(find.byKey(const ValueKey('rail-settings'))).top,
        ),
      );

      await tester.tap(mark);
      await tester.pumpAndSettle();
      expect(prefs.alwaysOnTop, isFalse);
      expect(mark, findsNothing);
      expect(toast, findsNothing);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    'Settings and More turn it on quietly, and the mark still shows',
    (tester) async {
      final note = notes.create(body: 'alpha');
      await pump(tester);
      await tester.tap(find.widgetWithText(NoteRow, 'alpha'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('page-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('page-more-on-top')));
      await tester.pumpAndSettle();
      expect(prefs.alwaysOnTop, isTrue);
      expect(toast, findsNothing);
      expect(mark, findsOneWidget);
      expect(notes.isPinned(note.id), isFalse);

      // More says which, and stops it too.
      await tester.tap(find.byKey(const ValueKey('page-more')));
      await tester.pumpAndSettle();
      expect(find.text('Stop keeping on top'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('page-more-on-top')));
      await tester.pumpAndSettle();
      expect(prefs.alwaysOnTop, isFalse);
      expect(mark, findsNothing);

      await tester.tap(find.byKey(const ValueKey('rail-settings')));
      await tester.pumpAndSettle();
      final row = find.byKey(const ValueKey('always-on-top-toggle'));
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      expect(prefs.alwaysOnTop, isTrue);
      expect(toast, findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(toast, findsNothing);
      expect(mark, findsOneWidget);

      // And once Settings is shut, its keys speak again.
      await press(tester, keys());
      expect(prefs.alwaysOnTop, isFalse);
      await press(tester, keys());
      expect(toast, findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.macOS),
  );

  testWidgets('an assistant turning it on says so, with the same Undo', (
    tester,
  ) async {
    await pump(tester);
    final changed = McpSettings(
      prefs: prefs,
    ).change('keep_window_on_top', 'On');
    await tester.pumpAndSettle();
    expect(changed.now, 'On');
    expect(prefs.alwaysOnTop, isTrue);
    expect(toast, findsOneWidget);
    expect(mark, findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(prefs.alwaysOnTop, isFalse);
    // The assistant's own undo finds nothing left to put back.
    expect(changed.undo!.possible(), isFalse);
  }, variant: TargetPlatformVariant.desktop());

  testWidgets(
    'a window that opens kept on top shows the mark without a toast',
    (tester) async {
      store.data['alwaysOnTop.v1'] = true;
      await pump(tester);
      expect(prefs.alwaysOnTop, isTrue);
      expect(mark, findsOneWidget);
      expect(toast, findsNothing);

      // Nor does any other preference changing while it stays on.
      prefs.toggleSidebar();
      await tester.pumpAndSettle();
      prefs.toggleSidebar();
      await tester.pumpAndSettle();
      expect(prefs.alwaysOnTop, isTrue);
      expect(toast, findsNothing);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets(
    "More's line stays quiet only for itself: its keys speak straight after",
    (tester) async {
      notes.create(body: 'alpha');
      await pump(tester);
      await tester.tap(find.widgetWithText(NoteRow, 'alpha'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byKey(const ValueKey('page-more')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('page-more-on-top')));
        await tester.pumpAndSettle();
      }
      expect(prefs.alwaysOnTop, isFalse);
      expect(toast, findsNothing);

      await press(tester, keys());
      expect(prefs.alwaysOnTop, isTrue);
      expect(toast, findsOneWidget);
    },
    variant: TargetPlatformVariant.desktop(),
  );

  testWidgets('a tablet, which has no window to float, has no mark', (
    tester,
  ) async {
    store.data['alwaysOnTop.v1'] = true;
    await pump(tester, platform: TargetPlatform.iOS);
    expect(mark, findsNothing);
    prefs.alwaysOnTop = false;
    prefs.alwaysOnTop = true;
    await tester.pumpAndSettle();
    expect(toast, findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
