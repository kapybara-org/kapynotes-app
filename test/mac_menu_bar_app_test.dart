import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show ValueKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/app.dart';
import 'package:kapy_notes/core/mac_menu_bar.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/onboarding.dart';
import 'package:kapy_notes/data/rates.dart';
import 'package:kapy_notes/data/shortcut_prefs.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/ui/sidebar.dart' show NoteRow;

import 'app_test.dart' show MemoryStore;
import 'fake_kapy_ai.dart';
import 'test_fonts.dart';

/// The Mac's menu bar (KAP-1035): every command in the page's bar and its
/// More, in File, View, Note and Window, with the keys Settings gives them,
/// a tick or Show and Hide for what is on, and greyed where it can't be done.
void main() {
  setUpAll(loadTestFonts);

  late MemoryStore store;
  late NotesStore notes;
  late LayoutPrefs prefs;
  late ShortcutPrefs shortcuts;
  late List<Map<Object?, Object?>> updates;

  setUp(() {
    store = MemoryStore();
    notes = NotesStore(store);
    prefs = LayoutPrefs(store);
    shortcuts = ShortcutPrefs(store);
    updates = [];
  });

  Future<void> pump(
    WidgetTester tester, {
    TargetPlatform platform = TargetPlatform.macOS,
    bool features = true,
    bool kapyAi = false,
  }) async {
    if (kapyAi) {
      final wasAvailable = kapyAiAvailable;
      kapyAiAvailable = true;
      addTearDown(() => kapyAiAvailable = wasAvailable);
    }
    AppPlatform.debugTargetPlatformOverride = platform;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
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
    store.data[Onboarding.storeKey] = Onboarding.welcomeRevision;
    store.data[Onboarding.setupKey] = true;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 800);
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
        tags: features ? TagStore(store) : null,
        folders: features ? FolderStore(store) : null,
        days: features ? NoteDayStore(store) : null,
        kapyAi: kapyAi ? FakeKapyAi() : null,
      ),
    );
    await tester.pumpAndSettle();
  }

  /// A menu's items as last sent, by id, and its groups' ids.
  Map<String, Map<Object?, Object?>> itemsOf(MacMenuName name) => {
    for (final group in updates.last[name.name]! as List)
      for (final item in group as List) (item as Map)['id'] as String: item,
  };
  List<List<String>> idsOf(MacMenuName name) => [
    for (final group in updates.last[name.name]! as List)
      [for (final item in group as List) (item as Map)['id'] as String],
  ];

  Future<void> choose(WidgetTester tester, String id) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      MacMenuBar.channel.name,
      MacMenuBar.channel.codec.encodeMethodCall(MethodCall('choose', id)),
      (_) {},
    );
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, String body) async {
    await tester.tap(find.widgetWithText(NoteRow, body));
    await tester.pumpAndSettle();
  }

  testWidgets("File, View, Note and Window hold the bar's and More's "
      'commands in the order a Mac person looks for them', (tester) async {
    notes.create(body: 'alpha');
    await pump(tester);
    await open(tester, 'alpha');

    expect(updates.last.keys, ['file', 'view', 'note', 'window']);
    expect(idsOf(MacMenuName.file), [
      ['newNote', 'newDrawing'],
      ['closeTab', 'reopenTab'],
      ['importNotes'],
      ['share', 'exportNote', 'printNote'],
    ]);
    expect(idsOf(MacMenuName.view), [
      ['toggleSidebar', 'calendarPanel'],
      ['splitEditor', 'focusMode'],
      ['calculations'],
    ]);
    expect(idsOf(MacMenuName.note), [
      ['pin', 'tags', 'folder'],
      ['day', 'when'],
      ['hide'],
      ['archive'],
    ]);
    expect(idsOf(MacMenuName.window), [
      ['toggleAlwaysOnTop'],
    ]);
    expect(
      [
        for (final name in MacMenuName.values)
          for (final item in itemsOf(name).values) item['title'],
      ],
      [
        'New Note',
        'New Drawing',
        'Close Tab',
        'Reopen Closed Tab',
        'Import…',
        'Share…',
        'Save as a File…',
        'Print…',
        'Hide Notes List',
        'Show Calendar',
        'Split View',
        'Focus Mode',
        'Hide Results',
        'Pin Note',
        'Tags…',
        'Move to Notebook…',
        'Move to Another Day…',
        'Remind Me…',
        'Move to Hidden Notes',
        'Archive Note',
        'Keep on Top',
      ],
    );
    final note = itemsOf(MacMenuName.note);
    for (final id in ['pin', 'tags', 'folder', 'day', 'when', 'hide']) {
      expect(note[id]!['enabled'], isTrue, reason: id);
    }
    expect(note['archive']!['key'], '\u{8}');
    expect(note['archive']!['meta'], isTrue);
    expect(itemsOf(MacMenuName.view)['splitEditor']!['enabled'], isTrue);
    expect(itemsOf(MacMenuName.view)['calculations']!['enabled'], isFalse);
  });

  testWidgets("with no note open, the Note menu's lines are greyed", (
    tester,
  ) async {
    await pump(tester);
    expect(idsOf(MacMenuName.note), [
      ['pin', 'tags', 'folder'],
      ['day'],
      ['hide'],
      ['archive'],
    ]);
    expect(
      itemsOf(MacMenuName.note).values.map((item) => item['enabled']),
      everyElement(isFalse),
    );
    expect(itemsOf(MacMenuName.file)['printNote']!['enabled'], isFalse);
    expect(itemsOf(MacMenuName.view)['splitEditor']!['enabled'], isFalse);
  });

  testWidgets('what is switched off is left out', (tester) async {
    notes.create(body: 'alpha');
    prefs.toggleResults();
    await pump(tester, features: false);
    await open(tester, 'alpha');
    expect(idsOf(MacMenuName.note), [
      ['pin'],
      ['hide'],
      ['archive'],
    ]);
    expect(idsOf(MacMenuName.view), [
      ['toggleSidebar', 'calendarPanel'],
      ['splitEditor', 'focusMode'],
    ]);
  });

  testWidgets("a note line does what More's does, and its title follows", (
    tester,
  ) async {
    final note = notes.create(body: 'alpha');
    await pump(tester);
    await open(tester, 'alpha');

    await choose(tester, 'pin');
    expect(notes.isPinned(note.id), isTrue);
    expect(itemsOf(MacMenuName.note)['pin']!['title'], 'Unpin Note');

    await choose(tester, 'tags');
    expect(find.bySemanticsLabel('Close tags'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await choose(tester, 'archive');
    expect(notes.byId(note.id)!.isArchived, isTrue);
  });

  testWidgets('Show and Hide and the ticks follow what is on, and Keep on '
      'Top from the menu says nothing more', (tester) async {
    notes.create(body: 'alpha');
    await pump(tester);
    await open(tester, 'alpha');

    await choose(tester, 'toggleSidebar');
    expect(prefs.sidebarVisible, isFalse);
    expect(
      itemsOf(MacMenuName.view)['toggleSidebar']!['title'],
      'Show Notes List',
    );

    expect(
      itemsOf(MacMenuName.window)['toggleAlwaysOnTop']!['checked'],
      isFalse,
    );
    await choose(tester, 'toggleAlwaysOnTop');
    expect(prefs.alwaysOnTop, isTrue);
    expect(
      itemsOf(MacMenuName.window)['toggleAlwaysOnTop']!['checked'],
      isTrue,
    );
    expect(
      find.text('This window now stays on top of other apps'),
      findsNothing,
    );

    await choose(tester, 'calendarPanel');
    expect(
      itemsOf(MacMenuName.view)['calendarPanel']!['title'],
      'Hide Calendar',
    );
    await choose(tester, 'calendarPanel');
    expect(
      itemsOf(MacMenuName.view)['calendarPanel']!['title'],
      'Show Calendar',
    );

    await choose(tester, 'focusMode');
    expect(prefs.focusMode, isTrue);
    expect(itemsOf(MacMenuName.view)['focusMode']!['checked'], isTrue);
    await choose(tester, 'focusMode');
  });

  testWidgets('Hide Results is there to choose for a note that '
      'calculates, and its title follows', (tester) async {
    final note = notes.create(body: 'Budget\n12 + 30');
    await pump(tester);
    await tester.tap(find.widgetWithText(NoteRow, 'Budget'));
    await tester.pumpAndSettle();
    expect(itemsOf(MacMenuName.view)['calculations'], {
      'id': 'calculations',
      'title': 'Hide Results',
      'enabled': true,
    });

    await choose(tester, 'calculations');
    expect(notes.calculationsHidden(note.id), isTrue);
    expect(itemsOf(MacMenuName.view)['calculations']!['title'], 'Show Results');
  });

  testWidgets('Show Kapy AI opens its panel, and the line then says Hide', (
    tester,
  ) async {
    notes.create(body: 'alpha');
    await pump(tester, kapyAi: true);
    await open(tester, 'alpha');
    expect(itemsOf(MacMenuName.view)['toggleKapyAi'], {
      'id': 'toggleKapyAi',
      'title': 'Show Kapy AI',
      'enabled': true,
      'key': 'j',
      'meta': true,
      'shift': false,
      'alt': false,
      'control': false,
    });

    await choose(tester, 'toggleKapyAi');
    expect(find.byKey(const ValueKey('kapy-ai-close')), findsWidgets);
    expect(itemsOf(MacMenuName.view)['toggleKapyAi']!['title'], 'Hide Kapy AI');

    await choose(tester, 'toggleKapyAi');
    expect(find.byKey(const ValueKey('kapy-ai-close')), findsNothing);
    expect(itemsOf(MacMenuName.view)['toggleKapyAi']!['title'], 'Show Kapy AI');
  });

  testWidgets('Large View, under Show Kapy AI with ⌥⌘J, opens the large '
      'view and is checked while it is open', (tester) async {
    notes.create(body: 'alpha');
    await pump(tester, kapyAi: true);
    await open(tester, 'alpha');
    final ids = itemsOf(MacMenuName.view).keys.toList();
    expect(ids.indexOf('kapyAiLargeView'), ids.indexOf('toggleKapyAi') + 1);
    expect(itemsOf(MacMenuName.view)['kapyAiLargeView'], {
      'id': 'kapyAiLargeView',
      'title': 'Large View',
      'enabled': true,
      'checked': false,
      'key': 'j',
      'meta': true,
      'shift': false,
      'alt': true,
      'control': false,
    });

    final large = find.byKey(const ValueKey('kapy-ai-large'));
    await choose(tester, 'kapyAiLargeView');
    expect(large, findsOneWidget);
    expect(itemsOf(MacMenuName.view)['kapyAiLargeView']!['checked'], true);
    expect(itemsOf(MacMenuName.view)['toggleKapyAi']!['title'], 'Hide Kapy AI');

    await choose(tester, 'kapyAiLargeView');
    expect(large, findsNothing);
    expect(find.byKey(const ValueKey('kapy-ai-panel')), findsOneWidget);
    expect(itemsOf(MacMenuName.view)['kapyAiLargeView']!['checked'], false);
  });

  testWidgets('in a window too narrow for the large view, Large View opens '
      'the panel and is never checked', (tester) async {
    notes.create(body: 'alpha');
    await pump(tester, kapyAi: true);
    await open(tester, 'alpha');
    tester.view.physicalSize = const Size(500, 800);
    await tester.pumpAndSettle();
    final large = find.byKey(const ValueKey('kapy-ai-large'));
    await choose(tester, 'kapyAiLargeView');
    expect(large, findsNothing);
    expect(find.byKey(const ValueKey('kapy-ai-panel')), findsOneWidget);
    expect(itemsOf(MacMenuName.view)['kapyAiLargeView']!['checked'], false);

    tester.view.physicalSize = const Size(1200, 800);
    await tester.pumpAndSettle();
    await choose(tester, 'kapyAiLargeView');
    expect(large, findsOneWidget);
    expect(itemsOf(MacMenuName.view)['kapyAiLargeView']!['checked'], true);
  });

  testWidgets('the keys shown are the ones Settings gives now', (tester) async {
    await pump(tester);
    expect(itemsOf(MacMenuName.window)['toggleAlwaysOnTop']!['key'], 't');

    shortcuts.update(
      ShortcutAction.toggleAlwaysOnTop,
      const ShortcutBinding(
        logicalKey: LogicalKeyboardKey.keyK,
        physicalKey: PhysicalKeyboardKey.keyK,
        meta: true,
        alt: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(itemsOf(MacMenuName.window)['toggleAlwaysOnTop'], {
      'id': 'toggleAlwaysOnTop',
      'title': 'Keep on Top',
      'enabled': true,
      'checked': false,
      'key': 'k',
      'meta': true,
      'shift': false,
      'alt': true,
      'control': false,
    });

    shortcuts.clear(ShortcutAction.toggleAlwaysOnTop);
    await tester.pumpAndSettle();
    expect(
      itemsOf(MacMenuName.window)['toggleAlwaysOnTop']!.containsKey('key'),
      isFalse,
    );
  });

  testWidgets('Windows and Linux get no menu bar', (tester) async {
    await pump(tester, platform: TargetPlatform.windows);
    expect(updates, isEmpty);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));
}
